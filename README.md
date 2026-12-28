# CarPlayLyrics — Apple Music 即時同步歌詞 (iOS + CarPlay)

這是一個用 SwiftUI + MediaPlayer + ActivityKit + CarPlay 打造的 iOS App，能自動偵測目前 **Apple Music** 正在播放的歌曲與進度，抓取時間軸同步歌詞（LRC），並顯示在 **Apple CarPlay**、iPhone 鎖定畫面與動態島上。

---

## 重要技術說明（Apple 平台限制與解法）

1. **為什麼不直接從 Apple Music 讀取歌詞？**
   Apple 官方的 `MusicKit` 與 `MediaPlayer` **不提供** 第三方 App 讀取 Apple Music 內建歌詞的 API。
   因此本專案採用業界標準做法：
   - 透過 `MPMusicPlayerController.systemMusicPlayer` 讀取目前播放的 **歌名、歌手、專輯、總長度、即時播放秒數**。
   - 透過免費開源且免 API Key 的 **[LRCLIB](https://lrclib.net/)** 抓取時間軸同步 LRC 歌詞（先精準比對 `/api/get`，找不到自動 fallback 到 `/api/search`）。

2. **兩種 CarPlay 顯示方式（本專案同時內建）**：
   - **方式一：iOS 26+ CarPlay 即時動態（Live Activities）— 最推薦、免申請 Apple 特殊權限**
     - 使用 `ActivityKit` + `.supplementalActivityFamilies([.small, .medium])`，為 CarPlay 儀表板提供專屬高對比大字體版面（`.small`）。
     - **不需要** 向 Apple 申請 CarPlay Entitlement，用個人免費 Apple ID 就能直接安裝到實機上車使用！
   - **方式二：完整 CarPlay App 介面（`CarPlaySceneDelegate` + `CPListTemplate`）**
     - 可直接在 Xcode 的 **CarPlay 模擬器**（`I/O → External Displays → CarPlay`）預覽。
     - 若要安裝到實車作為獨立 CarPlay App 開啟，需先向 Apple Developer 申請 `com.apple.developer.carplay-audio` 權限，並在 Signing & Capabilities 加入該 Entitlement。

3. **鎖定畫面時持續更新**
   - iOS 預設會在 App 進入背景約 30 秒後暫停計時器。本 App 內建可選的「**背景持續同步**」開關（使用 `.playback` + `.mixWithOthers` 靜音混音），不會中斷 Apple Music，讓你在鎖屏連 CarPlay 時歌詞仍持續逐句跳動（適合個人自用 / 側載；若要上架 App Store，請改以伺服器推播更新 Live Activity）。

---

## 專案結構

```text
CarPlayLyrics/
├── project.yml                                 # XcodeGen 專案設定檔
├── Shared/                                     # App 與 Widget 共用程式碼
│   ├── LyricLine.swift                         # LRC 時間軸歌詞模型與解析器
│   └── LyricsActivityAttributes.swift          # ActivityKit 即時動態資料結構
├── CarPlayLyrics/                              # 主 iOS App
│   ├── CarPlayLyricsApp.swift                  # App 進入點與 CarPlay Scene 路由
│   ├── Info.plist                              # 權限與 Scene 設定
│   ├── Services/
│   │   ├── AppleMusicMonitor.swift             # 監聽 Apple Music 播放資訊與秒數
│   │   ├── LRCLibService.swift                 # LRCLIB 同步歌詞抓取與快取
│   │   ├── LiveActivityManager.swift           # ActivityKit 生命週期與節流更新
│   │   └── BackgroundKeepAlive.swift           # 可選的背景靜音混音保活
│   ├── ViewModels/
│   │   └── LyricsViewModel.swift               # 核心狀態協調器（含測試模式）
│   ├── Views/
│   │   └── ContentView.swift                   # 主畫面 UI 與 CarPlay 設定教學
│   └── CarPlay/
│       └── CarPlaySceneDelegate.swift          # 獨立 CarPlay App 列表畫面
└── CarPlayLyricsWidget/                        # Widget Extension（即時動態）
    ├── CarPlayLyricsWidgetBundle.swift
    ├── LyricsLiveActivity.swift                # CarPlay (.small)、鎖屏 (.medium)、動態島 UI
    └── Info.plist
```

---

## 在 Mac / Xcode 建置與執行步驟

### 1. 產生 Xcode 專案（使用 XcodeGen）
```bash
brew install xcodegen
cd CarPlayLyrics
xcodegen generate
open CarPlayLyrics.xcodeproj
```
> 若不想裝 XcodeGen，也可在 Xcode 新建 iOS App + Widget Extension，直接把 `Shared/`、`CarPlayLyrics/`、`CarPlayLyricsWidget/` 對應檔案拖進專案即可。

### 2. 設定簽章（Signing）
1. 在 Xcode 中分別選取 `CarPlayLyrics` 與 `CarPlayLyricsWidget` 兩個 Target。
2. 到 **Signing & Capabilities**，選擇你的 **Team**（個人 Apple ID 即可），並將 Bundle Identifier 改成你自己的前綴（例如 `com.yourname.CarPlayLyrics` 與 `com.yourname.CarPlayLyrics.Widget`）。

### 3. 測試與上車設定
- **在模擬器測試**：
  1. 執行 App 後，點擊左上角「**測試模式**」即可在沒有 Apple Music 的模擬器中模擬逐句同步歌詞。
  2. 點擊「**啟動**」開啟即時動態；在 Simulator 選單開 `I/O → External Displays → CarPlay` 可同時預覽 CarPlay 介面。
- **在實機 + CarPlay（iOS 26+）使用**：
  1. 安裝到 iPhone 後，到「**設定 → App → CarPlayLyrics**」開啟 **即時動態（Live Activities）**。
  2. 連接車上 CarPlay，確認車機設定中的「**即時動態**」與「**CarPlay 建議**」已開啟（若開啟「開車專注模式」可能會隱藏即時動態，建議關閉或將本 App 加入允許清單）。
  3. 打開本 App 點擊「**啟動**」與「**背景持續同步**」，切回 Apple Music 播歌即可在 CarPlay 儀表板看到即時同步歌詞！
