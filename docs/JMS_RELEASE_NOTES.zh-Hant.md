# JMS 0.12.1-jms.84

## 繁體中文 / Traditional Chinese

### 調整

- 從 .82 更新後，開啟環境光就會自動跟隨影片。保留強度、範圍和上下光暈設定，移除秒數選項與同步開關。
- 播放器能從有明確結束時間的片頭章節提示「跳過片頭」或「繼續觀看」。收起控制列後仍能操作提示。減少啟動等待和播放時不必要的重畫。

### 修正

- 減少 Android 環境光忽明忽暗。單次取到空白畫面會保留光暈，持續黑場仍會逐漸變暗。取樣失敗時不再重播上一段顏色變化。
- 從 .82 更新也包含片庫載入後仍顯示離線、窄螢幕片頭提示遮住控制項，以及部分瀏覽器播放沒有聲音的修正。

### 更新注意事項

- Android ARM64 測試版的版本碼為 2095，可直接更新 .82 或 .83，保留原有設定。早期測試版仍獨立安裝。

## English

### Changed

- When upgrading from .82, turn on ambient light to follow playback automatically. Intensity, spread and the top and bottom glow controls remain available. The interval and sync switches are gone.
- The player offers Skip Intro and Keep watching when an opening chapter has a clear end. The prompt stays available when the controls hide. Startup waits and unnecessary redraws during playback have been reduced.

### Fixed

- Reduced Android ambient light flicker. A single blank sample holds the glow steady, while sustained black fades out. A failed capture no longer replays the last color transition.
- Updates from .82 also include fixes for an incorrect offline status after the library loads, overlapping intro controls on narrow screens and silent playback in some browsers.

### Update notes

- The Android ARM64 beta uses version code 2095 and updates .82 or .83 in place with existing settings. Early access remains a separate installation.
