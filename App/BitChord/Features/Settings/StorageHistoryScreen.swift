import BitChordCore
import Charts
import Downloads
import Foundation
import SwiftUI

/// A rolling month of daily on-device storage snapshots.
struct StorageHistoryScreen: View {
    @Environment(AppModel.self) private var app
    @State private var currentBytes: Int64?
    @State private var entries: [DownloadStorageHistoryEntry] = []
    @State private var expandedDayIDs: Set<String> = []
    @State private var selectedMetric: StorageHistoryMetric = .total
    @State private var selectedRange: StorageHistoryRange = .thirtyDays
    @State private var visibleCategories = Set(StorageHistoryCategory.allCases)
    @State private var exportURL: URL?
    @State private var isRefreshing = false

    var body: some View {
        List {
            if let currentBytes {
                Section {
                    HStack {
                        Text(L10n.tr("storage_history_current"))
                        Spacer()
                        Text(DownloadStorageUsage.formatted(currentBytes))
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings.storageHistory.current")
                }

                if entries.isEmpty {
                    Section {
                        Text(L10n.tr("storage_history_empty"))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    if let summary = DownloadStorageHistorySummary.calculate(from: visibleEntries) {
                        StorageHistoryTrendSummarySection(summary: summary)
                    }

                    Section {
                        Picker(L10n.tr("storage_history_range"), selection: $selectedRange) {
                            ForEach(StorageHistoryRange.allCases) { range in
                                Text(range.title).tag(range)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("settings.storageHistory.range")

                        Picker(L10n.tr("storage_history_chart_data"), selection: $selectedMetric) {
                            ForEach(StorageHistoryMetric.allCases) { metric in
                                Text(metric.title).tag(metric)
                            }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("settings.storageHistory.chartMetric")

                        StorageHistoryChart(entries: visibleEntries, metric: selectedMetric,
                                            visibleCategories: visibleCategories, range: selectedRange)
                            .frame(height: 180)
                            .accessibilityLabel(selectedMetric == .categoryComparison
                                                ? selectedMetric.title
                                                : selectedRange.trendTitle)
                            .accessibilityIdentifier("settings.storageHistory.chart")
                        if selectedMetric == .categoryComparison {
                            StorageHistoryCategoryLegend(visibleCategories: $visibleCategories)
                        }
                    } header: {
                        Text(selectedRange.trendTitle)
                    }

                    Section {
                        ForEach(dailyRows) { row in
                            DisclosureGroup(isExpanded: expansionBinding(for: row.id)) {
                                StorageHistoryCategoryBreakdown(entry: row.entry)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.entry.date, format: .dateTime.month(.abbreviated).day().year())
                                        if let change = row.change {
                                            Label(change.detail, systemImage: change.direction.symbol)
                                                .font(.caption)
                                                .foregroundStyle(change.direction.color)
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.8)
                                                .accessibilityLabel(L10n.tr(change.direction.localizationKey))
                                                .accessibilityValue(change.detail)
                                        }
                                    }
                                    Spacer()
                                    Text(DownloadStorageUsage.formatted(row.entry.totalBytes))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                .accessibilityElement(children: .combine)
                            }
                            .accessibilityIdentifier("settings.storageHistory.day.\(row.id)")
                        }
                    } header: {
                        Text(L10n.tr("storage_history_daily_totals"))
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .settingsGroupList()
        .navigationTitle(L10n.tr("storage_history_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let exportURL {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: exportURL, subject: Text(L10n.tr("storage_history_title"))) {
                        Label(L10n.tr("storage_history_export"), systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("settings.storageHistory.export")
                }
            }
        }
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private var visibleEntries: [DownloadStorageHistoryEntry] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let today = calendar.startOfDay(for: Date())
        let firstDay = calendar.date(byAdding: .day, value: 1 - selectedRange.dayCount, to: today) ?? today
        let dayAfterToday = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        return entries.filter { $0.date >= firstDay && $0.date < dayAfterToday }
    }

    private var dailyRows: [StorageHistoryDayRow] {
        let chronological = visibleEntries.sorted { $0.day < $1.day }
        return Array(chronological.enumerated().map { element in
            let (index, entry) = element
            let change = index > 0
                ? StorageHistoryDayChange(previousBytes: chronological[index - 1].totalBytes, currentBytes: entry.totalBytes)
                : nil
            return StorageHistoryDayRow(entry: entry, change: change)
        }.reversed())
    }

    private func expansionBinding(for day: String) -> Binding<Bool> {
        Binding(
            get: { expandedDayIDs.contains(day) },
            set: { isExpanded in
                if isExpanded {
                    expandedDayIDs.insert(day)
                } else {
                    expandedDayIDs.remove(day)
                }
            }
        )
    }

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let library = app.downloadLibrary
        let usage = await library.storageUsageAsync()
        let artworkCacheBytes = await Task.detached(priority: .utility) {
            ArtworkImageCache.shared.diskUsage()
        }.value
        let total = usage.totalBytes + artworkCacheBytes
        let date = Date()
        let updatedEntries = DownloadStorageHistory(store: library.store)
            .record(usage: usage, artworkCacheBytes: artworkCacheBytes, on: date)
        currentBytes = total
        entries = updatedEntries
        prepareExport(entries: updatedEntries, currentBytes: total, on: date)
    }

    private func prepareExport(entries: [DownloadStorageHistoryEntry], currentBytes: Int64, on date: Date) {
        let url = FileManager.default.temporaryDirectory.appending(path: DownloadStorageHistoryCSV.fileName(on: date))
        let contents = DownloadStorageHistoryCSV.contents(entries: entries, currentTotalBytes: currentBytes, on: date)
        do {
            try Data(contents.utf8).write(to: url, options: .atomic)
            exportURL = url
        } catch {
            exportURL = nil
            DebugLog.e("StorageHistory", "could not prepare storage history CSV", error: error)
        }
    }
}

private struct StorageHistoryTrendSummarySection: View {
    let summary: DownloadStorageHistorySummary

    var body: some View {
        Section {
            HStack {
                Text(L10n.tr("storage_history_summary_total"))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(totalChangeDetail)
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)

            HStack {
                Text(L10n.tr("storage_history_summary_largest_category"))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let category = summary.largestCategory,
                   let changeBytes = summary.largestCategoryChangeBytes {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(category.title)
                        Text(signedBytes(changeBytes))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } else {
                    Text(L10n.tr("storage_history_summary_no_category_change"))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        } header: {
            Text(L10n.tr("storage_history_summary_title"))
        }
        .accessibilityIdentifier("settings.storageHistory.summary")
    }

    private var totalChangeDetail: String {
        let percentage = abs(summary.totalChangePercent)
            .formatted(.percent.precision(.fractionLength(1)).locale(LanguageBundle.locale))
        let signedPercentage: String
        if summary.totalChangePercent > 0 {
            signedPercentage = "+\(percentage)"
        } else if summary.totalChangePercent < 0 {
            signedPercentage = "−\(percentage)"
        } else {
            signedPercentage = percentage
        }
        return String(format: L10n.tr("storage_history_change_format"), locale: LanguageBundle.locale,
                      signedBytes(summary.totalChangeBytes), signedPercentage)
    }

    private func signedBytes(_ bytes: Int64) -> String {
        let magnitude = DownloadStorageUsage.formatted(abs(bytes))
        if bytes > 0 { return "+\(magnitude)" }
        if bytes < 0 { return "−\(magnitude)" }
        return magnitude
    }
}

private extension DownloadStorageHistoryCategory {
    var title: String {
        switch self {
        case .downloadedAudio: return L10n.tr("storage_downloaded_audio")
        case .importedAudio: return L10n.tr("storage_imported_audio")
        case .artwork: return L10n.tr("storage_artwork")
        case .partialTransfers: return L10n.tr("storage_partial_transfers")
        }
    }
}

private struct StorageHistoryCategoryBreakdown: View {
    let entry: DownloadStorageHistoryEntry

    @ViewBuilder
    var body: some View {
        if let downloadedBytes = entry.downloadedBytes,
           let importedBytes = entry.importedBytes,
           let artworkBytes = entry.artworkBytes,
           let partialBytes = entry.partialBytes {
            VStack(spacing: 8) {
                metricRow(L10n.tr("storage_downloaded_audio"), bytes: downloadedBytes)
                metricRow(L10n.tr("storage_imported_audio"), bytes: importedBytes)
                metricRow(L10n.tr("storage_history_artwork_including_cache"), bytes: artworkBytes)
                metricRow(L10n.tr("storage_partial_transfers"), bytes: partialBytes)
                metricRow(L10n.tr("storage_total_used"), bytes: entry.totalBytes)
                    .fontWeight(.semibold)
            }
            .padding(.vertical, 6)
            .accessibilityIdentifier("settings.storageHistory.breakdown.\(entry.id)")
        } else {
            Text(L10n.tr("storage_history_category_unavailable"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .accessibilityIdentifier("settings.storageHistory.breakdown.unavailable.\(entry.id)")
        }
    }

    private func metricRow(_ title: String, bytes: Int64) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(DownloadStorageUsage.formatted(bytes))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct StorageHistoryDayRow: Identifiable {
    let entry: DownloadStorageHistoryEntry
    let change: StorageHistoryDayChange?

    var id: String { entry.id }
}

private enum StorageHistoryChangeDirection {
    case increase
    case decrease
    case unchanged

    var symbol: String {
        switch self {
        case .increase: return "arrow.up.right"
        case .decrease: return "arrow.down.right"
        case .unchanged: return "equal"
        }
    }

    var color: Color {
        switch self {
        case .increase: return .red
        case .decrease: return .green
        case .unchanged: return .secondary
        }
    }

    var localizationKey: String {
        switch self {
        case .increase: return "storage_history_change_increase"
        case .decrease: return "storage_history_change_decrease"
        case .unchanged: return "storage_history_change_unchanged"
        }
    }
}

private struct StorageHistoryDayChange {
    let previousBytes: Int64
    let currentBytes: Int64

    private var deltaBytes: Int64 { currentBytes - previousBytes }

    var direction: StorageHistoryChangeDirection {
        if deltaBytes > 0 { return .increase }
        if deltaBytes < 0 { return .decrease }
        return .unchanged
    }

    private var percentageChange: Double? {
        guard previousBytes != 0 else { return deltaBytes == 0 ? 0 : nil }
        return Double(deltaBytes) / Double(previousBytes)
    }

    var detail: String {
        let magnitude = DownloadStorageUsage.formatted(abs(deltaBytes))
        let signedBytes: String
        switch direction {
        case .increase: signedBytes = "+\(magnitude)"
        case .decrease: signedBytes = "−\(magnitude)"
        case .unchanged: signedBytes = magnitude
        }

        let percentage: String
        if let percentageChange {
            let magnitude = abs(percentageChange).formatted(.percent.precision(.fractionLength(1)).locale(LanguageBundle.locale))
            switch direction {
            case .increase: percentage = "+\(magnitude)"
            case .decrease: percentage = "−\(magnitude)"
            case .unchanged: percentage = magnitude
            }
        } else {
            percentage = L10n.tr("storage_history_percent_unavailable")
        }

        return String(format: L10n.tr("storage_history_change_format"), locale: LanguageBundle.locale, signedBytes, percentage)
    }
}

private enum StorageHistoryCategory: String, CaseIterable, Identifiable {
    case downloadedAudio
    case importedAudio
    case artwork
    case partialTransfers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .downloadedAudio: return L10n.tr("storage_downloaded_audio")
        case .importedAudio: return L10n.tr("storage_imported_audio")
        case .artwork: return L10n.tr("storage_artwork")
        case .partialTransfers: return L10n.tr("storage_partial_transfers")
        }
    }

    var color: Color {
        switch self {
        case .downloadedAudio: return .blue
        case .importedAudio: return .orange
        case .artwork: return .purple
        case .partialTransfers: return .green
        }
    }

    func value(for entry: DownloadStorageHistoryEntry) -> Int64? {
        switch self {
        case .downloadedAudio: return entry.downloadedBytes
        case .importedAudio: return entry.importedBytes
        case .artwork: return entry.artworkBytes
        case .partialTransfers: return entry.partialBytes
        }
    }
}

private enum StorageHistoryRange: String, CaseIterable, Identifiable {
    case sevenDays
    case thirtyDays

    var id: String { rawValue }

    var dayCount: Int {
        switch self {
        case .sevenDays: return 7
        case .thirtyDays: return 30
        }
    }

    var title: String {
        switch self {
        case .sevenDays: return L10n.tr("storage_history_range_7_days")
        case .thirtyDays: return L10n.tr("storage_history_range_30_days")
        }
    }

    var trendTitle: String {
        switch self {
        case .sevenDays: return L10n.tr("storage_history_trend_7_days")
        case .thirtyDays: return L10n.tr("storage_history_trend")
        }
    }
}

private enum StorageHistoryMetric: String, CaseIterable, Identifiable {
    case total
    case downloadedAudio
    case importedAudio
    case artwork
    case partialTransfers
    case categoryComparison

    var id: String { rawValue }

    var title: String {
        switch self {
        case .total: return L10n.tr("storage_history_current")
        case .categoryComparison: return L10n.tr("storage_history_category_comparison")
        case .downloadedAudio: return StorageHistoryCategory.downloadedAudio.title
        case .importedAudio: return StorageHistoryCategory.importedAudio.title
        case .artwork: return StorageHistoryCategory.artwork.title
        case .partialTransfers: return StorageHistoryCategory.partialTransfers.title
        }
    }

    private var category: StorageHistoryCategory? {
        switch self {
        case .total, .categoryComparison: return nil
        case .downloadedAudio: return .downloadedAudio
        case .importedAudio: return .importedAudio
        case .artwork: return .artwork
        case .partialTransfers: return .partialTransfers
        }
    }

    func value(for entry: DownloadStorageHistoryEntry) -> Int64? {
        if self == .total { return entry.totalBytes }
        return category?.value(for: entry)
    }
}

private struct StorageHistoryCategoryLegend: View {
    @Binding var visibleCategories: Set<StorageHistoryCategory>

    private let columns = [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(StorageHistoryCategory.allCases) { category in
                let isVisible = visibleCategories.contains(category)
                Button {
                    var updatedCategories = visibleCategories
                    if isVisible {
                        updatedCategories.remove(category)
                    } else {
                        updatedCategories.insert(category)
                    }
                    visibleCategories = updatedCategories
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(category.color.opacity(isVisible ? 1 : 0.35))
                            .frame(width: 7, height: 7)
                        Text(category.title)
                            .font(.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        Image(systemName: isVisible ? "checkmark.circle.fill" : "circle")
                            .font(.caption)
                            .foregroundStyle(category.color.opacity(isVisible ? 1 : 0.35))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.title)
                .accessibilityValue(L10n.tr(isVisible ? "storage_history_category_shown" : "storage_history_category_hidden"))
                .accessibilityIdentifier("settings.storageHistory.categoryLegend.\(category.id)")
            }
        }
        .padding(.vertical, 4)
    }
}

private struct StorageHistoryCategoryPoint: Identifiable {
    let day: String
    let date: Date
    let category: StorageHistoryCategory
    let bytes: Int64

    var id: String { "\(day)-\(category.id)" }
}

private struct StorageHistoryChart: View {
    let entries: [DownloadStorageHistoryEntry]
    let metric: StorageHistoryMetric
    let visibleCategories: Set<StorageHistoryCategory>
    let range: StorageHistoryRange

    private var dateRange: ClosedRange<Date> {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let today = calendar.startOfDay(for: Date())
        let firstDay = calendar.date(byAdding: .day, value: 1 - range.dayCount, to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        return firstDay...end
    }

    private var categoryPoints: [StorageHistoryCategoryPoint] {
        entries.sorted { $0.day < $1.day }.flatMap { entry in
            StorageHistoryCategory.allCases.compactMap { category in
                guard visibleCategories.contains(category), let bytes = category.value(for: entry) else { return nil }
                return StorageHistoryCategoryPoint(day: entry.day, date: entry.date, category: category, bytes: bytes)
            }
        }
    }

    private var categoryTotals: [Int64] {
        entries.compactMap { entry in
            let values = StorageHistoryCategory.allCases
                .filter { visibleCategories.contains($0) }
                .compactMap { $0.value(for: entry) }
            guard !values.isEmpty, values.count == visibleCategories.count else { return nil }
            return values.reduce(Int64(0), +)
        }
    }

    private var bytesRange: ClosedRange<Double> {
        if metric == .categoryComparison {
            guard let maximum = categoryTotals.map({ Double($0) }).max() else { return 0...1 }
            return 0...(maximum + max(maximum * 0.08, 1))
        }

        let values = entries.compactMap { entry in metric.value(for: entry).map { Double($0) } }
        guard let minimum = values.min(), let maximum = values.max() else { return 0...1 }
        let padding = max((maximum - minimum) * 0.08, max(maximum * 0.02, 1))
        return max(0, minimum - padding)...(maximum + padding)
    }

    var body: some View {
        Chart {
            if metric == .categoryComparison {
                ForEach(categoryPoints) { point in
                    AreaMark(
                        x: .value(L10n.tr("storage_history_day"), point.date),
                        y: .value(metric.title, Double(point.bytes)),
                        series: .value("Category", point.category.id),
                        stacking: .standard
                    )
                    .foregroundStyle(point.category.color.opacity(0.78))
                }
            } else {
                ForEach(entries) { entry in
                    if let bytes = metric.value(for: entry) {
                        LineMark(
                            x: .value(L10n.tr("storage_history_day"), entry.date),
                            y: .value(metric.title, Double(bytes))
                        )
                        .interpolationMethod(.linear)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .foregroundStyle(Color.accentColor)

                        PointMark(
                            x: .value(L10n.tr("storage_history_day"), entry.date),
                            y: .value(metric.title, Double(bytes))
                        )
                        .foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
        .chartXScale(domain: dateRange)
        .chartYScale(domain: bytesRange)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let bytes = value.as(Double.self) {
                        Text(DownloadStorageUsage.formatted(Int64(bytes)))
                    }
                }
            }
        }
        .overlay {
            if metric == .categoryComparison && visibleCategories.isEmpty {
                Text(L10n.tr("storage_history_no_categories_selected"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
    }
}
