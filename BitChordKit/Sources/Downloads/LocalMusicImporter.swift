import CryptoKit
import Foundation
import BitChordCore

// The iOS replacement for data/LocalMediaRepository.kt (PORTING.md Q8 and §4 "MediaStore local
// music"): no device-wide scan, but files the user picks in Files are copied into the app container
// and join the same library as downloads.

/// Which audio files count as music (Android `LocalMediaRepository.isEligibleLocalMusic` and
/// `isAudioFileName`).
public enum LocalMediaFilter {
    /// Anything shorter is a notification sound, a ringtone or a voice note far more often than a
    /// song.
    public static let minimumMusicMillis: Int64 = 30_000

    /// Extensions a folder import takes as music: Android's list less the containers AVPlayer can't
    /// play (Ogg, Opus, WebM). WAV is left out as on Android — in a folder it is almost always a
    /// recording — but a WAV picked on its own is imported (see ``playableExtensions``).
    public static let musicExtensions: Set<String> = ["mp3", "m4a", "flac", "aac"]

    /// Everything AVFoundation plays that a user might pick one file at a time.
    public static let playableExtensions: Set<String> = [
        "mp3", "m4a", "m4b", "mp4", "aac", "flac", "wav", "aif", "aiff", "aifc", "caf",
    ]

    /// Folders whose audio is not music. Android's list, plus the Voice Memos export folder name.
    static let nonMusicPathSegments = [
        "/alarms/", "/notifications/", "/ringtones/", "/podcasts/", "/audiobooks/", "/recordings/",
        "/voice recorder/", "/sound_recorder/", "/call_rec/", "/whatsapp voice notes/", "/voice memos/",
    ]

    /// Whether a file found while importing a folder is music: long enough, a music extension, and
    /// not under a folder of recordings or ringtones. The check leans on the path and the duration
    /// rather than on tags, so the same bad files stay out whatever wrote them.
    public static func isEligibleLocalMusic(durationMs: Int64, displayName: String, path: String?) -> Bool {
        guard durationMs >= minimumMusicMillis else { return false }
        let fileName = path.flatMap { path -> String? in
            let last = (path as NSString).lastPathComponent
            return last.isBlank ? nil : last
        } ?? displayName
        guard musicExtensions.contains((fileName as NSString).pathExtension.lowercased()) else { return false }
        guard let path else { return true }
        let normalized = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        return !nonMusicPathSegments.contains { normalized.contains($0) }
    }

    /// Whether a picked file is one AVFoundation can play, by extension.
    public static func isPlayableAudioFileName(_ name: String) -> Bool {
        playableExtensions.contains((name as NSString).pathExtension.lowercased())
    }
}

/// What an import did with each picked item.
public struct LocalImportResult: Sendable {
    public struct Skipped: Hashable, Sendable {
        public var name: String
        public var reason: String
    }

    /// Tracks added to the library, as the library will list them.
    public var imported: [Song] = []
    /// Files left out, and why ("Already in your library", "Can't be played on this device", …).
    public var skipped: [Skipped] = []
    /// The user cancelled the operation. Completed imports remain valid; the in-progress file is removed.
    public var cancelled = false
}

/// Progress through one local-file import. The fraction includes completed files and the current
/// file's copied bytes, so a large file moves the indicator before it is committed.
public struct LocalImportProgress: Sendable, Equatable {
    public var completedFiles: Int
    public var totalFiles: Int
    public var currentFile: String?
    public var currentFileBytes: Int64
    public var currentFileSize: Int64
    public var isScanning: Bool

    public init(completedFiles: Int = 0, totalFiles: Int = 0, currentFile: String? = nil,
                currentFileBytes: Int64 = 0, currentFileSize: Int64 = 0, isScanning: Bool = false) {
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
        self.currentFile = currentFile
        self.currentFileBytes = currentFileBytes
        self.currentFileSize = currentFileSize
        self.isScanning = isScanning
    }

    public var fraction: Double? {
        guard totalFiles > 0 else { return nil }
        let current = currentFile == nil || currentFileSize <= 0
            ? 0
            : min(max(Double(currentFileBytes) / Double(currentFileSize), 0), 1)
        return min(max((Double(completedFiles) + current) / Double(totalFiles), 0), 1)
    }
}

