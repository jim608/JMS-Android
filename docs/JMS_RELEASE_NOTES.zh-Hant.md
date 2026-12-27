# JMS 0.12.1-jms.87

## 繁體中文 / Traditional Chinese

### 新增

- 2026 年度回顧可按日、週或月查看觀看趨勢，並顯示活躍日期、最長連續紀錄和常看的時段。
- 追番週表可按日期範圍開啟選單，選擇單日或整週，再用「可看」和「繼續看」篩選集數。

### 調整

- 減少首頁、搜尋、直播節目表及離線媒體庫的重複讀取。大型清單會按需載入海報與播放項目。
- 管理員變更媒體庫資料夾前可先核對增減清單，套用後逐項確認伺服器結果。

### 修正

- 修正播放清單內有重複歌曲時選錯項目，以及切換帳號後過期回應更新目前畫面的問題。
- 修正手機直向拖曳時章節提示遮住片名或跳過按鈕的問題。環境光在畫面不可見時暫停額外取樣。

### 更新注意事項

- Jellyfin 觀看時數按最後播放日期、片長和續播進度估算。每項只計一次，重看可能改變歸屬年份。
- Android ARM64 預發行版的版本碼為 2098，可從 .86 直接更新。

## English

### Added

- Explore daily, weekly and monthly trends in your 2026 recap, including active dates, longest streak and favourite viewing times.
- Select a day or the full week from the date range menu in Following. Filter episodes by availability or resume progress.

### Changed

- Reduced repeated reads on the home screen, in search, in the live TV guide and in offline libraries. Large lists load posters and queue entries on demand.
- Administrators can review folder additions and removals before applying them. JMS checks each change against the server.

### Fixed

- Fixed incorrect selection of repeated songs in playlists and stopped stale responses from updating the screen after account changes.
- Kept chapter previews clear of the title and skip buttons while seeking in portrait mode. Ambient light pauses extra sampling when the picture is hidden.

### Update notes

- Jellyfin viewing hours are estimates based on the last play date, runtime and resume position. Each item counts once. Replays can move an item to another year.
- The Android ARM64 prerelease uses version code 2098 and updates .86 in place.
