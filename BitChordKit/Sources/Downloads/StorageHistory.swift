import Foundation
import BitChordCore

/// One daily snapshot of the total on-device storage used by BitChord.
public struct DownloadStorageHistoryEntry: Codable, Hashable, Sendable, Identifiable {
    /// The local Gregorian calendar day in `yyyy-MM-dd` form.
    public let day: String
    public let totalBytes: Int64
    public let downloadedBytes: Int64?
    public let importedBytes: Int64?
    public let artworkBytes: Int64?
    public let partialBytes: Int64?
    public var id: String { day }

    /// The recorded civil day, reconstructed in the current time zone for display and charting.
    public var date: Date {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return .distantPast }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        return calendar.date(from: components) ?? .distantPast
    }

    public init(day: String, totalBytes: Int64, downloadedBytes: Int64? = nil, importedBytes: Int64? = nil,
                artworkBytes: Int64? = nil, partialBytes: Int64? = nil) {
        self.day = day
        self.totalBytes = totalBytes
        self.downloadedBytes = downloadedBytes
        self.importedBytes = importedBytes
        self.artworkBytes = artworkBytes
        self.partialBytes = partialBytes
    }

    fileprivate static func dayKey(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }
}

public enum DownloadStorageHistoryCategory: String, CaseIterable, Hashable, Sendable, Identifiable {
    case downloadedAudio
    case importedAudio
    case artwork
    case partialTransfers

    public var id: String { rawValue }

    public func value(in entry: DownloadStorageHistoryEntry) -> Int64? {
        switch self {
        case .downloadedAudio: return entry.downloadedBytes
        case .importedAudio: return entry.importedBytes
        case .artwork: return entry.artworkBytes
        case .partialTransfers: return entry.partialBytes
        }
    }
}

/// Net storage changes over the first and last retained days with complete category snapshots.
public struct DownloadStorageHistorySummary: Hashable, Sendable {
    public let totalChangeBytes: Int64
    /// The total change as a fraction of the earliest categorized total.
    public let totalChangePercent: Double
    public let largestCategory: DownloadStorageHistoryCategory?
    public let largestCategoryChangeBytes: Int64?

    private init(totalChangeBytes: Int64, totalChangePercent: Double,
                 largestCategory: DownloadStorageHistoryCategory?, largestCategoryChangeBytes: Int64?) {
        self.totalChangeBytes = totalChangeBytes
        self.totalChangePercent = totalChangePercent
        self.largestCategory = largestCategory
        self.largestCategoryChangeBytes = largestCategoryChangeBytes
    }

    /// Returns nil until two distinct, fully categorized dates with a nonzero starting total exist.
    public static func calculate(from entries: [DownloadStorageHistoryEntry]) -> Self? {
        let categorized = entries
            .filter { entry in DownloadStorageHistoryCategory.allCases.allSatisfy { $0.value(in: entry) != nil } }
            .sorted { $0.day < $1.day }
        guard let first = categorized.first, let last = categorized.last,
              first.day != last.day, first.totalBytes > 0 else { return nil }

        let totalChangeBytes = last.totalBytes - first.totalBytes
        let categoryChanges = DownloadStorageHistoryCategory.allCases.compactMap { category -> (category: DownloadStorageHistoryCategory, bytes: Int64)? in
            guard let firstBytes = category.value(in: first), let lastBytes = category.value(in: last) else { return nil }
            return (category, lastBytes - firstBytes)
        }
        let largestChange = categoryChanges.max { abs($0.bytes) < abs($1.bytes) }
        let changedCategory = largestChange?.bytes == 0 ? nil : largestChange

        return DownloadStorageHistorySummary(
            totalChangeBytes: totalChangeBytes,
            totalChangePercent: Double(totalChangeBytes) / Double(first.totalBytes),
            largestCategory: changedCategory?.category,
            largestCategoryChangeBytes: changedCategory?.bytes
        )
    }
}

