<h1 align="center">JMS</h1>

<p align="center">
  <strong>Watch your Jellyfin library on your phone, TV, computer or handheld.</strong><br>
  <a href="README.md">繁體中文</a> · English
</p>

<p align="center">
  <a href="https://github.com/jim608/JMS-Android/releases"><img src="docs/images/get-android.svg" width="126" alt="Download Android"></a>
  <a href="https://github.com/jim608/JMS-Android-TV/releases"><img src="docs/images/get-tv.svg" width="148" alt="Download Android TV"></a>
  <a href="https://github.com/jim608/JMS-Desktop/releases"><img src="docs/images/get-windows.svg" width="134" alt="Download Windows"></a>
  <a href="https://github.com/jim608/JMS-Linux/releases"><img src="docs/images/get-linux.svg" width="110" alt="Download Linux"></a>
  <a href="https://github.com/jim608/JMS-SteamDeck/releases"><img src="docs/images/get-deck.svg" width="152" alt="Download Steam Deck"></a>
</p>

<p align="center">
  <img src="docs/images/jms-player-desktop.png" width="75%" alt="JMS desktop player with chapter, audio and subtitle controls">
  <img src="docs/images/jms-player-portrait.png" width="21.6%" alt="JMS phone player in portrait mode">
</p>

The [player previews](docs/images/README.md) use a sample title, *霧港夜行*. JMS is an independently maintained Jellyfin client. You will need a Jellyfin server address and an account.

## Choose a download

Each button above opens the releases for that platform. Expand **Assets** under a **Pre-release** and choose the file for your device. Phones and TVs have separate update channels and may show different version numbers.

| Device | Download and installation |
| --- | --- |
| [Android phones and tablets](https://github.com/jim608/JMS-Android/releases) | Choose `-arm64-test-signed.apk` for ARM64 devices. Install updates over your existing copy with the same signing key. |
| [Android TV and Google TV](https://github.com/jim608/JMS-Android-TV/releases) | Choose `-universal.apk` for ARMv7 or ARM64. Use the directional pad and OK button on your remote. |
| [Windows](https://github.com/jim608/JMS-Desktop/releases) | Choose `-x64-setup.exe` for x64 PCs. The installer is unsigned. Check its SHA-256 against the release before installing. [Installation guide](https://github.com/jim608/JMS-Desktop#readme) |
| [Linux](https://github.com/jim608/JMS-Linux/releases) | Choose `-signed.flatpak` for x86_64. If you installed from a repository, follow the [update guide](https://github.com/jim608/JMS-Linux#readme). |
| [Steam Deck](https://github.com/jim608/JMS-SteamDeck/releases) | Choose `JMS-SteamDeck-TEST-…tar.gz`. Extract it in Desktop Mode and follow the [Deck guide](https://github.com/jim608/JMS-SteamDeck#readme) to map keyboard controls in Steam Input. |
| iPhone and iPad | Open the private JMS web address provided by your administrator in Safari. No download is required. |

## Get started

1. Choose a server or enter your Jellyfin address and sign in with your account. Your administrator can set the server in advance for the private web app.
2. Pick a title on the home screen. During playback, switch audio tracks or subtitles and adjust timing where supported. On a phone in portrait mode, you can adjust the offset from the subtitle panel.
3. Open the guide from More or Settings to learn the controls. On an Android phone, enable pre-release updates under Settings → About to check for new builds.

## Rewatch a series

Choose **Rewatch** on a series or season page. Even if you have finished the season, watching episode 1 again puts episode 2 in **Next Up**. Your original watch history stays intact. Each device stores rewatch progress separately for each server and account.

- **Seerr requests** — JMS tries to sign you in to a verified Seerr service when you log in. If verification fails, you can sign in manually. Your Jellyfin library remains available when Seerr is offline.
- **Watch together or offline** — Join or create a room on servers with SyncPlay. If your account has download permission, you can save videos on supported devices.
- **Playback preferences** — Adjust ambient light, the sleep timer and subtitles where supported. The MPV player on Windows and Linux has separate timing controls for primary and secondary subtitles.

## Source and license

This repository hosts the shared Flutter source and Android phone releases. JMS originated from [Fladder](https://github.com/DonutWare/Fladder) and is licensed under the [GNU GPLv3](LICENSE). JMS maintains its own `jms` branch, release schedule and update channels. Use the Flutter SDK pinned in [.fvmrc](.fvmrc) and the dependencies in [pubspec.lock](pubspec.lock). Each release includes the corresponding source and third-party licensing materials.

[Changelog](CHANGELOG.en.md) · [Build guide](DEVELOPEMENT.md) · [Third-party sources and licenses](docs/JMS_SOURCES.md) · [Report an issue](https://github.com/jim608/JMS-Android/issues)
