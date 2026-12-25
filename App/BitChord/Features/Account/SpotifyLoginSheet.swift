import BitChordCore
import InnerTube
import SwiftUI
import WebKit

/// The Spotify account (ports auth/SpotifyLoginScreen.kt and the Spotify group of
/// AccountAndScrobblingScreen.kt): the pages the sign-in may visit, the cookie it keeps, and the
/// Account row's state. The `sp_dc` cookie is the one Spotify Canvas already reads, as on Android.
@MainActor
enum SpotifyAccount {
    private static let loginHostSuffixes = ["spotify.com", "scdn.co", "google.com", "gstatic.com", "facebook.com", "apple.com"]

    static func isAllowedLoginHost(_ url: URL?) -> Bool {
        guard url?.scheme?.lowercased() == "https",
              let host = url?.host?.lowercased(), !host.isEmpty else { return false }
        return loginHostSuffixes.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    /// `sp_dc` from a cookie set for spotify.com or one of its subdomains, never blank.
    static func extractSpDcCookie(from cookies: [HTTPCookie]) -> String? {
        cookies.first {
            $0.name == "sp_dc"
                && isSpotifyDomain($0.domain)
                && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }?.value
    }

    private static func isSpotifyDomain(_ domain: String) -> Bool {
        var domain = domain.lowercased()
        if domain.hasPrefix(".") { domain.removeFirst() }
        return domain == "spotify.com" || domain.hasSuffix(".spotify.com")
    }

    /// Presents as Safari, as the other web logins do, and keeps nothing once the sheet closes.
    static func loginWebViewConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.applicationNameForUserAgent = YouTubeWebLogin.safariApplicationName
        return configuration
    }

    static func isConnected(_ settings: AppSettings) -> Bool {
        !settings.spotifySpdcToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func subtitle(_ settings: AppSettings) -> String {
        isConnected(settings) ? L10n.connected : L10n.tapToConnect
    }

    /// Forgets the cookie. Spotify Canvas uses the same one, so it turns off too, as on Android.
    static func disconnect(_ settings: AppSettings) {
        settings.spotifySpdcToken = ""
    }
}

/// In-app Spotify sign-in sheet (`accounts.spotify.com` → `open.spotify.com`), capturing the `sp_dc` cookie.
struct SpotifyLoginSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var loginFailed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if loginFailed {
                    Text(L10n.loginFailed)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("spotify.loginError")
                }
                SpotifyLoginWebView(onConnected: { token in
                    settings.spotifySpdcToken = token
                    dismiss()
                }, onFailure: { loginFailed = true })
                    .ignoresSafeArea(edges: .bottom)
            }
            .navigationTitle(L10n.spotifySignIn)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) { dismiss() }
                }
            }
        }
    }
}

private struct SpotifyLoginWebView: UIViewRepresentable {
    static let loginURL = URL(string: "https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F")!
    let onConnected: (String) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onConnected: onConnected, onFailure: onFailure)
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: SpotifyAccount.loginWebViewConfiguration())
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 18 / 255, green: 18 / 255, blue: 18 / 255, alpha: 1)
        webView.load(URLRequest(url: Self.loginURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onConnected: (String) -> Void
        private let onFailure: () -> Void
        private var delivered = false

        init(onConnected: @escaping (String) -> Void, onFailure: @escaping () -> Void) {
            self.onConnected = onConnected
            self.onFailure = onFailure
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            let allowed = SpotifyAccount.isAllowedLoginHost(navigationAction.request.url)
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !delivered,
                  let url = webView.url,
                  url.host?.lowercased() == "open.spotify.com" else { return }
            Task { @MainActor in
                let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard !delivered else { return }
                guard let token = SpotifyAccount.extractSpDcCookie(from: cookies) else {
                    onFailure()
                    return
                }
                delivered = true
                // Hidden before handing over, so the web player it landed on doesn't flash up as
                // the sheet closes (as on Android).
                webView.isHidden = true
                onConnected(token)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard (error as? URLError)?.code != .cancelled, !delivered else { return }
            onFailure()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard (error as? URLError)?.code != .cancelled, !delivered else { return }
            onFailure()
        }
    }
}
