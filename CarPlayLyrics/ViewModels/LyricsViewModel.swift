import Combine
import Foundation
import MediaPlayer

public enum LyricsStatus: Equatable {
    case idle
    case loading
    case synced(source: String)
    case plainOnly(source: String)
    case instrumental
    case notFound
    case error(String)
}

/// Central coordinator shared between the iPhone SwiftUI UI, ActivityKit Live Activity,
/// and the optional CarPlay Audio Scene (`CarPlaySceneDelegate`).
@MainActor
public final class LyricsViewModel: ObservableObject {
    public static let shared = LyricsViewModel()

    @Published public private(set) var currentTrack: TrackInfo?
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var currentTime: TimeInterval = 0
    @Published public private(set) var lyrics: [LyricLine] = []
    @Published public private(set) var plainLyrics: String?
    @Published public private(set) var activeLineIndex: Int?
    @Published public private(set) var status: LyricsStatus = .idle
    @Published public private(set) var isDemoMode: Bool = false

    /// Per-song lyrics timing offset in seconds (positive = lyrics appear earlier).
    @Published public private(set) var lyricsOffset: TimeInterval = 0.0

    /// Automatically converts Simplified Chinese lyrics to Traditional Chinese for Taiwan/HK users.
    @Published public var convertToTraditionalChinese: Bool {
        didSet {
            UserDefaults.standard.set(convertToTraditionalChinese, forKey: Self.keyConvertTC)
            reapplyDisplayTransform()
        }
    }

    /// Automatically starts Live Activity & Background Keep-Alive when the app launches.
    @Published public var autoStartOnLaunch: Bool {
        didSet {
            UserDefaults.standard.set(autoStartOnLaunch, forKey: Self.keyAutoStart)
        }
    }

    /// Large single-line driving mode on CarPlay for maximum glanceability.
    @Published public var useLargeCarPlayFont: Bool {
        didSet {
            UserDefaults.standard.set(useLargeCarPlayFont, forKey: Self.keyLargeFont)
            pushLiveActivityUpdate()
        }
    }

    /// Automatically stops Background Keep-Alive and Live Activity after 5 minutes of pause
    /// so leaving the car never drains iPhone battery.
    @Published public var autoSleepOnIdle: Bool {
        didSet {
            UserDefaults.standard.set(autoSleepOnIdle, forKey: Self.keyAutoSleep)
            rescheduleIdleSleepIfNeeded()
        }
    }

    public let musicMonitor = AppleMusicMonitor()
    public let liveActivity = LiveActivityManager()
    public let backgroundKeepAlive = BackgroundKeepAlive()

    private static let keyConvertTC = "carplaylyrics.convertToTC"
    private static let keyAutoStart = "carplaylyrics.autoStartOnLaunch"
    private static let keyLargeFont = "carplaylyrics.useLargeCarPlayFont"
    private static let keyAutoSleep = "carplaylyrics.autoSleepOnIdle"
    private static let keyOffsets = "carplaylyrics.trackOffsets"

