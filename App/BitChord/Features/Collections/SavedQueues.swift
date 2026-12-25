import BitChordCore
import Foundation
import Observation
import PlaybackQueue
import SwiftUI

struct SavedQueue: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var songs: [Song]
}

@MainActor
@Observable
final class SavedQueuesStore {
    private(set) var queues: [SavedQueue] = []

    @ObservationIgnored private let files: JSONFileStore
    @ObservationIgnored private var loaded = false
    private static let fileName = "saved-queues.json"

    init(files: JSONFileStore = .applicationSupport("SavedQueues")) {
        self.files = files
        _ = loadIfNeeded()
    }

    @discardableResult
    func save(name: String, songs: [Song]) -> SavedQueue? {
        guard loadIfNeeded(), !songs.isEmpty else { return nil }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return nil }
        let saved = SavedQueue(id: UUID().uuidString.lowercased(), name: cleanName, songs: songs)
        guard persist([saved] + queues) else { return nil }
        return saved
    }

    func rename(_ id: String, to name: String) {
        guard loadIfNeeded() else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, queues.contains(where: { $0.id == id }) else { return }
        let updated = queues.map { queue -> SavedQueue in
            guard queue.id == id else { return queue }
            var renamed = queue
            renamed.name = cleanName
            return renamed
        }
        _ = persist(updated)
    }

    func delete(_ id: String) {
        guard loadIfNeeded(), queues.contains(where: { $0.id == id }) else { return }
        _ = persist(queues.filter { $0.id != id })
    }

    @discardableResult
    private func loadIfNeeded() -> Bool {
        guard !loaded else { return true }
        do {
            queues = try files.load([SavedQueue].self, from: Self.fileName) ?? []
            loaded = true
            return true
        } catch is DecodingError {
            let url = files.url(for: Self.fileName)
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("corrupt"))
            queues = []
            loaded = true
            return true
        } catch {
            DebugLog.e("SavedQueues", "could not read saved queues", error: error)
            return false
        }
    }

    private func persist(_ next: [SavedQueue]) -> Bool {
        do {
            try files.save(next, to: Self.fileName)
            queues = next
            return true
        } catch {
            DebugLog.e("SavedQueues", "could not save saved queues", error: error)
            return false
        }
    }
}

struct SavedQueuesScreen: View {
    @Environment(PlayerController.self) private var player
    @State private var store = SavedQueuesStore()
    private enum NamePrompt: Equatable {
        case save
        case rename(String)
    }

    @State private var namePrompt: NamePrompt?
    @State private var queueName = ""

    private var promptTitle: String {
        switch namePrompt {
        case .some(.rename(_)): L10n.rename
        case .some(.save), .none: L10n.saveQueue
        }
    }

    private var currentAndUpcoming: [Song] {
        guard player.currentSong != nil, player.queueState.songs.indices.contains(player.currentIndex) else { return [] }
        return Array(player.queueState.songs.dropFirst(player.currentIndex))
    }

    var body: some View {
        Group {
            if store.queues.isEmpty {
                ContentUnavailableView(L10n.savedQueuesEmptyTitle, systemImage: "music.note.list",
                                       description: Text(L10n.savedQueuesEmptyDescription))
                    .accessibilityIdentifier("savedQueues.empty")
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.queues) { saved in
                            Button {
                                _ = player.play(saved.songs, startAt: 0, source: QueueSource(title: saved.name, type: .queue))
                            } label: {
                                SavedQueueCard(queue: saved)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                    Button(L10n.rename) {
                                        queueName = saved.name
                                        namePrompt = .rename(saved.id)
                                    }
                                    Button(L10n.delete, role: .destructive) { store.delete(saved.id) }
                                }
                                .accessibilityIdentifier("savedQueues.card")
                        }
                    }
                    .padding(.horizontal, AppTheme.gutter)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
            }
        }
        .navigationTitle(L10n.savedQueues)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    queueName = ""
                    namePrompt = .save
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(currentAndUpcoming.isEmpty)
                .accessibilityLabel(L10n.saveQueue)
                .accessibilityIdentifier("savedQueues.save")
            }
        }
        .alert(promptTitle, isPresented: Binding(
            get: { namePrompt != nil },
            set: { if !$0 { namePrompt = nil } }
        )) {
            TextField(L10n.name, text: $queueName)
            Button(L10n.cancel, role: .cancel) { namePrompt = nil }
            Button(L10n.save) {
                switch namePrompt {
                case .some(.save):
                    _ = store.save(name: queueName, songs: currentAndUpcoming)
                case .some(.rename(let id)):
                    store.rename(id, to: queueName)
                case .none:
                    break
                }
                namePrompt = nil
            }
            .disabled(queueName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text(L10n.name)
        }
        .accessibilityIdentifier("screen.savedQueues")
    }
}

private struct SavedQueueCard: View {
    let queue: SavedQueue

    var body: some View {
        HStack(spacing: 14) {
            ArtworkImage(song: queue.songs.first, pixels: ArtworkSize.row, cornerRadius: 10)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(queue.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                Text(L10n.songCountPlural(queue.songs.count)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: AppSymbol.play)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
