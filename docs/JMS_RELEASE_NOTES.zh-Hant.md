# JMS 0.12.1-jms.86

## 繁體中文 / Traditional Chinese

### 新增

- 觀看統計可從 Jellyfin 讀取目前帳號的已看與續播紀錄。2026 年度回顧顯示每月時數、活躍天數、熱門作品與類型，並可儲存不含片名與帳號的回顧卡。
- 追番中心改用週表，可切換日期、查看海報、播出時間、上架狀態和觀看進度。排程依伺服器提供的資料顯示。

### 調整

- 減少媒體庫批次操作、播放佇列與離線查詢的等待，以及首頁收到無關更新時的重繪。

### 修正

- 減輕橫向播放時的底部遮罩，修正章節清單捲動超出範圍，以及子母畫面在片尾或切換下一集時縮小的問題。

### 更新注意事項

- 觀看時間按最後播放日期、已看片長與續播進度估算。每項只計一次，重看可能改變歸屬年份。本機實測時間另列。
- Android ARM64 預發行版的版本碼為 2097，可從 .85 或 .84 直接更新。

## English

### Added

- Viewing stats now read watched and in-progress items from your Jellyfin account. Your 2026 year in review includes monthly hours, active days, top titles and genres. Save a recap card without titles or account details.
- Following now shows a weekly schedule with posters, air times, availability and progress when the server supplies them.

### Changed

- Improved batch library actions, playback queue handling and offline queries. Unrelated updates trigger fewer home screen redraws.

### Fixed

- Softened the lower overlay during landscape playback, kept chapter scrolling inside its panel and fixed shrinking picture-in-picture video near the credits and during automatic episode changes.

### Update notes

- Viewing time is estimated from the last play date, runtime and resume position. Each item counts once. Replays can move an item to another year. Device time is listed separately.
- The Android ARM64 prerelease uses version code 2097 and updates .85 or .84 in place.
