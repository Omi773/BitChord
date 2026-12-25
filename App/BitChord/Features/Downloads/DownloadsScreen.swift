import BitChordCore
import Downloads
import NetworkLibrary
import SwiftUI
import UniformTypeIdentifiers

/// The Downloads folder (and the Local Music folder): ports ui/screens/LocalMusicScreen.kt as
/// MainActivity.kt placed it for `local:downloads` and `local:all`.
///
/// The page is a snapshot of the folder, taken again whenever the record of what's on disk changes
/// — a track saved or deleted while it is open changes counts and rows in three tabs at once.
struct DownloadsScreen: View {
    /// Which folder. The shell routes `.downloads` here with the Downloads folder and `.localMusic`
    /// with Local Music (see `AppRoute.downloads` / `.localMusic`).
    var folder: LocalFolder = .downloads

    init(folder: LocalFolder = .downloads) {
        self.folder = folder
    }

    @Environment(AppModel.self) private var model
    @State private var songs: [Song] = []
    @State private var collections: [DownloadedCollection] = []
    @State private var loaded = false
    @State private var importing = false
    @State private var isImportingFiles = false
    @State private var importProgress: LocalImportProgress?
    @State private var importTask: Task<Void, Never>?
    @State private var askedToImport = false

    var body: some View {
        let context = DownloadsContext.shared(for: model)
        let service = context.service
        let isDownloads = folder == .downloads
        LocalMusicView(
            title: folder.title,
            browseId: folder.browseId,
            songs: songs,
            collections: collections,
            isDownloads: isDownloads,
            emptyMessage: folder.emptyMessage,
            isLoading: !loaded,
            onDelete: isDownloads ? { chosen in service.delete(chosen.map(\.videoId)) } : nil,
            onUpload: isDownloads && service.canUploadToWebDAV ? { chosen in Task { await context.upload(chosen) } } : nil,
            isDownloaded: { service.isDownloaded($0) }
        )
        .navigationTitle(folder.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: service.libraryVersion) {
            let listed = await service.songs(in: folder)
            // A newer change has started its own listing; this one's rows are already stale.
            guard !Task.isCancelled else { return }
            songs = listed
            // Only the Downloads folder has releases behind it: Local Music is files this app never
            // asked for, so there is nothing on record about how they were grouped.
            collections = isDownloads ? service.collections(among: listed) : []
            loaded = true
            // Android asked for the storage permission when Local Music was opened without it. The
            // iOS equivalent of "let the app see your music" is picking it in Files, so an empty
            // Local Music folder opens the picker once per visit.
            if folder == .localMusic, listed.isEmpty, !askedToImport {
                askedToImport = true
                importing = true
            }
            #if DEBUG
            openDebugTargets()
            #endif
        }
        .localMusicFileImporter(isPresented: $importing) { urls in
            startImport(urls, service: service, context: context)
        }
        .webDavConflictPrompt(context)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if importProgress != nil || context.isUploading {
                VStack(spacing: 8) {
                    if let progress = importProgress {
                        DownloadsTransferProgress(title: importTitle(progress), fraction: progress.fraction,
                                                  identifier: "downloads.importProgress") {
                            importTask?.cancel()
                        }
                    }
                    if context.isUploading {
                        DownloadsTransferProgress(title: uploadTitle(context), fraction: uploadFraction(context),
                                                  identifier: "downloads.uploadProgress") {
                            context.cancelUpload()
                        }
                    }
                }
                .padding(.horizontal, AppTheme.gutter)
                .padding(.bottom, 8)
            }
        }
        .onDisappear { importTask?.cancel() }
        // A container: without this the screen identifier lands on every child and hides theirs.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.downloads.\(folder.rawValue)")
    }

    private func startImport(_ urls: [URL], service: DownloadsService, context: DownloadsContext) {
        guard !isImportingFiles else { return }
        isImportingFiles = true
        importProgress = LocalImportProgress(totalFiles: urls.count)
        importTask = Task {
            let outcome = await service.importFiles(at: urls) { progress in
                importProgress = progress
            }
            importTask = nil
            importProgress = nil
            isImportingFiles = false
            // A cancelled batch says so even when a file was also skipped: what the user just did
            // matters more than a file that was never going to come in.
            if outcome.cancelled {
                context.notify(DownloadsText.importCancelled, nil)
            } else if let first = outcome.skipped.first {
                context.notify("\(first.name): \(first.reason)", AppSymbol.error)
            }
        }
    }

    private func importTitle(_ progress: LocalImportProgress) -> String {
        if progress.isScanning {
            return DownloadsText.importScanning(progress.currentFile ?? "folder")
        }
        guard let name = progress.currentFile else { return DownloadsText.importPreparing }
        let current = min(progress.completedFiles + 1, max(progress.totalFiles, 1))
        return DownloadsText.importCopying(name, current: current, total: max(progress.totalFiles, 1))
    }

    private func uploadTitle(_ context: DownloadsContext) -> String {
        if let id = context.uploadCurrentID, let title = context.uploadTitles[id] {
            return DownloadsText.uploadProgress(title)
        }
        return L10n.uploadingSongCount(context.uploadTotal)
    }

    private func uploadFraction(_ context: DownloadsContext) -> Double? {
        guard context.uploadTotal > 0 else { return nil }
        var completed = 0.0
        for id in context.uploadTitles.keys {
            switch context.uploadStates[id] {
            case .done, .failed, .skipped:
                completed += 1
            case .running(let fraction):
                guard let fraction else { return nil }
                completed += min(max(fraction, 0), 1)
            case .queued, .cancelled, nil:
                break
            }
        }
        return min(completed / Double(context.uploadTotal), 1)
    }

    #if DEBUG
    /// `-downloadsOpen` targets that act on the page (see ``DownloadsDemoService``).
    private func openDebugTargets() {
        guard folder == .downloads else { return }
        let router = model.router
        if DownloadsDemoService.take("manager") { router.present(.downloadManager) }
        if DownloadsDemoService.take("smb") { router.open(.networkLibrary(.smb)) }
        if DownloadsDemoService.take("webdav") { router.open(.networkLibrary(.webDAV)) }
        if DownloadsDemoService.take("local") { router.open(AppRoute.browse(LocalBrowseID.all)) }
    }
    #endif
}

