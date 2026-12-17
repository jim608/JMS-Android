# Steam Deck TEST 安裝與移轉

## 第一次安裝含更新功能的版本

1. 完全關閉 JMS。從 [JMS-SteamDeck](https://github.com/jim608/JMS-SteamDeck/releases) 取得標示含新版啟動器的 Linux x64 TEST 壓縮檔，核對公布的 SHA-256。解壓到可寫入的新資料夾，保留原本可用的版本。
2. 舊版可攜包要接續使用設定時，在檔案管理員顯示隱藏資料夾。首次啟動前，只複製舊版 `.jms-steamdeck-test` 裡的 `config`、`data` 到新版的相同位置。請勿複製 `updates` 或覆蓋已有資料的新設定檔。系統鑰匙圈與外部媒體不在複製範圍內。
3. 在桌面模式執行 `Launch-JMS-SteamDeck.sh`，Steam 捷徑也指向它。App 內更新需 Python 3.10 以上。之後版本切換沿用原捷徑及設定資料夾。

使用 Flatpak 或 Arch 套件的玩家請保留原安裝方式，避免混用資料夾。若舊版能正常播放而新版閃爍或崩潰，可繼續使用舊版，等候裝置相容性驗證。

## 啟動或播放異常

- 可攜包依賴主機的 GTK、libsecret、libmpv 等函式庫。若系統載入失敗並以 127 結束，新啟動器會嘗試列出缺少的檔名。桌面模式有 kdialog 或 zenity 時會顯示訊息，否則請查看終端機。不要單獨複製其他系統的 .so，也不需要解除 SteamOS 唯讀保護。
- 掌機相容模式預設使用 Skia 和軟體視訊紋理，輸出紋理上限為 1920 × 1080。允許硬體解碼時會請求 `auto-copy`，原本關閉硬解便維持關閉。明確指定的 Impeller 設定優先。
- 要比較兩種顯示路徑，可在 Steam 啟動選項暫時使用 `JMS_DECK_COMPATIBILITY=0 %command%`，移除即可還原預設。請分別記錄桌面與遊戲模式、首頁與播放畫面，還有播放資訊中的實際解碼器。
