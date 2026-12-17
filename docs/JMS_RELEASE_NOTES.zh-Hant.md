# JMS 0.12.1-jms.79

## 繁體中文 / Traditional Chinese

### 新增

- 在「設定 → 關於」開啟自動檢查後，可選擇「自動下載更新」。Android、Windows、支援內建更新的 Arch 套件及 Steam Deck TEST 會在前景閒置且使用 Wi-Fi 或有線網路時預先下載。開始播放或加入「一起看」會中斷自動下載，安裝仍需確認。
- Steam Deck TEST 可從設定更新、保留設定並回到上一版。新版啟動失敗時，啟動器會嘗試復原原本的版本和資料。

### 修正

- 修正 Linux 部分寬銀幕影片畫面尺寸計算及軟體繪圖問題，改善影片縮放與關閉時的穩定性。

### 更新注意事項

- 自動下載預設關閉。Android 另要求非計量網路。Flatpak 由主機管理，可選用預先下載計時器，原有頻道維持不變。
- Steam Deck TEST 舊版需先手動安裝這一版，之後請透過隨附的啟動器開啟。更新需 Python 3.10 以上，播放仍需要相容的系統函式庫。掌機預設採用相容模式，實機閃爍問題仍在確認中。

## English

### Added

- Enable automatic checks in Settings → About to opt in to automatic downloads. Android, Windows, supported Arch packages and Steam Deck TEST can download updates while JMS is idle in the foreground on Wi-Fi or Ethernet. Playback or joining SyncPlay interrupts automatic downloads. Installation still requires confirmation.
- Steam Deck TEST can update from Settings, keep your preferences and return to the previous version. If a new build fails to start, the launcher tries to restore the previous version and data.

### Fixed

- Corrected video sizing for some widescreen titles and software rendering on Linux. Improved stability when resizing or closing a video.

### Update notes

- Automatic downloads default to off. Android also requires an unmetered connection. Flatpak users can opt in to a host timer for their existing branch.
- Older Steam Deck TEST builds require a one-time manual upgrade. Start JMS with the included launcher. Updates require Python 3.10 or later and playback still requires compatible system libraries. Compatibility mode is on by default on Deck. Screen flicker on physical devices remains under investigation.