private struct DownloadsTransferProgress: View {
    let title: String
    let fraction: Double?
    let identifier: String
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .accessibilityIdentifier("\(identifier).title")
                if let fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView()
                }
            }
            Button(L10n.cancel, action: onCancel)
                .font(.footnote.weight(.semibold))
                .accessibilityIdentifier("\(identifier).cancel")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

extension View {
    /// The Files picker that feeds Local Music (PORTING Q8's MediaStore replacement): audio files or
    /// whole folders, copied into the library.
    func localMusicFileImporter(isPresented: Binding<Bool>, onImport: @escaping ([URL]) -> Void = { _ in }) -> some View {
        modifier(LocalMusicFileImporter(isPresented: isPresented, onImport: onImport))
    }

    /// Asks what to do when a WebDAV upload finds the name already taken (WebDavConflictAlert).
    func webDavConflictPrompt(_ context: DownloadsContext) -> some View {
        modifier(WebDavConflictPromptModifier(context: context))
    }
}

private struct LocalMusicFileImporter: ViewModifier {
    @Binding var isPresented: Bool
    let onImport: ([URL]) -> Void

    func body(content: Content) -> some View {
        content.fileImporter(isPresented: $isPresented, allowedContentTypes: [.audio, .folder], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            onImport(urls)
        }
    }
}

private struct WebDavConflictPromptModifier: ViewModifier {
    @Bindable var context: DownloadsContext

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { context.conflict != nil },
            // Dismissing without an answer is a skip, as the Android dialog's dismiss was.
            set: { if !$0, context.conflict != nil { context.resolveConflict(.skip) } }
        )) {
            if let conflict = context.conflict {
                WebDavConflictPrompt(fileName: conflict.fileName,
                                     showApplyToAll: conflict.remaining > 0,
                                     applyToAll: $context.applyToAll,
                                     onChoose: { context.resolveConflict($0) })
                    .presentationDetents([.height(conflict.remaining > 0 ? 330 : 280)])
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

/// AccountAlerts.kt's WebDavConflictAlert. A system alert can't carry the "Apply to all" box, so
/// the same title, message, three answers and box sit in a short sheet.
struct WebDavConflictPrompt: View {
    let fileName: String
    let showApplyToAll: Bool
    @Binding var applyToAll: Bool
    let onChoose: (WebDavUploads.Choice) -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text(L10n.webdavConflictTitle(fileName))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.webdavConflictMessage)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 14)
            Divider()
            choice(L10n.webdavKeepBoth, emphasised: true, identifier: "webdav.keepBoth") { onChoose(.keepBoth) }
            Divider()
            choice(L10n.webdavOverwrite, identifier: "webdav.overwrite") { onChoose(.overwrite) }
            Divider()
            choice(L10n.webdavSkip, identifier: "webdav.skip") { onChoose(.skip) }
            if showApplyToAll {
                Divider()
                Toggle(L10n.webdavApplyToAll, isOn: $applyToAll)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier("webdav.applyToAll")
            }
            Spacer(minLength: 0)
        }
        .environment(\.layoutDirection, LanguageBundle.layoutDirection)
    }

    private func choice(_ label: String, emphasised: Bool = false, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(emphasised ? .body.weight(.semibold) : .body)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .accessibilityIdentifier(identifier)
    }
}
