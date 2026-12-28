import CarPlay
import Combine
import Foundation

/// Optional CarPlay Audio App scene (`CPTemplateApplicationSceneDelegate`).
///
/// - Works immediately in Xcode's **CarPlay Simulator** (`I/O → External Displays → CarPlay`).
/// - On a physical car head unit, full CarPlay Apps require Apple's `com.apple.developer.carplay-audio`
///   entitlement. If you do not have that entitlement, you can still display live synced lyrics on
///   CarPlay Dashboard via **iOS 26+ Live Activities** (`LyricsLiveActivity`) with zero extra entitlements!
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var lyricsTemplate: CPListTemplate?
    private var cancellables = Set<AnyCancellable>()

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController

        let listTemplate = CPListTemplate(title: "同步歌詞", sections: [])
        listTemplate.emptyViewTitleVariants = ["未播放音樂"]
        listTemplate.emptyViewSubtitleVariants = ["請在 Apple Music 播放歌曲"]
        self.lyricsTemplate = listTemplate

        interfaceController.setRootTemplate(listTemplate, animated: false, completion: nil)

        LyricsViewModel.shared.start()
        observeLyrics()
        refreshCarPlayList()
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        cancellables.removeAll()
        self.interfaceController = nil
        self.lyricsTemplate = nil
    }

    private func observeLyrics() {
        let vm = LyricsViewModel.shared

        Publishers.CombineLatest4(
            vm.$currentTrack,
            vm.$activeLineIndex,
            vm.$status,
            vm.$isPlaying
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            self?.refreshCarPlayList()
        }
        .store(in: &cancellables)
    }

    private func refreshCarPlayList() {
        guard let template = lyricsTemplate else { return }
        let vm = LyricsViewModel.shared
        let state = vm.buildContentState()

        var items: [CPListItem] = []

        // 1. Current active lyric line (highlighted with playing indicator)
        let currentItem = CPListItem(
            text: state.currentLine,
            detailText: "\(state.trackTitle) — \(state.artistName)"
        )
        currentItem.isPlaying = state.isPlaying
        currentItem.handler = { _, completion in
            vm.musicMonitor.togglePlayPause()
            completion()
        }
        items.append(currentItem)

        // 2. Upcoming lyric lines (keep concise for driving safety & CarPlay item limits)
        if !vm.lyrics.isEmpty {
            let startIndex = (vm.activeLineIndex ?? -1) + 1
            let endIndex = min(startIndex + 4, vm.lyrics.count)
            if startIndex < endIndex {
                for idx in startIndex..<endIndex {
                    let line = vm.lyrics[idx]
                    let item = CPListItem(text: line.text, detailText: nil)
                    item.handler = { _, completion in completion() }
                    items.append(item)
                }
            }
        }

        let section = CPListSection(
            items: items,
            header: state.isPlaying ? "正在播放" : "已暫停",
            sectionIndexTitle: nil
        )
        template.updateSections([section])
    }
}