/// Copies audio files picked in Files into the app container and records them in the
/// ``DownloadLibrary``, filled from their own tags.
///
/// Why copy rather than bookmark: a security-scoped bookmark into iCloud Drive or a third-party
/// provider may not be readable at play time (offline, evicted, provider not running), and a library
/// row that sometimes can't play is worse than one that costs the space. Imported files live under
/// `Imported/`, which *is* backed up — unlike downloads they can't be fetched again.
///
/// Use with SwiftUI's `.fileImporter(allowedContentTypes: [.audio, .folder], allowsMultipleSelection:
/// true)` and pass the URLs straight in; security-scoped access is handled here.
@MainActor
public final class LocalMusicImporter {
    public let library: DownloadLibrary

    public init(library: DownloadLibrary) {
        self.library = library
    }

    /// The id an imported track is filed under. Opaque and stable: the file's name or place in the
    /// container can change without the row (or anything keyed by it, like play counts) changing.
    public nonisolated static let idPrefix = "local:import:"

    /// Whether `videoId` names an imported file rather than a YouTube track.
    public nonisolated static func isImportedID(_ videoId: String) -> Bool { videoId.hasPrefix(idPrefix) }

    /// Imports every picked file, and every music file inside a picked folder. Security-scoped
    /// access stays active through scanning, tag reads and the final staged copy. The copy is
    /// streamed off the main actor, verified before it is moved into Imported/, and only then
    /// recorded; cancellation or a failed record write removes the uncommitted copy.
    public func importItems(
        at urls: [URL],
        onProgress: @escaping @MainActor @Sendable (LocalImportProgress) -> Void = { _ in }
    ) async -> LocalImportResult {
        var result = LocalImportResult()
        var scopedURLs: [URL] = []
        defer { scopedURLs.forEach { $0.stopAccessingSecurityScopedResource() } }
        var work: [(url: URL, fromFolder: Bool)] = []

        for url in urls {
            guard !Task.isCancelled else { result.cancelled = true; return result }
            if url.startAccessingSecurityScopedResource() { scopedURLs.append(url) }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory) else {
                result.skipped.append(.init(name: url.lastPathComponent, reason: "Couldn't be opened; access may have expired"))
                continue
            }
            if isDirectory.boolValue {
                onProgress(LocalImportProgress(totalFiles: work.count, currentFile: url.lastPathComponent, isScanning: true))
                let scan = Task.detached(priority: .utility) { try Self.audioFiles(in: url) }
                do {
                    let files = try await withTaskCancellationHandler {
                        try await scan.value
                    } onCancel: {
                        scan.cancel()
                    }
                    work.append(contentsOf: files.map { ($0, true) })
                } catch is CancellationError {
                    result.cancelled = true
                    return result
                } catch {
                    result.skipped.append(.init(name: url.lastPathComponent, reason: "Couldn't read the selected folder"))
                }
                onProgress(LocalImportProgress(totalFiles: work.count, isScanning: false))
            } else {
                work.append((url, false))
            }
        }

