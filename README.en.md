# JMS · Jellyfin client

[繁體中文](README.md) · **English**

JMS (Jim608 Media Server) lets you browse your Jellyfin library, resume a film or episode, and choose audio and subtitle tracks on phones, computers, and TV interfaces. This repository hosts the shared Flutter application and distributes the Android ARM64 package. You will need a Jellyfin server address and an account from its administrator.

## Download and install

| Platform | Where to get JMS |
| --- | --- |
| Android TV / Google TV | Download the `-universal.apk` for ARMv7 and ARM64 from [TV releases](https://github.com/jim608/JMS-Android-TV/releases). |
| Android ARM64 | Download the APK from [Android releases](https://github.com/jim608/JMS-Android/releases). The [.66 prerelease](https://github.com/jim608/JMS-Android/releases/tag/v0.12.1-jms.66) uses the existing JMS test signing key. |
| Windows x64 | Get the Setup installer from [Windows releases](https://github.com/jim608/JMS-Desktop/releases). [Windows installation guide](https://github.com/jim608/JMS-Desktop/blob/jms/README.en.md) |
| Linux x86_64 | Get the signed `-signed.flatpak` bundle from [Linux releases](https://github.com/jim608/JMS-Linux/releases). If you installed from a Flatpak repository, follow the [update guide](https://github.com/jim608/JMS-Linux/blob/jms/README.en.md) for that source. |
| Steam Deck | The [Steam Deck guide](https://github.com/jim608/JMS-SteamDeck/blob/jms/README.en.md) covers Desktop Mode installation and controller use. [Deck test builds](https://github.com/jim608/JMS-SteamDeck/releases) have their own version numbers. |

**First run on Android**

1. Download the ARM64 APK for your chosen release. Verify it against that release’s `SHA256SUMS.txt`, then install it.
2. Open JMS, enter your Jellyfin server address, and sign in. Select a title to play it or resume where you left off.
3. To check for updates, open **Settings → About**. Enable prerelease updates if you want test builds. Android asks you to confirm installation after the download.

## Watching and requesting media

- **Subtitle timing.** Supported players can adjust the offset and remember it for the account, edition, and subtitle track. MPV on Windows and Linux lets you adjust the primary and secondary tracks independently.
- **Offline viewing.** Download videos to the device when your server permits it. You can see or cancel a queued download, then play completed downloads from the offline library.
- **Watch Together.** Create or join rooms on a Jellyfin server with SyncPlay support. On TV, open Watch Together from the expanded top navigation bar. Available room controls depend on your account permissions.
- **Seerr requests and reports.** If your administrator has configured Jellyseerr or Seerr, use your account to find titles missing from the library, track requests, or report playback issues.
- **Playback preferences.** Switch themes, adjust ambient lighting, or set a sleep timer. Desktop users can opt in to sharing playback status on Discord.

## Interface preview

![Desktop home screen of the JMS web app with a demo library](docs/images/jms-desktop-home.png)

The screenshot shows the .44 web app with a demo library. See the [phone-width home screen](docs/images/jms-mobile-home.png), [title details](docs/images/jms-desktop-details.png), and [screenshot sources](docs/images/README.md).

## Source and license

JMS maintains its own `jms` branch, release schedule and update channels. We review upstream changes individually. JMS is based on [Fladder](https://github.com/DonutWare/Fladder) and is licensed under the [GNU GPLv3](LICENSE). Use the Flutter SDK pinned in [.fvmrc](.fvmrc) and the dependencies in [pubspec.lock](pubspec.lock) when building from source. Each release provides the corresponding application source and third-party native component and license materials.

[English changelog](CHANGELOG.en.md) · [Build guide](DEVELOPEMENT.md) · [Third-party sources and licenses](docs/JMS_SOURCES.md) · [Report an issue](https://github.com/jim608/JMS-Android/issues)
