# JMS 0.12.1-jms.78

## 繁體中文 / Traditional Chinese

### 新增

- 在「設定 → 關於」啟用基本回報後，可另行同意「進階診斷」，協助找出特定頁面或操作發生的錯誤、介面卡頓與切換延遲。
- 播放異常時，可回報播放方式、解碼器類別、字幕格式、緩衝與掉幀。使用「一起看」時，也可回報校正前的時間差與重新連線結果。

### 更新注意事項

- 升級不會自動啟用進階診斷。回報不含帳號、片名、房號或裝置識別碼。可隨時改回基本回報或關閉回報，切換帳號或接收端後須重新同意。
- 請先更新診斷接收服務，再啟用進階診斷。舊版接收服務不支援新增的欄位。

## English

### Added

- After enabling basic reports in Settings → About, you can opt in to extended diagnostics to help identify errors, slow frames and delays when switching screens.
- Playback reports can include the playback method, decoder type, subtitle format, buffer level and dropped frames. SyncPlay reports can include timing drift before correction and reconnection outcomes.

### Update notes

- Updating does not enable extended diagnostics. Reports exclude accounts, titles, room codes and device identifiers. You can switch back to basic reports or turn reporting off at any time. Switching accounts or receivers requires new consent.
- Update the diagnostics receiver before enabling extended reports. Older receivers cannot accept the new fields.
