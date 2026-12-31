import SwiftUI

private enum TabBarScrollCoordinateSpace {
    static let name = "BitChord.TabBarScroll"
}

private struct TabBarScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Place at the start of a scroll view's content for the iOS 17 geometry-preference fallback.
struct TabBarScrollOffsetReader: View {
    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: TabBarScrollOffsetPreferenceKey.self,
                value: proxy.frame(in: .named(TabBarScrollCoordinateSpace.name)).minY
            )
        }
        .frame(height: 0)
        .accessibilityHidden(true)
    }
}

private struct TabBarScrollOffsetChangeKey: EnvironmentKey {
    static let defaultValue: (CGFloat, CGFloat) -> Void = { _, _ in }
}

extension EnvironmentValues {
    var tabBarScrollOffsetChanged: (CGFloat, CGFloat) -> Void {
        get { self[TabBarScrollOffsetChangeKey.self] }
        set { self[TabBarScrollOffsetChangeKey.self] = newValue }
    }
}

private struct TabBarScrollMinimizationModifier: ViewModifier {
    @Environment(\.tabBarScrollOffsetChanged) private var onOffsetChanged
    @State private var previousPreferenceOffset: CGFloat?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { oldValue, newValue in
                    onOffsetChanged(oldValue, newValue)
                }
        } else {
            content
                .coordinateSpace(name: TabBarScrollCoordinateSpace.name)
                .onPreferenceChange(TabBarScrollOffsetPreferenceKey.self) { newValue in
                    let oldValue = previousPreferenceOffset ?? newValue
                    previousPreferenceOffset = newValue
                    onOffsetChanged(oldValue, newValue)
                }
        }
    }
}

extension View {
    func minimizesTabBarOnScroll() -> some View {
        modifier(TabBarScrollMinimizationModifier())
    }
}
