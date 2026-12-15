# JMS 桌面發布與更新來源

Windows 與 Linux 共用 [JMS-Android 的 jms 分支](https://github.com/jim608/JMS-Android/tree/jms)，各平台倉庫保存發行文件、發布記錄與更新來源。

| 平台 | 發布倉庫 | 更新資訊 | 適用範圍 |
| --- | --- | --- | --- |
| Windows | [JMS-Desktop](https://github.com/jim608/JMS-Desktop/releases) | update.json | Windows x64 |
| Linux Flatpak | [JMS-Linux 安裝頁](https://jim608.github.io/JMS-Linux/) | Flatpak Portal | x86_64 正式／預發行頻道 |
| Linux 舊版 pacman | [JMS-Linux](https://github.com/jim608/JMS-Linux/releases) | update-linux.json | EndeavourOS／Arch x86_64 |
| Android | [JMS-Android](https://github.com/jim608/JMS-Android/releases) | 既有 Android 格式 | 維持既有渠道 |

自動檢查不會自動安裝。安裝前核對平台、架構、版本、檔案大小及 SHA256；穩定版不接收測試版，不同平台不得互相作為備援。

## Linux Flatpak 更新

[安裝頁](https://jim608.github.io/JMS-Linux/) 提供正式版 `JMS.flatpakref` 與預發行版 `JMS-beta.flatpakref`。Linux x86_64 的兩個頻道共用應用程式 ID `com.jim608.jms`。安裝另一個分支前先關閉 JMS，切回較舊版本前先備份個人資料。舊版單檔即使標為預發行版，也可能使用 `stable` 分支。首次加入 `beta` 需要開啟對應的安裝連結並在系統確認。

- 在支援更新的桌面環境，JMS 透過 Flatpak Portal 查詢目前安裝來源的版本，由使用者確認後交給系統安裝。完成後重新開啟 JMS。分支名稱只代表執行中的版本，無法保證已連上官方來源。
- 若兩個分支皆已由目前使用者安裝，執行 `flatpak make-current --user com.jim608.jms beta` 可將預設分支改成預發行版。將最後一個參數改為 `stable` 可切回正式版。
- 若桌面未提供更新對話框，可用 `flatpak update --user com.jim608.jms//beta` 更新相同分支。此指令適用於已加入該來源的個人安裝。

### 全平台發布時同步 Linux 來源

每次包含 Linux 的發布都要完成來源同步。預發行使用 `beta`，正式發布使用 `stable`。簽署、獨立驗簽、安裝和升級測試在擁有者的發行環境完成，私鑰不進入 CI 或 Pages。先將同版本執行檔、完整對應來源、驗證回執與公鑰發布至 JMS-Linux 並完成匿名下載驗證，再讓更新來源指向它。

1. 從完成驗簽的封存目錄匯出 `<channel>-pages`，保留原始 summary 和簽章。在同層提供 `<channel>-origin-proof.json` 及 `upgrade-proof.json`。升級回執需包含清單雜湊、目標 commit、測試資料保留及另一個頻道未變的證據。用 `scripts/jms_flatpak_channel.py check` 可在發版前離線核對檔案。
2. 將已啟用專案隱私檢查的 JMS-Linux 工作區快轉到含最新發布紀錄的 `jms` 分支。從共用來源執行以下命令，替換候選及工作區路徑。首次同步首頁或說明文件時可另加 `--site` 指向三個已審查的檔案所在目錄。

```sh
python3 scripts/sync_jms_flatpak_release.py check --channel beta --candidate <path-to-beta-pages> --checkout <path-to-JMS-Linux>
python3 scripts/sync_jms_flatpak_release.py sync --channel beta --candidate <path-to-beta-pages> --checkout <path-to-JMS-Linux>
```

3. 同步工具會核對公開 tag、附件、簽署和升級回執，檢查候選與既有來源，執行隱私掃描，提交並推送已核對的檔案。Pages 更新後會匿名讀回新頻道的候選檔案、首頁與另一頻道的關鍵檔案。若推送後網站尚未同步，僅以 `verify` 取代 `sync` 重查。最後使用乾淨的 Flatpak 使用者目錄從公開網址重新安裝，核對公鑰、分支與實際 commit。保留查驗結果，分開記錄桌面授權對話框的實機測試。

## Linux 0.11.1-jms.21

[此版本已提供測試版下載](https://github.com/jim608/JMS-Linux/releases/tag/v0.11.1-jms.21)，包含 pacman 套件、可攜式套件、完整來源、更新資訊、SHA256 清單與原生插件材料。

已在隔離 Arch 桌面環境驗證安裝、啟動、套件升級及設定保留。Seerr 工作階段使用 Secret Service，已檢查跨程序讀取、服務重啟後還原及登出清除。需要已解鎖的桌面金鑰圈；安全儲存不可用時不採用明文替代。

實體 EndeavourOS 的 GPU 播放、真實帳號登入與 Polkit 安裝視窗仍需驗證，不宣稱支援所有 Linux 發行版。

## Windows 發布條件

Windows 建置使用 `build_jms_windows.ps1`，以 `SourceCommit` 綁定已提交來源，並以 `NativeMaterials` 指定與 `config/jms_windows_native.json` 相符的二進位及相應來源快取。檢查器核對 DLL、一般與延遲載入依賴、套件與來源 SHA256，不能沿用 Android 的材料核准。

目前 Windows 尚未提供公開 Release。既有 ANGLE 封存內的相依元件仍需補齊精確來源／授權材料，原生二進位與相應來源中的上游建置路徑、測試金鑰及特殊封存也須完成逐項隱私核對；能啟動或安裝不代表這些發布條件已完成。Windows 安裝程式未簽章。

## 發布記錄

`publish_jms_release.py --platform linux` 或 `--platform windows` 沿用共同的草稿上傳、雜湊核對、公開及匿名下載驗證流程。完整資產清單與平台材料核對記錄先提交於對應發布倉庫；tag 指向該發布記錄提交，`sourceCommit` 另外記錄共用 Flutter 來源。

GitHub 自動產生的 Source code.zip 僅包含發布倉庫文件。每個 Release 必須另外附上與建置 commit 逐檔一致的完整來源封存，並包含固定修訂的子模組。不得以未提交工作樹或另一個平台的產物替代。

保留 Fladder／DonutWare 署名、GPLv3 與所有必要第三方材料；公開資料僅使用設定說明與範本。