    private let idleSleepSeconds: TimeInterval = 300 // 5 minutes
    private var rawSyncedLines: [LyricLine] = []
    private var rawPlainLyrics: String?
    private var hasPerformedAutoStart = false
    private var cancellables = Set<AnyCancellable>()
    private var fetchTask: Task<Void, Never>?
    private var idleSleepTask: Task<Void, Never>?
    private var demoTimer: Timer?

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.keyConvertTC) == nil { defaults.set(true, forKey: Self.keyConvertTC) }
        if defaults.object(forKey: Self.keyAutoStart) == nil { defaults.set(true, forKey: Self.keyAutoStart) }
        if defaults.object(forKey: Self.keyAutoSleep) == nil { defaults.set(true, forKey: Self.keyAutoSleep) }

        self.convertToTraditionalChinese = defaults.bool(forKey: Self.keyConvertTC)
        self.autoStartOnLaunch = defaults.bool(forKey: Self.keyAutoStart)
        self.useLargeCarPlayFont = defaults.bool(forKey: Self.keyLargeFont)
        self.autoSleepOnIdle = defaults.bool(forKey: Self.keyAutoSleep)

        bindMusicMonitor()
    }

    public func start() {
        musicMonitor.requestAuthorizationAndStart()

        if autoStartOnLaunch && !hasPerformedAutoStart {
            hasPerformedAutoStart = true
            startCarPlaySession()
        }
    }

    /// Starts both Live Activity and Background Keep-Alive (called by auto-start or URL scheme).
    public func startCarPlaySession() {
        if !liveActivity.isActive {
            liveActivity.start(initialState: buildContentState())
        }
        if !backgroundKeepAlive.isRunning {
            backgroundKeepAlive.start()
        }
        rescheduleIdleSleepIfNeeded()
    }

    /// Stops both Live Activity and Background Keep-Alive.
    public func stopCarPlaySession() {
        idleSleepTask?.cancel()
        idleSleepTask = nil
        liveActivity.stop()
        backgroundKeepAlive.stop()
    }

    public func toggleLiveActivity() {
        if liveActivity.isActive {
            liveActivity.stop()
        } else {
            liveActivity.start(initialState: buildContentState())
        }
        rescheduleIdleSleepIfNeeded()
    }

    public func toggleBackgroundKeepAlive(_ enabled: Bool) {
        if enabled {
            backgroundKeepAlive.start()
        } else {
            backgroundKeepAlive.stop()
        }
        rescheduleIdleSleepIfNeeded()
    }

    /// Adjusts lyrics timing offset for the current track and persists it.
    public func adjustOffset(by delta: TimeInterval) {
        let next = ((lyricsOffset + delta) * 10).rounded() / 10
        lyricsOffset = min(max(next, -10.0), 10.0)
        saveOffset(lyricsOffset, for: currentTrack)
        updateActiveLine(at: currentTime)
    }

    public func resetOffset() {
        lyricsOffset = 0.0
        saveOffset(0.0, for: currentTrack)
        updateActiveLine(at: currentTime)
    }

    public func retryFetchLyrics(forceRefresh: Bool = true) {
        guard let track = currentTrack, !isDemoMode else { return }
        loadLyrics(for: track, forceRefresh: forceRefresh)
    }

    /// Applies a manually chosen lyric version from the candidate search sheet and caches it.
    public func selectLyricsCandidate(_ candidate: LyricsCandidate) {
        guard let track = currentTrack else { return }
        Task {
            let result = await LRCLibService.shared.saveUserSelection(candidate, for: track)
            if result.isInstrumental {
                self.rawSyncedLines = []
                self.rawPlainLyrics = nil
                self.lyrics = []
                self.plainLyrics = nil
                self.activeLineIndex = nil
                self.status = .instrumental
            } else if !result.syncedLines.isEmpty {
                self.rawSyncedLines = result.syncedLines
                self.rawPlainLyrics = result.plainLyrics
                self.reapplyDisplayTransform()
                self.status = .synced(source: result.source)
                self.updateActiveLine(at: self.currentTime)
            } else if let plain = result.plainLyrics {
                self.rawSyncedLines = []
                self.rawPlainLyrics = plain
                self.reapplyDisplayTransform()
                self.activeLineIndex = nil
                self.status = .plainOnly(source: result.source)
            }
            self.pushLiveActivityUpdate()
        }
    }

    /// Starts a simulated track with synced lyrics for testing in Xcode Simulator
    /// or verifying CarPlay Live Activities without playing Apple Music.
    public func toggleDemoMode() {
        if isDemoMode {
            stopDemoMode()
        } else {
            startDemoMode()
        }
    }

    private func startDemoMode() {
        isDemoMode = true
        idleSleepTask?.cancel()
        fetchTask?.cancel()

        let demoTrack = TrackInfo(
            title: "晴天 (Demo)",
            artist: "CarPlay 歌詞測試",
            album: "Simulator Demo",
            duration: 60
        )
        let sampleLRC = """
        [00:00.00]♪ 歡迎使用 CarPlay 同步歌詞 ♪
        [00:03.00]故事的小黃花 從出生那年就飄著
        [00:08.00]童年的盪鞦韆 隨記憶一直晃到現在
        [00:13.00]Re So So Si Do Si La So La Si Si Si Si La Si La So
        [00:19.00]吹著前奏望著天空 我想起花瓣試著掉落
        [00:24.00]為妳翹課的那一天 花落的那一天
        [00:29.00]教室的那一間 我怎麼看不見
        [00:34.00]消失的下雨天 我好想再淋一遍
        [00:40.00]沒想到失去的勇氣我還留著
        [00:45.00]好想再問一遍 妳會等待還是離開
        [00:51.00]♪ 歌詞將即時同步到 CarPlay 儀表板 ♪
        """

        currentTrack = demoTrack
        lyricsOffset = 0.0
        rawSyncedLines = LRCParser.parse(sampleLRC)
        rawPlainLyrics = nil
        reapplyDisplayTransform()
        status = .synced(source: "Demo")
        isPlaying = true
        currentTime = 0
        updateActiveLine(at: 0)

        demoTimer?.invalidate()
        demoTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isDemoMode else { return }
                let next = self.currentTime + 0.25
                self.currentTime = next >= 58 ? 0 : next
                self.updateActiveLine(at: self.currentTime)
            }
        }
    }

    private func stopDemoMode() {
        isDemoMode = false
        demoTimer?.invalidate()
        demoTimer = nil
        currentTrack = musicMonitor.currentTrack
        isPlaying = musicMonitor.isPlaying
        currentTime = musicMonitor.currentPlaybackTime
        if let track = currentTrack {
            lyricsOffset = loadOffset(for: track)
            loadLyrics(for: track)
        } else {
            rawSyncedLines = []
            rawPlainLyrics = nil
            lyrics = []
            plainLyrics = nil
            activeLineIndex = nil
            lyricsOffset = 0.0
            status = .idle
            pushLiveActivityUpdate()
        }
        rescheduleIdleSleepIfNeeded()
    }

    private func bindMusicMonitor() {
        musicMonitor.$currentTrack
            .removeDuplicates()
            .sink { [weak self] track in
                guard let self, !self.isDemoMode else { return }
                self.currentTrack = track
                if let track {
                    self.lyricsOffset = self.loadOffset(for: track)
                    self.loadLyrics(for: track)
                } else {
                    self.fetchTask?.cancel()
                    self.rawSyncedLines = []
                    self.rawPlainLyrics = nil
                    self.lyrics = []
                    self.plainLyrics = nil
                    self.activeLineIndex = nil
                    self.lyricsOffset = 0.0
                    self.status = .idle
                    self.pushLiveActivityUpdate()
                }
            }
            .store(in: &cancellables)

        musicMonitor.$isPlaying
            .removeDuplicates()
            .sink { [weak self] playing in
                guard let self, !self.isDemoMode else { return }
                self.isPlaying = playing
                self.pushLiveActivityUpdate()
                self.rescheduleIdleSleepIfNeeded()
            }
            .store(in: &cancellables)

        musicMonitor.$currentPlaybackTime
            .sink { [weak self] time in
                guard let self, !self.isDemoMode else { return }
                if let duration = self.currentTrack?.duration, duration > 0, time > duration + 2 {
                    return
                }
                self.currentTime = time
                self.updateActiveLine(at: time)
            }
            .store(in: &cancellables)
    }

    /// Saves battery after exiting the car by stopping background keep-alive & Live Activity
    /// if Apple Music remains paused/stopped for 5 continuous minutes.
    private func rescheduleIdleSleepIfNeeded() {
        idleSleepTask?.cancel()
        idleSleepTask = nil

        guard autoSleepOnIdle, !isPlaying, !isDemoMode else { return }
        guard backgroundKeepAlive.isRunning || liveActivity.isActive else { return }

        let delayNs = UInt64(idleSleepSeconds * 1_000_000_000)
        idleSleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard let self, !Task.isCancelled, !self.isPlaying, !self.isDemoMode else { return }
            self.stopCarPlaySession()
        }
    }

    private func loadLyrics(for track: TrackInfo, forceRefresh: Bool = false) {
        fetchTask?.cancel()
        rawSyncedLines = []
        rawPlainLyrics = nil
        lyrics = []
        plainLyrics = nil
        activeLineIndex = nil
        status = .loading
        pushLiveActivityUpdate()

        fetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await LRCLibService.shared.fetchLyrics(for: track, forceRefresh: forceRefresh)
                guard !Task.isCancelled else { return }

                guard let result else {
                    self.status = .notFound
                    self.pushLiveActivityUpdate()
                    return
                }

                if result.isInstrumental {
                    self.status = .instrumental
                } else if !result.syncedLines.isEmpty {
                    self.rawSyncedLines = result.syncedLines
                    self.rawPlainLyrics = result.plainLyrics
                    self.reapplyDisplayTransform()
                    self.status = .synced(source: result.source)
                    let safeTime = self.musicMonitor.currentPlaybackTime <= track.duration + 1
                        ? self.musicMonitor.currentPlaybackTime
                        : 0
                    self.updateActiveLine(at: safeTime)
                } else if let plain = result.plainLyrics {
                    self.rawPlainLyrics = plain
                    self.reapplyDisplayTransform()
                    self.status = .plainOnly(source: result.source)
                } else {
                    self.status = .notFound
                }
                self.pushLiveActivityUpdate()
            } catch {
                guard !Task.isCancelled else { return }
                self.status = .error(error.localizedDescription)
                self.pushLiveActivityUpdate()
            }
        }
    }

    private func reapplyDisplayTransform() {
        if convertToTraditionalChinese {
            lyrics = rawSyncedLines.map {
                LyricLine(id: $0.id, timestamp: $0.timestamp, text: LRCLibService.toTraditionalChinese($0.text))
            }
            plainLyrics = rawPlainLyrics.map { LRCLibService.toTraditionalChinese($0) }
        } else {
            lyrics = rawSyncedLines
            plainLyrics = rawPlainLyrics
        }
        pushLiveActivityUpdate()
    }

    private func updateActiveLine(at playbackTime: TimeInterval) {
        guard !lyrics.isEmpty else { return }
        let adjustedTime = max(0, playbackTime + lyricsOffset)
        let newIndex = LRCParser.activeLineIndex(in: lyrics, at: adjustedTime)
        if newIndex != activeLineIndex {
            activeLineIndex = newIndex
            pushLiveActivityUpdate()
        }
    }

    public func buildContentState() -> LyricsActivityAttributes.ContentState {
        let title = currentTrack?.title ?? "未播放音樂"
        let artist = currentTrack?.artist ?? "開啟 Apple Music 播放歌曲"

        let duration = currentTrack?.duration ?? 0
        let clampedTime = min(max(currentTime, 0), max(duration, 0))
        let progress = duration > 0 ? clampedTime / duration : 0

        let startDate: Date?
        let endDate: Date?
        if isPlaying && duration > 0 {
            let now = Date()
            startDate = now.addingTimeInterval(-clampedTime)
            endDate = now.addingTimeInterval(max(0, duration - clampedTime))
        } else {
            startDate = nil
            endDate = nil
        }

        let previousLine: String
        let currentLine: String
        let nextLine: String

        if !lyrics.isEmpty {
            if let idx = activeLineIndex {
                previousLine = idx > 0 ? lyrics[idx - 1].text : ""
                let rawCurrent = lyrics[idx].text
                currentLine = (rawCurrent == "♪") ? "♪ 間奏中 ♪" : rawCurrent
                nextLine = (idx + 1 < lyrics.count) ? lyrics[idx + 1].text : ""
            } else {
                previousLine = ""
                currentLine = "♪ 前奏中 ♪"
                nextLine = lyrics.first?.text ?? ""
            }
        } else {
            previousLine = ""
            nextLine = ""
            switch status {
            case .loading:
                currentLine = "正在尋找同步歌詞…"
            case .instrumental:
                currentLine = "♪ 純音樂 ♪"
            case .plainOnly:
                currentLine = "此歌曲僅提供純文字歌詞"
            case .notFound:
                currentLine = "找不到此歌曲的同步歌詞"
            case .error:
                currentLine = "網路異常，稍後可重試"
            case .idle, .synced:
                currentLine = "等待播放中…"
            }
        }

        return LyricsActivityAttributes.ContentState(
            trackTitle: title,
            artistName: artist,
            previousLine: previousLine,
            currentLine: currentLine,
            nextLine: nextLine,
            isPlaying: isPlaying,
            progress: progress,
            trackStartDate: startDate,
            trackEndDate: endDate,
            useLargeFont: useLargeCarPlayFont
        )
    }

    private func pushLiveActivityUpdate() {
        guard liveActivity.isActive else { return }
        liveActivity.updateIfNeeded(buildContentState())
    }

    // MARK: - Per-track Offset Persistence

    private func loadOffset(for track: TrackInfo) -> TimeInterval {
        let dict = UserDefaults.standard.dictionary(forKey: Self.keyOffsets) as? [String: Double] ?? [:]
        return dict[track.cacheKey] ?? 0.0
    }

    private func saveOffset(_ offset: TimeInterval, for track: TrackInfo?) {
        guard let track else { return }
        var dict = UserDefaults.standard.dictionary(forKey: Self.keyOffsets) as? [String: Double] ?? [:]
        if abs(offset) < 0.01 {
            dict.removeValue(forKey: track.cacheKey)
        } else {
            dict[track.cacheKey] = offset
        }
        UserDefaults.standard.set(dict, forKey: Self.keyOffsets)
    }
}
