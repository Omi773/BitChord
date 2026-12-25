import BitChordCore
import Foundation
import Lyrics
import Observation

struct FavoriteLyricLine: Codable, Hashable, Identifiable {
    var id: UUID
    var song: Song
    var text: String
    var timeMs: Int?
    var savedAt: Date
}

@MainActor
@Observable
final class FavoriteLyricLinesStore {
    static let shared = FavoriteLyricLinesStore()
    private(set) var lines: [FavoriteLyricLine]
    @ObservationIgnored private let defaults: UserDefaults
    private let key = "favoriteLyricLines"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "favoriteLyricLines"),
           let saved = try? JSONDecoder().decode([FavoriteLyricLine].self, from: data) {
            lines = saved
        } else {
            lines = []
        }
    }

    func contains(songId: String, timeMs: Int?, text: String) -> Bool {
        lines.contains { $0.song.videoId == songId && $0.timeMs == timeMs && $0.text == text }
    }

    func toggleFavoriteLine(song: Song, line: LyricLine) {
        if let index = lines.firstIndex(where: { $0.song.videoId == song.videoId && $0.timeMs == (line.timeMs > 0 ? line.timeMs : nil) && $0.text == line.text }) {
            lines.remove(at: index)
        } else {
            lines.insert(FavoriteLyricLine(id: UUID(), song: song, text: line.text,
                                           timeMs: line.timeMs > 0 ? line.timeMs : nil, savedAt: Date()), at: 0)
        }
        persist()
    }

    func remove(_ favorite: FavoriteLyricLine) {
        lines.removeAll { $0.id == favorite.id }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(lines) else { return }
        defaults.set(data, forKey: key)
    }
}
