import MediaPlayer
import SwiftUI

struct ContentView: View {
    @StateObject private var vm = LyricsViewModel.shared
    @StateObject private var liveActivity = LyricsViewModel.shared.liveActivity
    @StateObject private var keepAlive = LyricsViewModel.shared.backgroundKeepAlive
    @StateObject private var monitor = LyricsViewModel.shared.musicMonitor

    @State private var showSettingsSheet = false
    @State private var showVersionPicker = false

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.09, blue: 0.14), Color(red: 0.03, green: 0.03, blue: 0.05)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                VStack(spacing: 14) {
                    nowPlayingHeader
                    carPlayControlsCard
                    lyricsContentArea
                    if !vm.lyrics.isEmpty {
                        timingOffsetBar
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)
            }
            .navigationTitle("CarPlay 歌詞")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        vm.toggleDemoMode()
                    } label: {
                        Label(vm.isDemoMode ? "停止示範" : "測試模式", systemImage: vm.isDemoMode ? "stop.circle.fill" : "play.circle")
                            .font(.subheadline.weight(.medium))
                    }
                    .tint(vm.isDemoMode ? .orange : .pink)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    .tint(.white)
                }
            }
            .sheet(isPresented: $showSettingsSheet) {
                CarPlaySettingsSheetView(vm: vm)
            }
            .sheet(isPresented: $showVersionPicker) {
                LyricsVersionPickerSheet(vm: vm)
            }
            .onAppear {
                vm.start()
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Now Playing Header

    private var nowPlayingHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 50, height: 50)
                    Image(systemName: vm.isPlaying ? "waveform" : "music.note")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: vm.isPlaying)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(vm.currentTrack?.title ?? "尚未偵測到 Apple Music 播放")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(vm.currentTrack?.artist ?? "請先開啟 Apple Music 播放歌曲")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)

                        if let badge = sourceBadgeText {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.pink.opacity(0.25), in: Capsule())
                                .foregroundStyle(.pink)
                        }
                    }
                }

                Spacer()
            }

            if let track = vm.currentTrack {
                HStack(spacing: 12) {
                    Text("\(formatTime(vm.currentTime)) / \(formatTime(track.duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6))

                    Spacer()

                    if !vm.isDemoMode {
                        Button {
                            showVersionPicker = true
                        } label: {
                            Label("換版本", systemImage: "text.magnifyingglass")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(.white.opacity(0.12), in: Capsule())
                        }
                        .foregroundStyle(.white)

                        HStack(spacing: 14) {
                            Button { monitor.skipToPrevious() } label: {
                                Image(systemName: "backward.fill")
                            }
                            Button { monitor.togglePlayPause() } label: {
                                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                            }
                            Button { monitor.skipToNext() } label: {
                                Image(systemName: "forward.fill")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.white)
                    }
                }
            }

            if !vm.isDemoMode && monitor.authorizationStatus != .authorized {
                Button {
                    vm.start()
                } label: {
                    Label("授權讀取 Apple Music 播放資訊", systemImage: "lock.open.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - CarPlay Live Activity & Keep-Alive Controls

    private var carPlayControlsCard: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("CarPlay 即時動態歌詞", systemImage: "car.rear.waves.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(liveActivity.isActive ? "已啟動 — 連接 CarPlay (iOS 26+) 即自動顯示" : "啟動後可同步顯示於 CarPlay 儀表板與鎖定畫面")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                }

                Spacer()

                Button {
                    vm.toggleLiveActivity()
                } label: {
                    Text(liveActivity.isActive ? "關閉" : "啟動")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .tint(liveActivity.isActive ? .gray : .pink)
            }

            Divider().overlay(.white.opacity(0.15))

            Toggle(isOn: Binding(
                get: { keepAlive.isRunning },
                set: { vm.toggleBackgroundKeepAlive($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("背景持續同步（鎖屏保持更新）")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                    Text("來電/導航結束自動恢復；暫停 5 分鐘自動省電休眠")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .tint(.pink)

            if let error = liveActivity.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Synced Lyrics Scroll View

    private var lyricsContentArea: some View {
        Group {
            if !vm.lyrics.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(vm.lyrics.enumerated()), id: \.element.id) { index, line in
                                let isActive = (index == vm.activeLineIndex)
                                Text(line.text)
                                    .font(isActive ? .title2.weight(.bold) : .title3.weight(.medium))
                                    .foregroundStyle(isActive ? .white : .white.opacity(0.35))
                                    .scaleEffect(isActive ? 1.02 : 1.0, anchor: .leading)
                                    .animation(.easeOut(duration: 0.2), value: isActive)
                                    .id(line.id)
                            }
                        }
                        .padding(.vertical, 20)
                        .padding(.horizontal, 6)
                    }
                    .onChange(of: vm.activeLineIndex) { _, newIndex in
                        guard let idx = newIndex, idx < vm.lyrics.count else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(vm.lyrics[idx].id, anchor: .center)
                        }
                    }
                }
            } else if let plain = vm.plainLyrics {
                ScrollView {
                    Text(plain)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            } else {
                Spacer()
                VStack(spacing: 12) {
                    statusIcon
                    Text(statusMessage)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)

                    if vm.currentTrack != nil && !vm.isDemoMode {
                        HStack(spacing: 10) {
                            Button("手動搜尋歌詞") {
                                showVersionPicker = true
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.pink)

                            Button("重試") {
                                vm.retryFetchLyrics(forceRefresh: true)
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)
                        }
                    }
                }
                .padding()
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Per-Track Timing Offset Bar

    private var timingOffsetBar: some View {
        HStack(spacing: 10) {
            Text("時間微調")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))

            Button {
                vm.adjustOffset(by: -0.5)
            } label: {
                Text("-0.5s")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.12), in: Capsule())
            }

            Text(String(format: "%+.1fs", vm.lyricsOffset))
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(abs(vm.lyricsOffset) < 0.01 ? .white.opacity(0.7) : .pink)
                .frame(minWidth: 46)
                .onTapGesture { vm.resetOffset() }

            Button {
                vm.adjustOffset(by: 0.5)
            } label: {
                Text("+0.5s")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.12), in: Capsule())
            }

            Spacer()

            if abs(vm.lyricsOffset) >= 0.01 {
                Button("重設") {
                    vm.resetOffset()
                }
                .font(.caption)
                .foregroundStyle(.pink)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var sourceBadgeText: String? {
        switch vm.status {
        case .synced(let source): return source
        case .plainOnly: return "純文字"
        case .instrumental: return "純音樂"
        default: return nil
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch vm.status {
        case .loading:
            ProgressView()
                .tint(.pink)
                .scaleEffect(1.2)
        case .instrumental:
            Image(systemName: "pianokeys")
                .font(.largeTitle)
                .foregroundStyle(.pink)
        case .notFound, .error:
            Image(systemName: "text.badge.xmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
        default:
            Image(systemName: "music.quarternote.3")
                .font(.largeTitle)
                .foregroundStyle(.white.opacity(0.4))
        }
    }

    private var statusMessage: String {
        switch vm.status {
        case .idle:
            return "播放 Apple Music 歌曲後，這裡會自動抓取並顯示即時同步歌詞。"
        case .loading:
            return "正在從 LRCLIB 搜尋同步歌詞…"
        case .instrumental:
            return "這是一首純音樂曲目。"
        case .notFound:
            return "找不到這首歌的自動匹配歌詞，可點下方手動搜尋其他版本。"
        case .error(let msg):
            return "載入歌詞失敗：\(msg)"
        case .synced, .plainOnly:
            return ""
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Manual Lyric Version Picker Sheet

private struct LyricsVersionPickerSheet: View {
    @ObservedObject var vm: LyricsViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var query: String = ""
    @State private var candidates: [LyricsCandidate] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    HStack {
                        Spacer()
                        ProgressView("搜尋歌詞版本中…")
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                } else if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.orange)
                        .font(.footnote)
                } else if candidates.isEmpty {
                    Text("找不到符合的結果，試著縮短歌名或只搜尋歌手名。")
                        .foregroundStyle(.secondary)
                        .font(.footnote)
                } else {
                    ForEach(candidates) { item in
                        Button {
                            vm.selectLyricsCandidate(item)
                            dismiss()
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.trackName)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text("\(item.artistName)\(item.albumName.isEmpty ? "" : " • \(item.albumName)")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text(item.hasSyncedLyrics ? "時間軸同步" : (item.isInstrumental ? "純音樂" : "純文字"))
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(
                                            item.hasSyncedLyrics ? Color.green.opacity(0.2) : Color.gray.opacity(0.2),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(item.hasSyncedLyrics ? .green : .secondary)

                                    if item.duration > 0 {
                                        Text(String(format: "%d:%02d", Int(item.duration) / 60, Int(item.duration) % 60))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("切換歌詞版本")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "輸入歌名或歌手搜尋")
            .onSubmit(of: .search) {
                runSearch()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                if query.isEmpty, let track = vm.currentTrack {
                    query = "\(track.title) \(track.artist)".trimmingCharacters(in: .whitespaces)
                    runSearch()
                }
            }
        }
    }

    private func runSearch() {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                candidates = try await LRCLibService.shared.searchCandidates(query: query)
            } catch {
                errorMessage = "搜尋失敗：\(error.localizedDescription)"
            }
            isLoading = false
        }
    }
}

// MARK: - Settings & CarPlay Automation Guide Sheet

private struct CarPlaySettingsSheetView: View {
    @ObservedObject var vm: LyricsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var cacheCleared = false

    var body: some View {
        NavigationStack {
            List {
                Section("CarPlay 顯示與個人化") {
                    Toggle("駕駛大字模式（CarPlay 只顯示超大單句）", isOn: $vm.useLargeCarPlayFont)
                        .tint(.pink)

                    Toggle("自動簡轉繁（台灣繁體顯示）", isOn: $vm.convertToTraditionalChinese)
                        .tint(.pink)

                    Toggle("開啟 App 時自動啟動 CarPlay 歌詞", isOn: $vm.autoStartOnLaunch)
                        .tint(.pink)

                    Toggle("暫停 5 分鐘自動省電休眠", isOn: $vm.autoSleepOnIdle)
                        .tint(.pink)

                    Button(role: .destructive) {
                        Task {
                            await LRCLibService.shared.clearCache()
                            cacheCleared = true
                        }
                    } label: {
                        Text(cacheCleared ? "已清除離線歌詞快取" : "清除離線歌詞快取")
                    }
                }

                Section("上車自動開 / 下車自動關（iOS 捷徑自動化）") {
                    Label("上車自動化：捷徑 → 自動化 →「CarPlay 連接時」→ 立即執行 →「打開 App：CarPlayLyrics」。", systemImage: "play.circle.fill")
                    Label("下車自動化：捷徑 → 自動化 →「CarPlay 中斷連接時」→ 立即執行 →「打開 URL：carplaylyrics://stop」。", systemImage: "stop.circle.fill")
                    Text("設定完成後，上車連 CarPlay 自動跳出歌詞、下車熄火立刻停止背景同步省電！")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("iOS 26 CarPlay 即時動態設定") {
                    Label("iPhone「設定 → App → CarPlayLyrics」開啟「即時動態」。", systemImage: "checkmark.circle")
                    Label("CarPlay 車機設定中開啟「即時動態」與「CarPlay 建議」。", systemImage: "checkmark.circle")
                    Label("若開啟「開車專注模式」，請將 CarPlayLyrics 加入允許清單。", systemImage: "exclamationmark.triangle")
                }
            }
            .navigationTitle("設定與 CarPlay 教學")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
