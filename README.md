# JMS · Jellyfin 用戶端

**繁體中文** · [English](README.en.md)

JMS（Jim608 Media Server）讓你在手機、電腦和電視介面上瀏覽自己的 Jellyfin 媒體庫、續播影片、選擇音軌與字幕。這個倉庫維護各平台共用的 Flutter 原始碼，也提供 Android ARM64 安裝包。使用前請向伺服器管理者取得 Jellyfin 網址與帳號。

## 下載與安裝

| 平台 | 安裝方式與下載入口 |
| --- | --- |
| Android TV / Google TV | 從[電視版發行頁](https://github.com/jim608/JMS-Android-TV/releases)取得支援 ARMv7 與 ARM64 的 `-universal.apk`。 |
| Android ARM64 | 從 [Android 發行頁](https://github.com/jim608/JMS-Android/releases)下載 APK。[.66 預發行版](https://github.com/jim608/JMS-Android/releases/tag/v0.12.1-jms.66)沿用 JMS 測試簽章。 |
| Windows x64 | 從 [Windows 發行頁](https://github.com/jim608/JMS-Desktop/releases)取得 Setup 安裝程式。[Windows 安裝指南](https://github.com/jim608/JMS-Desktop#readme) |
| Linux x86_64 | 從 [Linux 發行頁](https://github.com/jim608/JMS-Linux/releases)取得簽署的 `-signed.flatpak`。使用軟體庫安裝的使用者請依[更新指南](https://github.com/jim608/JMS-Linux#readme)操作。 |
| Steam Deck | [Steam Deck 指南](https://github.com/jim608/JMS-SteamDeck#readme)說明桌面模式安裝與控制器操作。[Deck 專用測試包](https://github.com/jim608/JMS-SteamDeck/releases)有獨立版號。 |

**Android 首次使用**

1. 選擇該版本的 ARM64 APK，依發行頁的 `SHA256SUMS.txt` 核對檔案後安裝。
2. 開啟 JMS，輸入 Jellyfin 伺服器網址並登入。選擇影片後可直接播放，或從上次的位置繼續觀看。
3. 日後可在「設定 → 關於」檢查更新。若要接收預發行版，開啟「接收測試版」；下載完成後，Android 會請你確認安裝。

## 觀看與點片

- **字幕校時**　支援的播放器可微調字幕偏移，並依帳號、影片版本與字幕軌記住設定。Windows／Linux 的 MPV 可分別調整主字幕與次字幕。
- **離線觀看**　伺服器允許下載時，可將影片儲存在裝置。下載入列後即可查看狀態或取消，完成後可從離線媒體庫播放。
- **一起看**　在支援 Jellyfin SyncPlay 的伺服器上建立或加入房間。電視版可從展開的頂部導覽列進入；可用操作依帳號權限而定。
- **Seerr 點片與回報**　管理者配置 Jellyseerr／Seerr 後，可用自己的帳號搜尋尚未入庫的作品、追蹤申請或回報播放問題。
- **播放偏好**　可切換深淺色、調整環境光或設定睡眠計時。桌面版的 Discord 播放狀態分享預設關閉，可自行開啟。

## 介面預覽

![JMS 網頁版桌面首頁，使用示範媒體庫](docs/images/jms-desktop-home.png)

上圖為 .44 網頁版的示範媒體庫。另見[手機寬度首頁](docs/images/jms-mobile-home.png)、[影片詳情](docs/images/jms-desktop-details.png)與[截圖來源](docs/images/README.md)。

## 原始碼與授權

JMS 獨立維護 `jms` 分支、版本與更新頻道，按需審查並採用上游修正。JMS 源自 [Fladder](https://github.com/DonutWare/Fladder)，採用 [GNU GPLv3](LICENSE)。建置請依 [.fvmrc](.fvmrc) 選用 Flutter SDK，保留 [pubspec.lock](pubspec.lock) 鎖定的依賴。各版本的對應原始碼、第三方原生元件及授權材料可在該版發行頁取得。

[繁體中文版本紀錄](CHANGELOG.md) · [建置指南](DEVELOPEMENT.md) · [第三方來源與授權](docs/JMS_SOURCES.md) · [問題回報](https://github.com/jim608/JMS-Android/issues)
