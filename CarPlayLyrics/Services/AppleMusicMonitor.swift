import Combine
import Foundation
import MediaPlayer

/// Metadata of the track currently playing in Apple Music.
public struct TrackInfo: Equatable, Hashable, Sendable {
    public let title: String
    public let artist: String
    public let album: String
    public let duration: TimeInterval

    /// Stable cache key for looking up lyrics.
    public var cacheKey: String {
        "\(artist.lowercased())|\(title.lowercased())|\(Int(duration.rounded()))"
    }
}

/// Observes `MPMusicPlayerController.systemMusicPlayer` to track the currently playing
/// Apple Music song, playback state, and live playback position.
@MainActor
public final class AppleMusicMonitor: ObservableObject {
    @Published public private(set) var authorizationStatus: MPMediaLibraryAuthorizationStatus
    @Published public private(set) var currentTrack: TrackInfo?
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var currentPlaybackTime: TimeInterval = 0

    private let player = MPMusicPlayerController.systemMusicPlayer
    private var playbackTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    public init() {
        self.authorizationStatus = MPMediaLibrary.authorizationStatus()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        playbackTimer?.invalidate()
    }

    public func requestAuthorizationAndStart() {
        let currentStatus = MPMediaLibrary.authorizationStatus()
        self.authorizationStatus = currentStatus

        if currentStatus == .authorized {
            startMonitoring()
        } else {
            MPMediaLibrary.requestAuthorization { [weak self] newStatus in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.authorizationStatus = newStatus
                    if newStatus == .authorized {
                        self.startMonitoring()
                    }
                }
            }
        }
    }

    public func startMonitoring() {
        stopMonitoring()

        player.beginGeneratingPlaybackNotifications()

        let itemObserver = NotificationCenter.default.addObserver(
            forName: .MPMusicPlayerControllerNowPlayingItemDidChange,
            object: player,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncNowPlayingState()
            }
        }

        let stateObserver = NotificationCenter.default.addObserver(
            forName: .MPMusicPlayerControllerPlaybackStateDidChange,
            object: player,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncNowPlayingState()
            }
        }

        observers = [itemObserver, stateObserver]

        // Poll currentPlaybackTime at 4 Hz so synced lyrics advance smoothly.
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollPlaybackTime()
            }
        }
        if let playbackTimer {
            RunLoop.main.add(playbackTimer, forMode: .common)
        }

        syncNowPlayingState()
    }

    public func stopMonitoring() {
        playbackTimer?.invalidate()
        playbackTimer = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        player.endGeneratingPlaybackNotifications()
    }

    public func togglePlayPause() {
        if player.playbackState == .playing {
            player.pause()
        } else {
            player.play()
        }
        syncNowPlayingState()
    }

    public func skipToNext() {
        player.skipToNextItem()
        syncNowPlayingState()
    }

    public func skipToPrevious() {
        player.skipToPreviousItem()
        syncNowPlayingState()
    }

    private func syncNowPlayingState() {
        let playing = (player.playbackState == .playing)
        if isPlaying != playing {
            isPlaying = playing
        }

        if let item = player.nowPlayingItem,
           let title = item.title, !title.isEmpty {
            let info = TrackInfo(
                title: title,
                artist: item.artist ?? "",
                album: item.albumTitle ?? "",
                duration: item.playbackDuration
            )
            if currentTrack != info {
                currentTrack = info
            }
        } else if currentTrack != nil {
            currentTrack = nil
        }

        pollPlaybackTime()
    }

    private func pollPlaybackTime() {
        let time = player.currentPlaybackTime
        if time.isFinite && time >= 0 {
            currentPlaybackTime = time
        }
    }
}
