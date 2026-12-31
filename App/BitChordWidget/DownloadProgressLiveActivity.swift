import ActivityKit
import SwiftUI
import WidgetKit

struct DownloadProgressLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadProgressAttributes.self) { context in
            let state = context.state
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(SharedStrings.downloadActivityTitle, systemImage: "arrow.down.circle.fill")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(state.progressPercent)%")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.currentTrackTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(state.currentTrackArtist)
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.72))
                }
                ProgressView(value: Double(state.progressPercent), total: 100)
                    .tint(.cyan)
                HStack(spacing: 6) {
                    Text("\(state.finishedCount) / \(state.totalCount)")
                        .monospacedDigit()
                    if state.failedCount > 0 {
                        Label("\(state.failedCount)", systemImage: "exclamationmark.triangle.fill")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.orange)
                    }
                    Spacer(minLength: 4)
                    if context.isStale {
                        Text(SharedStrings.downloadActivityStale)
                            .lineLimit(1)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
                .font(.caption2)
            }
            .foregroundStyle(.white)
            .padding(14)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.cyan)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(state.progressPercent)%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .frame(width: 42, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SharedStrings.downloadActivityTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(state.currentTrackTitle)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: Double(state.progressPercent), total: 100)
                            .tint(.cyan)
                        HStack(spacing: 4) {
                            Text(state.currentTrackArtist)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(state.finishedCount) / \(state.totalCount)")
                                .monospacedDigit()
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.cyan)
            } compactTrailing: {
                Text("\(state.progressPercent)%")
                    .font(.caption2.monospacedDigit())
                    .frame(width: 34)
            } minimal: {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.cyan)
            }
            .keylineTint(.cyan)
        }
    }
}
