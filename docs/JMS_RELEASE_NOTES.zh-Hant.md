# JMS 0.12.1-jms.83

## 繁體中文 / Traditional Chinese

### 新增

- 測試版的播放器能辨識「片頭」、OP、Opening、Intro 和日文片頭章節。影片沒有伺服器片頭標記時，只要能確認下一章的起點，就會顯示「跳過片頭」和「繼續觀看」。
- 在「設定 → 播放器 → 片頭」選擇「只顯示提示」。播放控制列收起後，片頭提示仍可操作。選「繼續觀看」會收起這次提示，讓影片接著播放。

### 調整

- 開啟環境光後，光暈會自動跟著影片畫面變化。移除更新秒數和同步開關，保留強度、擴散範圍與上下光暈設定。
- 減少 Android 在穩定播放時更新媒體通知的次數，暫停、跳轉、切換影片和停止時仍即時更新。暫停或播放結束後，螢幕可依系統設定休眠。
- 收起章節選單時減少重畫，沒有可見光暈時減少環境光取樣。啟動時移除固定的等待時間。
- 減少重複的連線檢查。音樂佇列按需建立項目，追番清單與最近加入的影片可分批載入。

### 修正

- 修正在片庫已經載入後，因伺服器狀態查詢逾時而持續顯示離線的情況。
- 修正窄螢幕上的片頭提示遮住控制項，以及部分瀏覽器播放時可能沒有聲音的問題。
- 橫向播放時，若控制列下方有足夠空間，背景遮罩會在按鈕下方淡出，讓影片底部的字幕更清楚。

### 更新注意事項

- 伺服器提供的片頭標記優先。只有章節時需要手動確認，即使選了「自動跳過」也一樣。章節含糊或沒有下一章時，仍可使用一般章節選單。
- 此 Android ARM64 測試版使用版本碼 2094，會更新原本的 JMS。正式版和測試版共用資料，早期測試版另行安裝。切換更新頻道不會自動降版。

## English

### Added

- The beta player recognizes opening chapters named OP, Opening, Intro, and common Chinese and Japanese equivalents. When the server provides no intro marker and the next chapter has a clear start time, the player offers Skip Intro and Keep watching.
- Choose Prompt only under Settings → Player → Intro. The prompt remains available when the controls hide. Choose Keep watching to dismiss it and continue playing the opening.

### Changed

- Ambient light now follows the video automatically when enabled. The interval and sync controls are gone. You can still adjust intensity, spread, and the glow above and below the video.
- Android sends fewer media notification updates during steady playback. Pausing, seeking, changing videos and stopping still update the controls immediately. The display can follow the system sleep timer after playback pauses or ends.
- The player redraws the chapter menu less often while hidden and reduces ambient light sampling when no glow is visible. Startup no longer includes a fixed delay.
- JMS combines duplicate connection checks, builds music queue rows on demand and loads followed shows and recent videos in smaller batches.

### Fixed

- A slow server status check could leave the app showing an offline message after the library had loaded.
- The intro prompt could cover controls on narrow screens. Playback could also start without sound in some browsers.
- In landscape, the shading behind the controls now fades below the toolbar when there is room, keeping captions near the bottom of the video legible.

### Update notes

- Server markers take priority. Chapter-only skips require confirmation even when automatic skipping is enabled. When chapters conflict or the opening has no following chapter, use the regular chapter menu.
- This Android ARM64 beta uses version code 2094 and updates the existing JMS installation. Stable and beta share app data. Early access installs separately. Switching channels does not automatically install an older version.
