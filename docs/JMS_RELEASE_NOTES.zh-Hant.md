# JMS 0.12.1-jms.82

## 繁體中文 / Traditional Chinese

### 新增

- 在環境光設定中可單獨關閉上下光暈並保留左右光暈。偏好僅儲存在這台裝置。
- 支援的播放器可比較同一片段在不同環境光或字幕設定下的播放表現，並支援 ASS 和 SSA 台詞校時、兩點校正與本機場景書籤。
- 在電影或單集詳情查看播放方式預估。續播時可選擇在相隔六小時後回放數秒。
- 可透過 Jellyfin 在各台已啟用的裝置同步追番、重看進度與已啟用的影集音軌及字幕偏好。
- 一起看可自願分享本片的來回延遲、時間差和緩衝狀態。換片時停止分享。
- 首頁可調整區段及置頂影集。追番中心新增倒數、通知選項與缺集回報確認。在支援下載的裝置上可預載一至三集並設定容量上限。

### 調整

- 限制首頁圖片預取負載，改善環境光取樣和遙控接力確認。切換播放工作階段時會重新核對目標。

### 更新注意事項

- 跨裝置同步預設關閉。場景書籤與裝置效能設定保留在本機。實際播放方式取決於檔案、裝置、伺服器和網路。
- 追番通知在首頁檢查。播放比較和字幕校正依播放器、字幕來源及影片類型提供。

## English

### Added

- Turn off the top and bottom ambient glow while keeping the side lights. This preference stays on the device.
- Compatible players can compare the same segment with different lighting or subtitle settings, align ASS and SSA dialogue, adjust drift with two points and save local scene bookmarks.
- Preview the likely playback method from a movie or episode. Optionally rewind a few seconds when resuming after at least six hours.
- Sync follows, rewatch progress and enabled series audio and subtitle preferences through Jellyfin on participating devices.
- Watch Together members can share round-trip time, drift and buffering for the current video. Sharing resets on video change.
- Customize home sections and pin series. Followed shows gain a countdown, optional notifications and a confirmation step for missing episode reports. Compatible devices can preload one to three episodes with a storage limit.

### Changed

- Limited home image prefetching and improved ambient sampling and remote handoff checks. JMS rechecks the target when the playback session changes.

### Update notes

- Device sync is off by default. Bookmarks and performance settings stay local. Actual playback depends on the file, device, server and network.
- Episode alerts are checked on the home screen. Playback comparisons and subtitle timing depend on the player, available subtitle sources and video type.
