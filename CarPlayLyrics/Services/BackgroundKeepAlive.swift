import AVFoundation
import Foundation

/// Optional background keep-alive helper for personal / sideloaded builds.
///
/// iOS normally suspends background apps ~30 seconds after the screen locks, which pauses
/// local `MPMusicPlayerController` polling and Live Activity updates. Running a silent
/// `AVAudioEngine` with `.mixWithOthers` lets the app stay alive in the background without
/// interrupting Apple Music playback.
///
/// Automatically recovers after phone calls, Siri, navigation voice prompts, or CarPlay
/// audio route changes.
@MainActor
public final class BackgroundKeepAlive: ObservableObject {
    @Published public private(set) var isRunning: Bool = false

    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var shouldBeRunning: Bool = false
    private var observers: [NSObjectProtocol] = []

    public init() {
        registerNotifications()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    public func start() {
        shouldBeRunning = true
        startEngineIfNeeded()
    }

    public func stop() {
        shouldBeRunning = false
        teardownEngine()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startEngineIfNeeded() {
        guard shouldBeRunning else { return }
        if let engine, engine.isRunning {
            isRunning = true
            return
        }

        teardownEngine()

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            let engine = AVAudioEngine()
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            let silentNode = AVAudioSourceNode(format: format) { _, _, _, audioBufferList -> OSStatus in
                let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
                for buffer in abl {
                    memset(buffer.mData, 0, Int(buffer.mDataByteSize))
                }
                return noErr
            }

            engine.attach(silentNode)
            engine.connect(silentNode, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0.0
            try engine.start()

            self.engine = engine
            self.sourceNode = silentNode
            self.isRunning = true
        } catch {
            self.isRunning = false
        }
    }

    private func teardownEngine() {
        engine?.stop()
        engine = nil
        sourceNode = nil
        isRunning = false
    }

    private func registerNotifications() {
        let interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let userInfo = notification.userInfo,
                  let typeRaw = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw)
            else { return }

            Task { @MainActor [weak self] in
                guard let self, self.shouldBeRunning else { return }
                switch type {
                case .began:
                    // Phone call, Siri, or alarm began — engine is paused by iOS
                    self.isRunning = false
                case .ended:
                    // Interruption ended — delay slightly then resume silent keep-alive
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    self.startEngineIfNeeded()
                @unknown default:
                    break
                }
            }
        }

        let routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.shouldBeRunning else { return }
                // CarPlay USB/Bluetooth connected or switched — ensure engine stays running
                try? await Task.sleep(nanoseconds: 300_000_000)
                self.startEngineIfNeeded()
            }
        }

        let resetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.shouldBeRunning else { return }
                self.teardownEngine()
                self.startEngineIfNeeded()
            }
        }

        observers = [interruptionObserver, routeObserver, resetObserver]
    }
}
