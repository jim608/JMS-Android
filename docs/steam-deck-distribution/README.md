# JMS Steam Deck TEST

[Steam Deck TEST](https://github.com/jim608/JMS-SteamDeck/releases) 提供 Linux x64 可攜測試包。使用 Flatpak 的玩家請依 [JMS-Linux](https://github.com/jim608/JMS-Linux) 的說明操作。兩者各自更新，遊戲模式和桌面模式都不會改變安裝來源。

本目錄說明目前原始碼。App 內更新需要附帶新版啟動器的 TEST 安裝包，已發布的 .78 沒有這項功能。

- [初次安裝、移轉及播放相容性](INSTALL.zh-Hant.md)
- [自動下載、確認更新與復原](UPDATE_POLICY.zh-Hant.md)
- [手把與鍵盤](CONTROLLER_GUIDE.zh-Hant.md)
- [驗收紀錄及待測硬體](ACCEPTANCE.zh-Hant.md)

## English

Steam Deck TEST is a portable Linux x64 build. The in-app updater requires a release with the new launcher. Version .78 and earlier require a one-time manual migration. Keep your last working install intact. With JMS closed, extract the new package to a fresh writable folder. Copy only `.jms-steamdeck-test/config` and `.jms-steamdeck-test/data` before first launch. Point Steam to `Launch-JMS-SteamDeck.sh` and keep that shortcut across updates. Python 3.10 or later is required for updates.

In Settings → About, automatic downloads are optional. Installation and restart require confirmation. If a trial fails to start, the launcher restores the previous build and its settings. You can also select the previous version after a successful update. Portable builds still require compatible system libraries, including libmpv. Keep using a working version if your Deck has playback or display issues. Flatpak users should stay on their selected JMS-Linux branch.
