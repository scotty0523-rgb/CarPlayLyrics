import ActivityKit
import Foundation

/// Manages the lifecycle and throttled updates of the Lyrics Live Activity
/// (displayed on iPhone Lock Screen, Dynamic Island, and iOS 26+ CarPlay Dashboard).
@MainActor
public final class LiveActivityManager: ObservableObject {
    @Published public private(set) var isActive: Bool = false
    @Published public private(set) var lastError: String?

    private var currentActivity: Activity<LyricsActivityAttributes>?
    private var lastPushedState: LyricsActivityAttributes.ContentState?
    private var stateObserverTask: Task<Void, Never>?

    public init() {
        // Reattach to any existing Live Activity if the app was relaunched
        if let existing = Activity<LyricsActivityAttributes>.activities.first {
            self.currentActivity = existing
            self.isActive = (existing.activityState == .active)
            observeActivityState(existing)
        }
    }

    public var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    public func start(initialState: LyricsActivityAttributes.ContentState) {
        guard areActivitiesEnabled else {
            lastError = "請先到 iPhone「設定 → App → CarPlayLyrics」開啟即時動態（Live Activities）。"
            return
        }

        Task {
            stateObserverTask?.cancel()
            for activity in Activity<LyricsActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }

            let attributes = LyricsActivityAttributes()
            // Keep staleDate nil so long instrumental intros or pauses don't prematurely mark the card stale.
            let content = ActivityContent(state: initialState, staleDate: nil)

            do {
                let activity = try Activity.request(
                    attributes: attributes,
                    content: content,
                    pushType: nil
                )
                self.currentActivity = activity
                self.lastPushedState = initialState
                self.isActive = true
                self.lastError = nil
                self.observeActivityState(activity)
            } catch {
                self.lastError = "無法啟動即時動態：\(error.localizedDescription)"
                self.isActive = false
            }
        }
    }

    /// Updates the Live Activity only when the visible lyric line, track, or play state changes,
    /// avoiding unnecessary ActivityKit budget usage.
    public func updateIfNeeded(_ state: LyricsActivityAttributes.ContentState) {
        guard let activity = currentActivity, activity.activityState == .active else {
            if isActive { isActive = false }
            return
        }

        if let last = lastPushedState,
           last.trackTitle == state.trackTitle,
           last.artistName == state.artistName,
           last.currentLine == state.currentLine,
           last.nextLine == state.nextLine,
           last.isPlaying == state.isPlaying,
           last.useLargeFont == state.useLargeFont {
            return
        }

        lastPushedState = state
        let content = ActivityContent(state: state, staleDate: nil)
        Task {
            await activity.update(content)
        }
    }

    public func stop() {
        stateObserverTask?.cancel()
        stateObserverTask = nil
        let activities = Activity<LyricsActivityAttributes>.activities
        currentActivity = nil
        lastPushedState = nil
        isActive = false

        Task {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private func observeActivityState(_ activity: Activity<LyricsActivityAttributes>) {
        stateObserverTask?.cancel()
        stateObserverTask = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard let self else { return }
                switch state {
                case .active:
                    self.isActive = true
                case .dismissed, .ended, .stale:
                    if self.currentActivity?.id == activity.id {
                        self.isActive = false
                    }
                @unknown default:
                    break
                }
            }
        }
    }
}
