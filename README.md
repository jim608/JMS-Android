<h1 align="center">JMS</h1>

<p align="center">
  <strong>在手機、電視、電腦和掌機上觀看你的 Jellyfin 媒體庫。</strong><br>
  繁體中文 · <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/jim608/JMS-Android/releases"><img src="docs/images/get-android.svg" width="126" alt="下載 Android"></a>
  <a href="https://github.com/jim608/JMS-Android-TV/releases"><img src="docs/images/get-tv.svg" width="148" alt="下載 Android TV"></a>
  <a href="https://github.com/jim608/JMS-Desktop/releases"><img src="docs/images/get-windows.svg" width="134" alt="下載 Windows"></a>
  <a href="https://github.com/jim608/JMS-Linux/releases"><img src="docs/images/get-linux.svg" width="110" alt="下載 Linux"></a>
  <a href="https://github.com/jim608/JMS-SteamDeck/releases"><img src="docs/images/get-deck.svg" width="152" alt="下載 Steam Deck"></a>
</p>

<p align="center">
  <img src="docs/images/jms-player-desktop.png" width="75%" alt="JMS 桌面播放器，顯示章節、音軌和字幕控制">
  <img src="docs/images/jms-player-portrait.png" width="21.6%" alt="JMS 手機直向播放器">
</p>

[播放器預覽](docs/images/README.md)使用示範影片《霧港夜行》。JMS 是獨立維護的 Jellyfin 用戶端，使用前請準備自己的伺服器網址和帳號。

## 選擇下載檔案

上方按鈕會開啟各平台的發行頁。在標示 **Pre-release** 的版本下展開 **Assets**，依裝置選擇檔案。手機和電視各有自己的更新頻道，版號可能不同。

| 裝置 | 下載與安裝 |
| --- | --- |
| [Android 手機與平板](https://github.com/jim608/JMS-Android/releases) | ARM64 裝置請選 `-arm64-test-signed.apk`。更新時沿用相同簽章，保留原有安裝。 |
| [Android TV 與 Google TV](https://github.com/jim608/JMS-Android-TV/releases) | 選 `-universal.apk`，支援 ARMv7 和 ARM64。使用遙控器的方向鍵與確認鍵操作。 |
| [Windows](https://github.com/jim608/JMS-Desktop/releases) | x64 電腦請選 `-x64-setup.exe`。安裝程式未做程式碼簽章，請先核對發行頁提供的 SHA-256。[安裝指南](https://github.com/jim608/JMS-Desktop#readme) |
| [Linux](https://github.com/jim608/JMS-Linux/releases) | x86_64 請選 `-signed.flatpak`。已透過軟體庫安裝的使用者請依[更新指南](https://github.com/jim608/JMS-Linux#readme)操作。 |
| [Steam Deck](https://github.com/jim608/JMS-SteamDeck/releases) | 選 `JMS-SteamDeck-TEST-…tar.gz`。在桌面模式解壓縮，依[掌機指南](https://github.com/jim608/JMS-SteamDeck#readme)設定 Steam Input 鍵盤對應。 |
| iPhone 與 iPad | 請用 Safari 開啟管理者提供的 JMS 網址。目前使用私人 Web 版，無需下載安裝包。 |

## 第一次使用

1. 開啟 JMS，選擇伺服器或輸入 Jellyfin 網址，再用自己的帳號登入。私人 Web 版可由管理者預先設定伺服器。
2. 從首頁選擇影片。播放時可切換音軌與字幕，並在支援的播放器中微調字幕時間。手機直向播放時可直接在字幕面板調整偏移。
3. 想熟悉操作時，從「更多」或「設定」開啟使用教學。Android 手機可在「設定 → 關於」開啟「接收測試版」並檢查更新。

## 接著看與重新觀看

在影集或單季詳情頁選「重新觀看」。即使整季都看過，重看完第 1 集，第 2 集仍會出現在「接著看」。原本的已看紀錄會保留，重看進度則依裝置、伺服器和帳號分開儲存。

- **Seerr 點片**　登入時，JMS 會嘗試連線至已驗證的 Seerr。無法自動驗證時可手動登入。點片服務離線時，仍可觀看 Jellyfin 媒體庫。
- **一起看與離線觀看**　伺服器支援 SyncPlay 時可建立或加入房間。具備下載權限的帳號可在支援的裝置上儲存影片。
- **播放偏好**　依平台調整環境光、睡眠計時與字幕。Windows 和 Linux 的 MPV 播放器可分別調整主字幕和次字幕的時間。

## 原始碼與授權

這裡維護 JMS 共用的 Flutter 原始碼及 Android 手機版發行檔。JMS 源自 [Fladder](https://github.com/DonutWare/Fladder)，採用 [GNU GPLv3](LICENSE)，自行維護 `jms` 分支、版本和更新頻道。建置請使用 [.fvmrc](.fvmrc) 指定的 Flutter SDK 與 [pubspec.lock](pubspec.lock) 鎖定的依賴。相應原始碼與第三方授權材料請見各版發行頁。

[版本紀錄](CHANGELOG.md) · [建置指南](DEVELOPEMENT.md) · [第三方來源與授權](docs/JMS_SOURCES.md) · [回報問題](https://github.com/jim608/JMS-Android/issues)
