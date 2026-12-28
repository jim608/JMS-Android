# JMS 跨平台介面與動效改善計畫

**目標**　縮短選擇到回饋的時間，保留觸控、滑鼠、鍵盤、手把與 TV 遙控器的操作線索，消除隱藏畫面的無效工作。

**架構**　兩個 jms 分支各自沿用 Flutter、Material、Riverpod 與 InterfaceMotion。保留平台的返回手勢、既有播放器與 TV 專用布局。從應用程式入口傳遞減少動態偏好，不改變顯示比例、焦點、認證、播放進度或資料請求。

**範圍**　共用程式涵蓋 Android 手機和平板、Windows、Linux、Steam Deck、私人 Web 以及共用程式中的 Apple 平台分支。Android TV 另查 Flutter 與原生介面。驗收區分原始碼、合成測試、瀏覽器和實機。

## 原則與驗收重點

- 以 140 ms 為局部回饋、220 ms 為內容過場。退出不阻塞下一次操作，減少動態或低資源時直接呈現狀態。保留必要的提示停留時間、手勢追蹤及輸入防抖。
- 快速反覆切換只允許目前項目回應。舊的詳情頁不得保留按鍵焦點或在背景重繪。
- 滑鼠離開時維持鍵盤焦點，長按或取消後回復原狀。觸控及遙控器都要看得出選取狀態。
- 隱藏、切到背景或銷毀後停止無意義的排程。回到前景只恢復必要工作。
- 桌面視窗、窄手機、掌機橫向及電視尺寸都需檢查，保留文字縮放、方向及安全邊界。

## 執行順序

### 1. 導覽與詳情

- [x] 以 test/interface_motion_test.dart 重現切換同類圖示沒有過渡、詳情頁殘留一秒、隱藏元件仍可取得焦點，記錄每 16 ms 驅動至靜止所需次數。
- [x] 在 lib/main.dart 和 lib/util/interface_motion.dart 統一環境設定。修正 navigation_button.dart、collapse_button.dart、animated_visibility.dart 和 nested_details_screen.dart 的過渡與輸入。
- [x] 驗收選取途中、穩定後、減少動態、迅速反向及焦點。執行 detail_load_recovery_test.dart 和導覽測試。

### 2. 首頁與媒體卡

- [x] 檢查 lib/screens/shared/media 的 media_banner、tv_slider_banner、carousel_banner、tv_poster_row，停用隱藏和單項輪播的無效計時，保留手動選擇。
- [x] 修正 lib/util/focus_provider.dart、海報動作與收藏圖示的按下、取消、焦點和生命週期。
- [x] 以 home_banner_motion_test.dart、focus_button_motion_test.dart 及既有海報、輪播測試驗收。

### 3. 媒體庫、搜尋、設定與浮層

- [x] 檢查 library、library_search、settings、seerr 與共用展開項目，區分動畫、資料防抖、使用者控制的進度。
- [x] 同步虛擬鍵盤及其內容區，側欄遵循文字方向。通知出場可中斷，檢查相片、下載進度、控制面板和操作列。
- [x] 執行搜尋、設定、鍵盤、捲動、通知及圖片相關測試。

### 4. 播放控制

- [x] 在 lib/screens/video_player 內統一控制列、快轉提示、選項的回饋。確認隱藏時的指標、焦點、計時及重繪。檢查原生 TV 焦點與操作提示。
- [x] 執行 player_motion_test.dart、手機、掌機、遙控器、進度列測試。保留字幕、解碼、環境光及串流邏輯。

### 5. 回歸、效能及交付

- [x] 各庫執行 flutter analyze --no-pub、flutter test --no-pub 及 git diff --check。共用 Web 執行 Chrome 相容測試，另核對 TV 原生測試。僅納入審查過的路徑，通過隱私檢查和 hooks 後在 jms 分批提交。
- [x] 對照相同情境的排程次數、閒置 ticker 以及動畫時間。這些指標不能換算成電池續航。
- [ ] 實機驗收須另有可用測試裝置。固定更新率、亮度、媒體、網路及電源模式，預熱後交替量測基準與候選各三輪。每輪首頁閒置、快速捲動、播放並切換控制列各五分鐘。記錄 UI 與 raster p50/p95、超過單幀預算比例、CPU、GPU 和每分鐘耗能。分開報告首次與預熱結果。沒有量測時不推估改善百分比。

## 實作與檢查紀錄

### 平台和互動

| 使用情境 | 實作與驗證 | 尚需裝置確認 |
| --- | --- | --- |
| Android 手機和平板 | 海報點按、橫向拖曳、直向滑除通知、詳情返回、控制列和選用的 Android 原生播放器 | 觸控延遲、系統返回手勢和實際播放 |
| Windows、Linux | 滑鼠離開後仍保留鍵盤焦點。確認鍵按住有回饋，放開只執行一次。捲動、側滑視窗及拖曳分隔線採用一致節奏 | 實體高更新率螢幕、觸控板與視窗合成 |
| Steam Deck | 在 800×500、854×480、1280×800 等版面驗證搜尋與選字。滑入中途核對鍵盤右緣與頁面左緣，誤差不超過一個邏輯像素 | 掌機按鍵及遊戲模式效能 |
| Android TV | 方向鍵焦點、按住確認鍵、焦點跨列、選項及播放控制。原生快轉保留最後方向與秒數，取消循環旋轉 | 實體遙控器連按、低階機型、字幕與 4K 播放 |
| 私人 Web | Chrome 使用本機 CanvasKit 測試鍵盤、輪播、導覽、浮層與控制列。原生測試送出手把 A 鍵，Web 測試送出 Enter | Safari、WebKit、實際瀏覽器手把與省電模式 |
| Apple 介面分支 | 以 iOS 手機和 macOS 桌面的 Flutter 模擬配置驗證浮層。保留原生轉場 | Apple 裝置與原生建置未驗證 |

