import BitChordCore
import PlaybackQueue
import Replay
import SwiftUI

struct ListeningInsightsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(PlayerController.self) private var player
    @State private var period: ReplayPeriod = .thisYear
    @State private var summary: ReplaySummary?
    @State private var loading = true
    @State private var selectedMonth = ReplayMonth(Date(), calendar: .current)
    @State private var availableMonths: [ReplayMonth] = []
    @State private var dailyTotals: [Int: Int64] = [:]
    @State private var selectedDay: Int?
    @State private var dailyLoading = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                ReplayPeriodPicker(selected: period, ink: Color.accentColor, dark: false) { period = $0 }
                    .frame(maxWidth: .infinity, alignment: .center)

                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 50)
                } else {
                    if let summary, !summary.isEmpty {
                        listeningTotal(summary)
                        tracks(summary.songs)
                        artists(summary.artists)
                    } else {
                        ContentUnavailableView(L10n.insightsEmptyTitle, systemImage: "chart.bar.xaxis",
                                               description: Text(L10n.insightsEmptyDescription))
                            .frame(maxWidth: .infinity).padding(.vertical, 24)
                            .accessibilityIdentifier("insights.empty")
                    }
                    dailyCalendar
                }
            }
            .padding(.horizontal, AppTheme.gutter)
            .padding(.top, 14)
            .padding(.bottom, 36)
        }
        .navigationTitle(L10n.listeningInsights)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: period) {
            loading = true
            let selected = period
            let stats = app.replayStats
            let loaded = await Task.detached(priority: .userInitiated) {
                (stats.summary(for: selected), stats.months())
            }.value
            guard !Task.isCancelled, selected == period else { return }
            summary = loaded.0
            availableMonths = loaded.1
            loading = false
            let current = ReplayMonth(Date(), calendar: .current)
            switch selected {
            case .thisMonth:
                selectedMonth = current
            case .thisYear:
                if selectedMonth.year != current.year || selectedMonth.month > current.month {
                    selectedMonth = current
                }
            case .allTime:
                if selectedMonth > current { selectedMonth = current }
                if let first = loaded.1.first, selectedMonth < first { selectedMonth = first }
            }
        }
        .task(id: selectedMonth) {
            dailyLoading = true
            dailyTotals = [:]
            selectedDay = nil
            let month = selectedMonth
            let stats = app.replayStats
            let totals = await Task.detached(priority: .utility) { stats.dailyTotals(for: month) }.value
            guard !Task.isCancelled, month == selectedMonth else { return }
            dailyTotals = totals
            dailyLoading = false
            if let currentDay = Calendar.current.dateComponents([.day], from: Date()).day,
               month == ReplayMonth(Date(), calendar: .current), totals[currentDay] != nil {
                selectedDay = currentDay
            } else {
                selectedDay = totals.keys.sorted().first
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.listeningInsights")
    }

    private func listeningTotal(_ summary: ReplaySummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.totalListeningTime.uppercased())
                .font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(.secondary)
            Text(ReplayText.listening(summary.totalMs))
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
            Text(summary.label)
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier("insights.total")
    }

    private func tracks(_ songs: [ReplayRankedSong]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.topTracks).font(.title3.weight(.bold))
            ForEach(Array(songs.prefix(5).enumerated()), id: \.offset) { index, ranked in
                Button {
                    player.playSong(ranked.song, source: QueueSource(title: L10n.listeningInsights, type: .queue))
                } label: {
                    HStack(spacing: 12) {
                        Text("\(index + 1)").font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(width: 18)
                        ArtworkImage(song: ranked.song, pixels: ArtworkSize.row, cornerRadius: 7)
                            .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 7))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ranked.song.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                            Text(ranked.song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text(ReplayText.listening(ranked.ms)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("insights.track.\(index)")
            }
        }
    }

    private func artists(_ entries: [ReplayRankedEntry]) -> some View {
        let maximum = max(entries.prefix(5).map(\.ms).max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 14) {
            Text(L10n.topArtists).font(.title3.weight(.bold))
            ForEach(Array(entries.prefix(5).enumerated()), id: \.offset) { index, entry in
                HStack(spacing: 12) {
                    Text("\(index + 1)").font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(width: 18)
                    ArtworkImage(entry.artworkUrl, pixels: ArtworkSize.row, cornerRadius: 22)
                        .frame(width: 44, height: 44).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(ReplayText.listening(entry.ms)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        GeometryReader { geometry in
                            Capsule().fill(Color.accentColor.opacity(0.14)).overlay(alignment: .leading) {
                                Capsule().fill(Color.accentColor).frame(width: max(4, geometry.size.width * CGFloat(entry.ms) / CGFloat(maximum)))
                            }
                        }
                        .frame(height: 4)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var dailyCalendar: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.dailyListening).font(.title3.weight(.bold))
            HStack {
                Button { changeMonth(by: -1) } label: {
                    Image(systemName: "chevron.left").frame(width: 40, height: 40)
                }
                .disabled(selectedMonth <= monthBounds.lowerBound)
                .accessibilityLabel(L10n.previousMonth)
                Spacer()
                Text(monthTitle).font(.headline)
                    .accessibilityIdentifier("insights.calendar.month")
                Spacer()
                Button { changeMonth(by: 1) } label: {
                    Image(systemName: "chevron.right").frame(width: 40, height: 40)
                }
                .disabled(selectedMonth >= monthBounds.upperBound)
                .accessibilityLabel(L10n.nextMonth)
            }
            .buttonStyle(.plain)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 6) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, weekday in
                    Text(weekday).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                ForEach(0..<calendarLeadingDays, id: \.self) { _ in
                    Color.clear.frame(height: 38).accessibilityHidden(true)
                }
                ForEach(1...daysInSelectedMonth, id: \.self) { day in
                    dayButton(day)
                }
            }
            .accessibilityIdentifier("insights.calendar.grid")

            if dailyLoading {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 4)
            } else if let selectedDay, let total = dailyTotals[selectedDay] {
                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedDateLabel(selectedDay)).font(.subheadline.weight(.semibold))
                    Text(ReplayText.listening(total)).font(.title2.weight(.bold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("insights.calendar.selectedDay")
            } else {
                Text(L10n.noDailyListening)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                    .accessibilityIdentifier("insights.calendar.emptyDay")
            }
        }
        .accessibilityIdentifier("insights.calendar")
    }

    private func dayButton(_ day: Int) -> some View {
        let total = dailyTotals[day] ?? 0
        let maximum = max(dailyTotals.values.max() ?? 0, 1)
        let selected = selectedDay == day
        let active = total > 0
        return Button {
            selectedDay = day
        } label: {
            Text("\(day)")
                .font(.subheadline.weight(selected ? .bold : .regular))
                .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background {
                    if selected {
                        Circle().fill(Color.accentColor)
                    } else if active {
                        Circle().fill(Color.accentColor.opacity(0.10 + 0.30 * Double(total) / Double(maximum)))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dayAccessibilityLabel(day, total: total))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("insights.calendar.day.\(day)")
    }

    private var calendar: Calendar { .current }

    private var weekdaySymbols: [String] {
        let symbols = DateFormatter().veryShortStandaloneWeekdaySymbols ?? []
        guard !symbols.isEmpty else { return [] }
        let start = min(max(calendar.firstWeekday - 1, 0), symbols.count - 1)
        return Array(symbols[start...]) + Array(symbols[..<start])
    }

    private var calendarLeadingDays: Int { ListeningInsightsCalendar.leadingDays(in: selectedMonth, calendar: calendar) }

    private var daysInSelectedMonth: Int { ListeningInsightsCalendar.days(in: selectedMonth, calendar: calendar) }

    private var monthBounds: ClosedRange<ReplayMonth> {
        let current = ReplayMonth(Date(), calendar: calendar)
        switch period {
        case .thisMonth:
            return current...current
        case .thisYear:
            let first = ReplayMonth(year: current.year, month: 1)
            return first...current
        case .allTime:
            let first = min(availableMonths.first ?? current, current)
            return first...current
        }
    }

    private var monthTitle: String {
        let formatter = DateFormatter()
        formatter.locale = LanguageBundle.locale
        formatter.calendar = calendar
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        let date = calendar.date(from: DateComponents(year: selectedMonth.year, month: selectedMonth.month, day: 1)) ?? Date()
        return formatter.string(from: date)
    }

    private func selectedDateLabel(_ day: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = LanguageBundle.locale
        formatter.calendar = calendar
        formatter.setLocalizedDateFormatFromTemplate("MMMM d, yyyy")
        let date = calendar.date(from: DateComponents(year: selectedMonth.year, month: selectedMonth.month, day: day)) ?? Date()
        return formatter.string(from: date)
    }

    private func dayAccessibilityLabel(_ day: Int, total: Int64) -> String {
        let date = selectedDateLabel(day)
        return total > 0 ? "\(date), \(ReplayText.listening(total))" : "\(date), \(L10n.noDailyListening)"
    }

    private func changeMonth(by offset: Int) {
        let next = selectedMonth.advanced(by: offset)
        guard monthBounds.contains(next) else { return }
        Haptics.shared.play(.select)
        selectedMonth = next
    }
}

enum ListeningInsightsCalendar {
    static func leadingDays(in month: ReplayMonth, calendar: Calendar) -> Int {
        guard let first = calendar.date(from: DateComponents(year: month.year, month: month.month, day: 1)) else { return 0 }
        return (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
    }

    static func days(in month: ReplayMonth, calendar: Calendar) -> Int {
        guard let date = calendar.date(from: DateComponents(year: month.year, month: month.month, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: date) else { return 0 }
        return range.count
    }
}
