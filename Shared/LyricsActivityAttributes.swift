import ActivityKit
import Foundation

/// Shared ActivityKit attributes for displaying synced lyrics on iOS Lock Screen,
/// Dynamic Island, and iOS 26+ Apple CarPlay Dashboard.
public struct LyricsActivityAttributes: ActivityAttributes {
    public let sessionId: String

    public init(sessionId: String = UUID().uuidString) {
        self.sessionId = sessionId
    }

    /// Dynamic state updated as the song progresses.
    public struct ContentState: Codable, Hashable, Sendable {
        public let trackTitle: String
        public let artistName: String
        public let previousLine: String
        public let currentLine: String
        public let nextLine: String
        public let isPlaying: Bool
        /// Normalized playback progress (0.0 ... 1.0) for paused fallback.
        public let progress: Double
        /// Estimated track start/end dates for smooth native WidgetKit progress bar animation while playing.
        public let trackStartDate: Date?
        public let trackEndDate: Date?
        /// Large single-line driving mode for easier glancing on CarPlay.
        public let useLargeFont: Bool

        public init(
            trackTitle: String,
            artistName: String,
            previousLine: String = "",
            currentLine: String,
            nextLine: String = "",
            isPlaying: Bool,
            progress: Double = 0,
            trackStartDate: Date? = nil,
            trackEndDate: Date? = nil,
            useLargeFont: Bool = false
        ) {
            self.trackTitle = trackTitle
            self.artistName = artistName
            self.previousLine = previousLine
            self.currentLine = currentLine
            self.nextLine = nextLine
            self.isPlaying = isPlaying
            self.progress = min(max(progress, 0), 1)
            self.trackStartDate = trackStartDate
            self.trackEndDate = trackEndDate
            self.useLargeFont = useLargeFont
        }
    }
}