/// Formats retained storage snapshots and the current total as a locale-independent CSV export.
public enum DownloadStorageHistoryCSV {
    public static func contents(entries: [DownloadStorageHistoryEntry], currentTotalBytes: Int64, on date: Date = Date()) -> String {
        let dailyRows = entries.sorted { $0.day < $1.day }.map {
            "daily,\(csvField($0.day)),\(String($0.totalBytes))"
        }
        let currentRow = "current,\(dayKey(for: date)),\(String(currentTotalBytes))"
        return (["record_type,date,total_bytes"] + dailyRows + [currentRow]).joined(separator: "\n")
    }

    public static func fileName(on date: Date = Date()) -> String {
        "storage-history-\(dayKey(for: date)).csv"
    }

    private static func dayKey(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", locale: Locale(identifier: "en_US_POSIX"),
                      components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    private static func csvField(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        guard value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") else { return value }
        return "\"\(escaped)\""
    }
}

/// Persists one current snapshot per local day and retains the latest 30 calendar days.
@MainActor
public struct DownloadStorageHistory {
    private static let fileName = "storage-history.json"
    private let files: JSONFileStore

    public init(store: DownloadStore) {
        files = JSONFileStore(directory: store.root)
    }

    /// Adds or updates today's total and category amounts, pruning snapshots outside the rolling 30-day window.
    @discardableResult
    public func record(usage: DownloadStorageUsage, artworkCacheBytes: Int64 = 0, on date: Date = Date()) -> [DownloadStorageHistoryEntry] {
        let snapshot = DownloadStorageHistoryEntry(
            day: DownloadStorageHistoryEntry.dayKey(for: date),
            totalBytes: usage.totalBytes + artworkCacheBytes,
            downloadedBytes: usage.downloadedBytes,
            importedBytes: usage.importedBytes,
            artworkBytes: usage.artworkBytes + artworkCacheBytes,
            partialBytes: usage.partialBytes
        )
        return record(snapshot: snapshot, on: date)
    }

    /// Records a total-only snapshot for callers without a storage breakdown.
    @discardableResult
    public func record(totalBytes: Int64, on date: Date = Date()) -> [DownloadStorageHistoryEntry] {
        let snapshot = DownloadStorageHistoryEntry(day: DownloadStorageHistoryEntry.dayKey(for: date), totalBytes: totalBytes)
        return record(snapshot: snapshot, on: date)
    }

    private func record(snapshot: DownloadStorageHistoryEntry, on date: Date) -> [DownloadStorageHistoryEntry] {
        let existing = load()
        var updated = existing
        if let index = updated.firstIndex(where: { $0.day == snapshot.day }) {
            updated[index] = snapshot
        } else {
            updated.append(snapshot)
        }

        let recent = Self.withinWindow(updated, endingOn: date)
        if recent != existing {
            do {
                try files.save(recent, to: Self.fileName)
            } catch {
                DebugLog.e("Downloads", "could not save storage history", error: error)
            }
        }
        return recent
    }

    /// Daily totals in chronological order, limited to the current rolling 30-day window.
    public func entries(on date: Date = Date()) -> [DownloadStorageHistoryEntry] {
        Self.withinWindow(load(), endingOn: date)
    }

    private func load() -> [DownloadStorageHistoryEntry] {
        do {
            return try files.load([DownloadStorageHistoryEntry].self, from: Self.fileName) ?? []
        } catch {
            DebugLog.w("Downloads", "could not read storage history", error: error)
            return []
        }
    }

    private static func withinWindow(_ entries: [DownloadStorageHistoryEntry], endingOn date: Date) -> [DownloadStorageHistoryEntry] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let today = calendar.startOfDay(for: date)
        let firstDay = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        let lowerBound = DownloadStorageHistoryEntry.dayKey(for: firstDay)
        let upperBound = DownloadStorageHistoryEntry.dayKey(for: today)
        return entries
            .filter { $0.day >= lowerBound && $0.day <= upperBound }
            .sorted { $0.day < $1.day }
    }
}
