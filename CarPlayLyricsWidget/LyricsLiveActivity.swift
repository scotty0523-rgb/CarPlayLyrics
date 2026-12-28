import ActivityKit
import SwiftUI
import WidgetKit

struct LyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsActivityAttributes.self) { context in
            LyricsLiveActivityRootView(state: context.state)
                .activityBackgroundTint(Color(red: 0.08, green: 0.09, blue: 0.14).opacity(0.92))
                .activitySystemActionForegroundColor(.pink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.isPlaying ? "waveform" : "music.note")
                        .foregroundStyle(.pink)
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.artistName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.trackTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.currentLine)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if !context.state.nextLine.isEmpty {
                            Text(context.state.nextLine)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "waveform" : "music.note")
                    .foregroundStyle(.pink)
            } compactTrailing: {
                Text(context.state.currentLine)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 110)
            } minimal: {
                Image(systemName: "music.note")
                    .foregroundStyle(.pink)
            }
        }
        .supplementalActivityFamilies([.small, .medium])
    }
}

/// Adapts layout between `.small` (CarPlay Dashboard & Apple Watch Smart Stack)
/// and `.medium` (iPhone Lock Screen & StandBy).
private struct LyricsLiveActivityRootView: View {
    @Environment(\.activityFamily) private var activityFamily
    let state: LyricsActivityAttributes.ContentState

    var body: some View {
        switch activityFamily {
        case .small:
            carPlayCompactView
        default:
            lockScreenMediumView
        }
    }

    /// High-contrast, glanceable layout designed specifically for CarPlay Dashboard (iOS 26+).
    private var carPlayCompactView: some View {
        VStack(alignment: .leading, spacing: state.useLargeFont ? 5 : 4) {
            HStack(spacing: 6) {
                Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.pink)
                Text(state.trackTitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                Spacer()
            }

            if state.useLargeFont {
                // Driving Large-Font Mode: focus exclusively on the current line for instant glanceability
                Text(state.currentLine)
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            } else {
                // Standard Mode: current line + upcoming line preview
                Text(state.currentLine)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)

                if !state.nextLine.isEmpty {
                    Text(state.nextLine)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            smoothProgressBar
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Richer Lock Screen / StandBy layout showing track header, current line, next line, and real-time progress bar.
    private var lockScreenMediumView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: state.isPlaying ? "waveform" : "music.note")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.pink)

                Text(state.trackTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text("•")
                    .foregroundStyle(.white.opacity(0.4))

                Text(state.artistName)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)

                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(state.currentLine)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)

                if !state.nextLine.isEmpty {
                    Text(state.nextLine)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            smoothProgressBar
        }
        .padding(14)
    }

    /// Uses native `timerInterval` when playing so WidgetKit animates progress smoothly at 60fps
    /// with zero ActivityKit update budget cost.
    @ViewBuilder
    private var smoothProgressBar: some View {
        if state.isPlaying,
           let start = state.trackStartDate,
           let end = state.trackEndDate,
           end > start {
            ProgressView(timerInterval: start...end, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .tint(.pink)
            .scaleEffect(x: 1, y: 0.65, anchor: .center)
        } else {
            ProgressView(value: state.progress)
                .tint(.pink.opacity(0.7))
                .scaleEffect(x: 1, y: 0.65, anchor: .center)
        }
    }
}