        var completed = 0
        onProgress(LocalImportProgress(totalFiles: work.count))
        for item in work {
            guard !Task.isCancelled else { result.cancelled = true; break }
            onProgress(LocalImportProgress(completedFiles: completed, totalFiles: work.count,
                                           currentFile: item.url.lastPathComponent,
                                           currentFileSize: DownloadStore.fileSize(item.url)))
            await importFile(item.url, fromFolder: item.fromFolder, totalFiles: work.count,
                             completedFiles: completed, into: &result, onProgress: onProgress)
            if result.cancelled { break }
            completed += 1
            onProgress(LocalImportProgress(completedFiles: completed, totalFiles: work.count))
        }
        return result
    }

    private nonisolated static func audioFiles(in folder: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { throw DownloadError("Couldn't read the selected folder") }
        var files: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            guard LocalMediaFilter.isPlayableAudioFileName(url.lastPathComponent) else { continue }
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { files.append(url) }
        }
        return files.sorted { $0.path(percentEncoded: false) < $1.path(percentEncoded: false) }
    }

    private func importFile(
        _ source: URL,
        fromFolder: Bool,
        totalFiles: Int,
        completedFiles: Int,
        into result: inout LocalImportResult,
        onProgress: @escaping @MainActor @Sendable (LocalImportProgress) -> Void
    ) async {
        let name = source.lastPathComponent
        guard LocalMediaFilter.isPlayableAudioFileName(name) else {
            if !fromFolder { result.skipped.append(.init(name: name, reason: "Can't be played on this device")) }
            return
        }
        guard FileManager.default.isReadableFile(atPath: source.path(percentEncoded: false)) else {
            result.skipped.append(.init(name: name, reason: "Couldn't be read; access may have expired"))
            return
        }
        let size = DownloadStore.fileSize(source)
        guard size > 0 else {
            result.skipped.append(.init(name: name, reason: "The file is empty"))
            return
        }

        let tags = await EmbeddedTags.read(from: source)
        guard !Task.isCancelled else { result.cancelled = true; return }
        guard tags.isPlayable else {
            result.skipped.append(.init(name: name, reason: "Can't be played on this device"))
            return
        }
        let durationMs = Int64((tags.durationSeconds ?? 0) * 1_000)
        if fromFolder, !LocalMediaFilter.isEligibleLocalMusic(durationMs: durationMs, displayName: name, path: source.path(percentEncoded: false)) {
            return
        }

        let store = library.store
        let staging = store.stagingDirectory.appending(path: "import-\(UUID().uuidString).part")
        var finalURL: URL?
        var recorded = false
        defer {
            try? FileManager.default.removeItem(at: staging)
            if !recorded, let finalURL { try? FileManager.default.removeItem(at: finalURL) }
        }

        do {
            try store.prepare()
            let hashTask = Task.detached(priority: .userInitiated) {
                try await Self.copyToStaging(source: source, destination: staging, expectedSize: size) { bytes in
                    await onProgress(LocalImportProgress(completedFiles: completedFiles, totalFiles: totalFiles,
                                                        currentFile: name, currentFileBytes: bytes, currentFileSize: size))
                }
            }
            let fingerprint = try await withTaskCancellationHandler {
                try await hashTask.value
            } onCancel: {
                hashTask.cancel()
            }

            if let existing = library.importedRecord(where: { $0.videoId == Self.idPrefix + fingerprint }),
               library.store.exists(relativePath: existing.path) {
                result.skipped.append(.init(name: name, reason: "Already in your library"))
                return
            }
            try Task.checkCancellation()
            let destination = try store.importDestination(for: name)
            try FileManager.default.moveItem(at: staging, to: destination)
            finalURL = destination
            guard DownloadStore.fileSize(destination) == size, let path = store.relativePath(of: destination) else {
                throw DownloadError("The imported copy could not be verified")
            }

            var artworkPath: String?
            if let artwork = tags.artwork {
                let tagger = MediaTagger(store: store, http: .shared)
                let cover = MediaTagger.normalizedCover(artwork).map { DownloadArtwork(data: $0, mime: "image/jpeg") }
                artworkPath = tagger.persistArtwork(sourceUrl: "import:\(fingerprint)", artwork: cover)
            }

            let stem = (name as NSString).deletingPathExtension
            let record = SavedTrackRecord(
                videoId: Self.idPrefix + fingerprint,
                title: tags.title ?? (stem.isBlank ? name : stem),
                artist: tags.artist ?? "Unknown Artist",
                artworkPath: artworkPath,
                durationText: tags.durationSeconds.map { DurationText.format(seconds: Int($0)) },
                albumName: tags.album,
                path: path,
                dateAddedSeconds: Int64(Date().timeIntervalSince1970),
                origin: .imported
            )
            try library.rememberImported(record)
            recorded = true
            if let song = library.song(for: record.videoId) { result.imported.append(song) }
        } catch is CancellationError {
            result.cancelled = true
        } catch {
            DebugLog.w("Downloads", "could not import \(name)", error: error)
            result.skipped.append(.init(name: name, reason: "Couldn't be copied or saved; access may have expired"))
        }
    }

    /// Copies one file to a unique staging URL, hashing the bytes as they are written. A source that
    /// changed during the copy or a short/partial destination never becomes a library row.
    private nonisolated static func copyToStaging(
        source: URL,
        destination: URL,
        expectedSize: Int64,
        progress: @escaping @Sendable (Int64) async -> Void
    ) async throws -> String {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fileManager.createFile(atPath: destination.path(percentEncoded: false), contents: nil) else {
            throw DownloadError("Couldn't create the import staging file")
        }
        do {
            let input = try FileHandle(forReadingFrom: source)
            let output = try FileHandle(forWritingTo: destination)
            defer { try? input.close(); try? output.close() }
            var hasher = SHA256()
            var copied: Int64 = 0
            while true {
                try Task.checkCancellation()
                guard let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
                try output.write(contentsOf: chunk)
                hasher.update(data: chunk)
                copied += Int64(chunk.count)
                await progress(copied)
            }
            try Task.checkCancellation()
            try output.synchronize()
            guard copied == expectedSize, DownloadStore.fileSize(destination) == copied else {
                throw DownloadError("The file changed while it was being imported")
            }
            return hasher.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    /// A content hash, so importing the same file twice (from two folders, or twice from one) is
    /// noticed. SHA-256 of the whole file, streamed; nil if it can't be read.
    nonisolated static func fingerprint(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        } catch {
            return nil
        }
        return hasher.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