### 動畫與耗電風險

- **原始碼盤點**　從 lib 內的 Dart 程式檢查常用隱式動畫、手動控制器、定時器、焦點與滑動操作，另查 Android 原生 Compose 動畫及其他平台殼層。保留使用者主動操作的拖曳、既有播放引擎、時鐘與防抖。登入視窗只改顯示方式，略過密碼錯誤晃動仍保留原有重試間隔。
- **詳情**　移除 1 秒雙頁交疊。切換時直接卸除舊頁，僅淡入新頁，舊載入圈和舊焦點同步退場。圖示切換加入選取鍵值，避免新舊圖示型別相同而直接跳換。
- **首頁**　單一項目、隱藏、滑動、按住、焦點停留、開啟選單、背景、輔助導覽或省資源時暫停自動換片。恢復後從完整週期開始。快速操作只顯示當前與上一份背景。拖曳期間移除項目後恢復不透明，清單更新時取消已移除項目的按住動作。
- **操作列**　隱藏控制項不接受原本位置的點擊或鍵盤焦點。通知滑除時立即移除，關閉中的動作不重複送出。減少動態時，虛擬鍵盤、側欄、選取及焦點直接更新。
- **播放與圖片**　播放控制列隱藏時暫停子元件的動畫，保留必要的播放及跳過邏輯。快轉與截圖提示結束後卸除標籤，離開時取消計時。相片幻燈片與自動下一集仍按原定時間執行，隱藏進度環不再訂閱約每秒 30 次的更新。
- **直播節目表**　已結束節目不再排程。未開始的節目只排一次首次更新，播放中才逐分鐘更新並在結束時清除進度。隱藏時取消排程。

### 可重現的測量

在兩份程式以相同 widget 測試觸發變化，使用 `pumpAndSettle(const Duration(milliseconds: 16))` 驅動至靜止。測量的是測試時間軸的推進次數，無法推算實機 FPS、光柵耗時或電池改善比例。初始和最終結果在兩個分支一致，最終 Chrome 測試也得到相同次數。

| 測試情境 | 修改前 | 修改後 | 減少動態前 → 後 |
| --- | ---: | ---: | ---: |
| 缺少影片資料，詳情載入轉為可重試 | 64 | 14 | 64 → 1 |
| 導覽從未選取改為已選取 | 16 | 9 | 16 → 1 |

兩項轉場停止時，測試均確認 `transientCallbackCount == 0`。另以實際點擊證明隱藏的海報快捷鍵不攔截主按鈕，並驗證按住、切換、取消、重新排序、關閉提示時連按和縮放文字。

### 驗證入口

- 執行 `flutter analyze --no-pub`，預期無問題。
- 在各自的程式庫執行 `flutter test --no-pub --dart-define=JMS_SEERR_SOURCE=https://jellyseerr.jms.example.invalid --dart-define=JMS_LEGACY_SEERR_SOURCE=https://jellyseer.jms.example.invalid`，另以 `flutter test --no-pub test/jms_seerr_private_source_test.dart` 驗證無預設來源。
- 快速檢查可跑 `flutter test --no-pub test/interface_motion_test.dart test/overlay_motion_test.dart test/focus_button_motion_test.dart test/home_banner_motion_test.dart test/idle_motion_test.dart test/player_motion_test.dart test/handheld_keyboard_layout_test.dart`。
- 共用版 Web 可跑 `flutter test --no-pub --platform chrome test/interface_motion_test.dart test/overlay_motion_test.dart test/handheld_layout_browser_test.dart test/handheld_keyboard_layout_test.dart test/player_motion_test.dart test/home_banner_motion_test.dart test/focus_button_motion_test.dart`。測試伺服器需能提供相符的 CanvasKit。
- Android 執行對應變體的 Debug JVM 單元測試。Flutter 已獨立驗證，JVM 測試排除 Flutter 編譯與資產複製工作，沒有產生發行包。

### 本庫執行結果

共用版的 Flutter 完整回歸通過 3,788 項，依測試條件跳過 5 項，沒有失敗。靜態分析無問題。另以無預設服務來源的配置測試 168 項，全部通過。補充測試與完整回歸有重疊。Android ProductionDebug 版 39 項 JVM 測試全部通過。實際 Chrome 跑過 58 項測試，全部通過。

以文字掃描檢查 883 份 Dart 檔，排除常見生成檔。針對 AnimatedOpacity、AnimatedContainer、AnimatedSize、AnimatedSwitcher、AnimatedAlign、AnimatedFractionallySizedBox、AnimatedSlide、AnimatedScale、AnimatedPadding、AnimatedRotation 和 TweenAnimationBuilder，限在第一個 child 或 children 參數之前直接指定固定 Duration 的寫法，由 70 處降至 0 處。這項檢查用來找漏項，不含所有依賴和手動控制器。

本次為本機程式與測試改善。尚未做個人帳號登入、實機連續播放、裝置耗電量測、簽章、發布或部署。
