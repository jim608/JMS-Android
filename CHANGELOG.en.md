# JMS 0.12.1-jms.88

## Changed

- Continue Watching, Up Next and recently added videos now use consistent card sizes on wide screens. Carousel titles and long titles in short landscape windows wrap to fit.
- Opening a category such as Series keeps the category name in the page title and search prompt. Reduced motion applies layout changes immediately.
- Large subtitle tracks and viewing histories are processed in the background to keep navigation responsive.

## Fixed

- On Steam Deck and in controller mode, press A when Skip Intro appears. Fixed repeated actions on held buttons and focus or back navigation in Up Next, subtitle sync and the live TV guide.
- Windows Setup asks the matching JMS window to close. Adjusted ambient light sampling to reduce flicker at the sides of the video on Windows. The desktop and web playback overlay now extends to the bottom edge.
- Kept the last row of titles clear of the search bar in landscape and input fields accessible above the keyboard. Selecting a song after sorting plays the displayed track.

## Update notes

- The Android ARM64 prerelease uses version code 2099 and updates .87 in place.

# JMS 0.12.1-jms.87

## Added

- Explore daily, weekly and monthly trends in your 2026 recap, including active dates, longest streak and favourite viewing times.
- Select a day or the full week from the date range menu in Following. Filter episodes by availability or resume progress.

## Changed

- Reduced repeated reads on the home screen, in search, in the live TV guide and in offline libraries. Large lists load posters and queue entries on demand.
- Administrators can review folder additions and removals before applying them. JMS checks each change against the server.

## Fixed

- Fixed incorrect selection of repeated songs in playlists and stopped stale responses from updating the screen after account changes.
- Kept chapter previews clear of the title and skip buttons while seeking in portrait mode. Ambient light pauses extra sampling when the picture is hidden.

## Update notes

- Jellyfin viewing hours are estimates based on the last play date, runtime and resume position. Each item counts once. Replays can move an item to another year.
- The Android ARM64 prerelease uses version code 2098 and updates .86 in place.

# JMS 0.12.1-jms.86

## Added

- Viewing stats now read watched and in-progress items from your Jellyfin account. Your 2026 year in review includes monthly hours, active days, top titles and genres. Save a recap card without titles or account details.
- Following now shows a weekly schedule with posters, air times, availability and progress when the server supplies them.

## Changed

- Improved batch library actions, playback queue handling and offline queries. Unrelated updates trigger fewer home screen redraws.

## Fixed

- Softened the lower overlay during landscape playback, kept chapter scrolling inside its panel and fixed shrinking picture-in-picture video near the credits and during automatic episode changes.

## Update notes

- Viewing time is estimated from the last play date, runtime and resume position. Each item counts once. Replays can move an item to another year. Device time is listed separately.
- The Android ARM64 prerelease uses version code 2097 and updates .85 or .84 in place.

# JMS 0.12.1-jms.85

## Fixed

- Fixed pulsing ambient light on both sides of a still scene during landscape playback on Android. Ambient light continues to follow the video automatically without an interval setting.

## Update notes

- The Android ARM64 prerelease uses version code 2096 and updates .83 or .84 in place with existing settings.

# JMS 0.12.1-jms.84

## Changed

- When upgrading from .82, turn on ambient light to follow playback automatically. Intensity, spread and the top and bottom glow controls remain available. The interval and sync switches are gone.
- The player offers Skip Intro and Keep watching when an opening chapter has a clear end. The prompt stays available when the controls hide. Startup waits and unnecessary redraws during playback have been reduced.

## Fixed

- Reduced Android ambient light flicker. A single blank sample holds the glow steady, while sustained black fades out. A failed capture no longer replays the last color transition.
- Updates from .82 also include fixes for an incorrect offline status after the library loads, overlapping intro controls on narrow screens and silent playback in some browsers.

## Update notes

- The Android ARM64 beta uses version code 2095 and updates .82 or .83 in place with existing settings. Early access remains a separate installation.

# JMS 0.12.1-jms.83

## Added

- The beta player recognizes opening chapters named OP, Opening, Intro, and common Chinese and Japanese equivalents. When the server provides no intro marker and the next chapter has a clear start time, the player offers Skip Intro and Keep watching.
- Choose Prompt only under Settings → Player → Intro. The prompt remains available when the controls hide. Choose Keep watching to dismiss it and continue playing the opening.

## Changed

- Ambient light now follows the video automatically when enabled. The interval and sync controls are gone. You can still adjust intensity, spread, and the glow above and below the video.
- Android sends fewer media notification updates during steady playback. Pausing, seeking, changing videos and stopping still update the controls immediately. The display can follow the system sleep timer after playback pauses or ends.
- The player redraws the chapter menu less often while hidden and reduces ambient light sampling when no glow is visible. Startup no longer includes a fixed delay.
- JMS combines duplicate connection checks, builds music queue rows on demand and loads followed shows and recent videos in smaller batches.

## Fixed

- A slow server status check could leave the app showing an offline message after the library had loaded.
- The intro prompt could cover controls on narrow screens. Playback could also start without sound in some browsers.
- In landscape, the shading behind the controls now fades below the toolbar when there is room, keeping captions near the bottom of the video legible.

## Update notes

- Server markers take priority. Chapter-only skips require confirmation even when automatic skipping is enabled. When chapters conflict or the opening has no following chapter, use the regular chapter menu.
- This Android ARM64 beta uses version code 2094 and updates the existing JMS installation. Stable and beta share app data. Early access installs separately. Switching channels does not automatically install an older version.

# JMS 0.12.1-jms.82

## Added

- Turn off the top and bottom ambient glow while keeping the side lights. This preference stays on the device.
- Compatible players can compare the same segment with different lighting or subtitle settings, align ASS and SSA dialogue, adjust drift with two points and save local scene bookmarks.
- Preview the likely playback method from a movie or episode. Optionally rewind a few seconds when resuming after at least six hours.
- Sync follows, rewatch progress and enabled series audio and subtitle preferences through Jellyfin on participating devices.
- Watch Together members can share round-trip time, drift and buffering for the current video. Sharing resets on video change.
- Customize home sections and pin series. Followed shows gain a countdown, optional notifications and a confirmation step for missing episode reports. Compatible devices can preload one to three episodes with a storage limit.

## Changed

- Limited home image prefetching and improved ambient sampling and remote handoff checks. JMS rechecks the target when the playback session changes.

## Update notes

- Device sync is off by default. Bookmarks and performance settings stay local. Actual playback depends on the file, device, server and network.
- Episode alerts are checked on the home screen. Playback comparisons and subtitle timing depend on the player, available subtitle sources and video type.

# JMS 0.12.1-jms.81

## Added

- Playback diagnostics suggest possible causes of buffering or dropped frames. Sustained drops reduce ambient lighting in steps. Effects recover when playback stabilizes. A performance-first option is also available.
- Remember audio, subtitles and timing by series. Choose a spoken line to adjust timing on supported text tracks.
- Tap the bell on a series to follow its weekly schedule, new arrivals and possible gaps. View monthly watch time, yearly totals and top genres on this device.
- Watch Together adds readiness, reactions and host-proposed controls. Restrictions apply only to JMS members who accept them.
- Android phones offer adjustable swipe zones and sensitivity, one-handed controls, touch lock and per-video automatic, original, fill and cinema zoom.
- Transfer playback at the current position or take it back from the remote. Compatible receivers expose audio, subtitles, timing and quality. Android phones can opt into lock screen controls while the remote is open.
- Smart downloads can fetch the next episode after you finish one. Optional cleanup only removes a watched smart download after its successor finishes downloading.

## Changed

- Improved adjacent artwork preloading, seek previews, directional key repeats and controller hints.

## Update notes

- Cross-device controls and Watch Together depend on server permissions, connectivity and compatible clients. Check both devices if a transfer is unconfirmed.
- New arrivals are checked on the home screen. Local viewing statistics start when enabled and can be turned off or cleared. Private sessions are excluded.
- Series track memory and smart downloads are off by default. Web does not support offline downloads. Line-based timing requires readable server text tracks. Use the default MPV player for Android phone transfers.

# JMS 0.12.1-jms.80

## Changed

- On Android phones in landscape, MPV now enlarges letterboxed movies when there is room at the sides. It preserves the aspect ratio and leaves room for captions that extend into the bars. Pinch inward to restore the original fit.
- Swipe vertically on the left half to adjust brightness or on the right half to adjust volume. Short and slightly angled swipes are easier to use. You can still swap sides in Settings.

## Fixed

- Fixed missed volume changes after a quick swipe and sudden jumps in brightness on the first swipe.
- Smoothed ambient lighting along black bars and corners while keeping captions legible.

## Update notes

- This prerelease updates the Android phone app only.

# JMS 0.12.1-jms.79

## Added

- Enable automatic checks in Settings → About to opt in to automatic downloads. Android, Windows, supported Arch packages and Steam Deck TEST can download updates while JMS is idle in the foreground on Wi-Fi or Ethernet. Playback or joining SyncPlay interrupts automatic downloads. Installation still requires confirmation.
- Steam Deck TEST can update from Settings, keep your preferences and return to the previous version. If a new build fails to start, the launcher tries to restore the previous version and data.

## Fixed

- Corrected video sizing for some widescreen titles and software rendering on Linux. Improved stability when resizing or closing a video.

## Update notes

- Automatic downloads default to off. Android also requires an unmetered connection. Flatpak users can opt in to a host timer for their existing branch.
- Older Steam Deck TEST builds require a one-time manual upgrade. Start JMS with the included launcher. Updates require Python 3.10 or later and playback still requires compatible system libraries. Compatibility mode is on by default on Deck. Screen flicker on physical devices remains under investigation.

# JMS 0.12.1-jms.78

## Added

- After enabling basic reports in Settings → About, you can opt in to extended diagnostics to help identify errors, slow frames and delays when switching screens.
- Playback reports can include the playback method, decoder type, subtitle format, buffer level and dropped frames. SyncPlay reports can include timing drift before correction and reconnection outcomes.

## Update notes

- Updating does not enable extended diagnostics. Reports exclude accounts, titles, room codes and device identifiers. You can switch back to basic reports or turn reporting off at any time. Switching accounts or receivers requires new consent.
- Update the diagnostics receiver before enabling extended reports. Older receivers cannot accept the new fields.

# JMS 0.12.1-jms.76

## Added

- Choose “Play on another device” on a movie or episode page to start or resume playback on a device signed in to your account. Use your phone to pause, resume or seek. JMS asks before replacing a video already playing there.
- Start a SyncPlay room from Home or a movie or episode page. Pick a room from the list or enter its six-digit code to join.
- Hosts can switch titles or play the next episode together. The room panel shows how far ahead or behind you are, and JMS corrects drift during playback.

## Update notes

- Update both devices to their latest JMS prereleases. On the receiving device, enable “Allow this account to control this device” in Remote Control and keep JMS in the foreground.
- SyncPlay requires access to the room and the video on the same Jellyfin server. Remote control pauses while you are in a room.

# JMS 0.12.1-jms.75

## Changed

- On Android phones, JMS briefly returns to portrait when you open the app or exit video playback. It then follows your system’s auto-rotate setting.
- During playback, the player still uses your preferred screen orientations.
- The portrait home banner now centers its artwork. Long titles wrap and resize to fit when no title logo is available.
- Starting with this build, expand the release notes when checking for updates to see changes for each version you skipped.

## Update notes

- This prerelease is for Android phones only.

# JMS 0.12.1-jms.74

## Changed

- JMS uses the current account’s settings first. If none are available, it copies supported preferences from the same account and preserves the originals.
- Linux keeps your previous rendering preference. Future changes in JMS apply only to JMS.
- JMS now maintains the player and picture-in-picture components alongside its source code, retaining the existing versions and licenses.

## Update notes

- Update Android in place and open JMS once to register content notifications again.
- This is a prerelease. Linux Flatpak uses the beta channel. Steam Deck has a separate test build.

# JMS 0.12.1-jms.73

## Added

- Linux Flatpak now has a separate prerelease channel. Settings shows the running branch and offers a link to switch channels.

## Update notes

- Existing bundle and stable installations keep their current branch. To opt in, open the [prerelease installer](https://jim608.github.io/JMS-Linux/JMS-beta.flatpakref) in your software center, then reopen JMS.
- On systems with Flatpak update support, confirm future updates for the current branch in JMS. Reopen JMS after playback and watch parties finish.
- Both branches share local data. Run one version at a time and back up settings before returning to an older version.

# JMS 0.12.1-jms.72

## Changed

- Large desktop and browser windows keep their navigation when you resize the window or change display scaling. You can still select TV mode manually.
- Short landscape screens prioritize the title and playback controls. With a controller, scrolling the library now keeps the selected artwork, title and year together.

## Fixed

- Fixed the home navigation appearing in the middle of the screen and blocking Resume. Scrolling content no longer shows through the navigation labels.
- Restored missing Chinese tab labels and fixed taps on browser navigation opening the featured movie when accessibility is enabled.
- Fixed large text overflowing library rows and duplicate titles on masonry cards without artwork.

## Update notes

- This is a prerelease. The separate Steam Deck test bundle requires Steam Input keyboard mapping.

# JMS 0.12.1-jms.71

## Changed

- Landscape playback controls stay centered when space allows and clear the timeline. Scroll the controls in very short windows.
- Chapters, audio, subtitles and speed remain accessible with larger text on phones. Cards without artwork give the title priority.

## Fixed

- Fixed missed pause taps in short windows, off-center controls on phones with a camera cutout, and the keyboard covering the diagnostics field.
- Handheld users can scroll through search suggestions. Clearing the field dismisses stale results, and backspace removes a whole emoji.
- Fixed an error when opening an empty photo album and improved narrow layouts for reading settings, collections, playlists, live TV, administration and offline deletion messages.

## Update notes

- This is a prerelease. The separate Steam Deck test bundle requires Steam Input keyboard mapping.

# JMS 0.12.1-jms.70

## Added

- Choose Rewatch on a series or season page. After you finish episode 1 again, episode 2 appears in Next Up while your original watched history stays intact.
- Open the guide from More or Settings. In controller mode, scan a QR code to report an issue from your phone.

## Changed

- Home, details, settings and playback controls share a new design. Adjust subtitle timing in portrait mode on your phone, or navigate with a keyboard or controller on desktop and handheld devices.
- JMS tries to sign you in to verified Seerr services at login and checks your session when restarting or switching accounts. You can still open your library when Seerr is offline.

## Fixed

- Playing an individual episode or a shuffled selection from the library preserves an active rewatch.

## Update notes

- Rewatch progress is local to each device, server and account. You may need to sign in to Seerr manually when automatic verification is unavailable.
- This is a prerelease. The separate Steam Deck test bundle requires Steam Input keyboard mapping. Playback and controls on physical Steam Deck hardware still need verification.

# JMS 0.12.1-jms.69

## Changed

- The home screen features full-width artwork with direct access to resume playback and title details. Search, media rows and settings adapt to the screen width.
- Swipe between featured titles on phones and tablets. On desktop, use a mouse or keyboard and return from the sidebar to the selected card.
- Handheld mode focuses the play action first. In Steam Input, map L1 and R1 to Page Up and Page Down to switch featured titles. Map A to Enter and B to Escape.

## Fixed

- Search keeps keyboard focus and the first tap works after switching from a controller to touch. Audio and subtitle lists open at the current selection.

## Update notes

- Existing interface and banner preferences are preserved. To use the new featured artwork, turn off the classic interface and select the carousel.
- This is a prerelease. The separate Steam Deck test bundle requires Steam Input keyboard mapping. Playback and controls on physical Steam Deck hardware still need verification.

# JMS 0.12.1-jms.68

## Changed

- The Web home screen highlights featured artwork with direct access to resume playback and title details. Search, media rows and settings adapt to the window width.
- Mobile browsers start with touch controls. The installed web app allows both portrait and landscape orientation.

## Fixed

- Corrected the separator in featured title information, focus loss during search and scroll jumps when returning to a list.
- Browsers without document fullscreen support keep inline playback controls and hide the unavailable fullscreen button.

## Update notes

- This update is for Web only. Existing classic interface and banner preferences are preserved.

# JMS 0.12.1-jms.67

## Fixed

- Windows now shares one Jellyfin connection for library updates and remote control. This prevents play, pause, and seek commands from intermittently reaching the wrong connection.
- On narrow screens, the remote control panel keeps command feedback visible after each action.

## Known issues

- This is a Windows prerelease. Physical phone-to-Windows remote control testing is still pending.

# JMS 0.12.1-jms.66

## Added

- Remember primary and secondary subtitle timing independently. JMS restores the saved offset when the same account plays the same edition and subtitle track again.
- Open Watch Together from the expanded TV navigation bar with a remote. Focus returns to the entry when you go back.

## Changed

- Refreshing My Requests in Seerr keeps resolved titles and only looks up new or previously failed items. Each account and language has its own titles.
- The Linux update page identifies the configured Flatpak source, links to GitHub prereleases and explains how to choose a signed installer.

## Fixed

- Offline downloads show as queued immediately and can be cancelled before the transfer starts. Selecting the same download again reuses the queued task.

## Known issues

- This is a prerelease. Physical TV remotes, offline downloads and playback on devices, and in-place desktop upgrades still need device testing.

# JMS 0.12.1-jms.65

## Changed

- Failed offline downloads can be retried, and finished tasks leave the sidebar download count.

## Fixed

- Restarting JMS preserves partial files for paused downloads. Download setup and desktop worker logs omit authenticated URLs.
- Stopping a video preserves its position before the player resets. Cancelling while a video is opening prevents the pending load from starting playback later.
- Joining Watch Together from Home can open the room video after clock synchronization recovers. Room guidance now reflects the account's permission to create rooms.

## Known issues

- This is a Linux prerelease. Cross-account synchronized playback on physical devices still needs verification.

# JMS 0.12.1-jms.64

## Changed

- Home keeps playback actions easy to tap, and media details use a shorter header when backdrop artwork is missing. Settings, library and sign-in controls adapt to narrow screens and larger system text.
- Downloaded episode rows keep episode numbers and download controls visible at larger text sizes. Chapter and playback controls fit in landscape, and MPV's single and dual plain-text subtitle overlays clear the playback toolbar.

## Fixed

- Opening downloaded series details while offline could leave the loading indicator onscreen. Seasons and episodes now follow their numeric order, and offline playback continues through completed downloads in that order.
- The Windows installer's file properties now show the application's numeric version.

## Known issues

- This is a prerelease. In-place upgrades and airplane-mode playback on a physical Android device still need verification.

# JMS 0.12.1-jms.63

## Changed

- Integrated Fladder 0.12.1 translations and MPV looping updates.

## Fixed

- Play downloaded files directly when offline. If a Jellyfin request fails and finds a local copy, the player opens it without asking the server to start a stream.
- Offline TV playback chooses downloaded episodes and skips pending or deleted files. Switching to an unavailable video clears the buffering state.
- Android's native player opens downloaded videos and external subtitles whose filenames include characters such as `#` and `%`.

## Known issues

- Windows users can download the installer from the release page if the in-app update check fails.
- This is a prerelease. Playback in airplane mode and upgrades on physical Android devices still need device testing.

# JMS 0.12.0-jms.62

## Fixed

- Fixed media details such as series and episodes showing a gray screen with only the toolbar.
- Movies without subtitles now show available versions and audio tracks.
- Fixed a blank General pane when opening desktop settings without specifying a tab.

## Known issues

- This is a prerelease. Upgrades on physical devices, notification permissions, biometric unlock, and Quick Connect still need device testing.

# JMS 0.12.0-jms.61

## Added

- Home now features one title at a time with a play or resume action. Enable the classic interface in the theme settings to switch back.

## Changed

- Search suggestions use more screen space on phones and show the title, media type and year. Library search, filters and scanning are within reach on the mobile toolbar.
- Media details show the selected version, audio and subtitles. These controls wrap at larger text sizes. Desktop settings identify the active category, and mobile settings keep the title and back button visible while scrolling.

## Fixed

- Pressing Enter on a highlighted search suggestion opens the title. The Home detail and play actions can be reached separately with a keyboard or screen reader.
- Player settings open while account preferences are loading. Series with no production year no longer show a null value.

## Known issues

- This is a prerelease. The interface has been exercised in Flutter tests. Physical-device use, in-place upgrades and search latency on a live server still need verification.

# JMS 0.12.0-jms.60

## Added

- Pin a saved library filter to Home. Each row previews up to 12 items and opens the complete list when selected.

## Changed

- Integrate the Fladder 0.12.0 upstream baseline and Flutter 3.50.0.
- Load favourites by media type and include favourites from libraries hidden in Home's latest-items section.
- Page global search and favourites results. Load the selected library when switching libraries.

## Fixed

- Replay offline viewing data only to its original account and server. An older acknowledgement cannot overwrite a newer local update.
- Preserve paused download data across restarts. Queue media before fetching optional thumbnails and store same-named subtitle tracks separately.
- Wait for a timeline seek to finish before resuming, and discard stale callbacks after leaving playback or a room.

## Known issues

- This is a prerelease. Physical-device resume, in-place upgrades and cross-device playback still need acceptance testing. Older offline records without a verified source remain pending.


# JMS 0.11.1-jms.59

## Fixed

- Revoke stale remote control immediately when receiving is disabled or disconnected, preventing unfinished player operations from updating newer state.
- Reject new commands as temporarily unavailable after re-enabling receiving until an outstanding player operation settles, then restore availability.

## Known issues

- This is a test release; physical Android, Windows, Linux, Steam Deck, Tesla, real Jellyfin and previous-version upgrade acceptance remain incomplete.
- Automated tests do not establish physical playback, GPU, audio, Flatpak Portal or cross-device acceptance.

# JMS 0.11.1-jms.58

## Added

- Add same-account JMS device control from a phone, including device selection, play, pause, seeking and primary subtitles.
- Receiving is off by default and requires explicit opt-in; closing the panel preserves the current opt-in, while restarting the application turns it off.

## Changed

- Bind remote commands to the device, item, media source and playback occurrence, rejecting expired, duplicate, foreign-account and stale-device input.
- Distinguish sent commands from receiver confirmation, keeping timed-out results unknown without automatically replaying a possibly completed action.

## Fixed

- Prevent old asynchronous operations and progress reports from overwriting new state after account changes, replacement playback, stopping or disabling receiving.

## Known issues

- Remote control acceptance on real Jellyfin, a physical phone and a Tesla browser remains incomplete; two-browser verification is not vehicle acceptance.
- Both clients need a JMS build supporting this remote protocol; only already-playing video and primary subtitles are controlled, and the receiver should remain open and active in the foreground.
- Existing Web ASS, SSA, bitmap, burned-in and HLS subtitle limitations still apply, while native playback retains its existing subtitle path; remote control adds no format support, background service or ability to wake a suspended app or browser.
- Physical Android, Windows, Linux and Steam Deck remote control, GPU, audio and real-media acceptance remain incomplete; Flatpak Portal, previous-version upgrades and physical cross-device SyncPlay require separate acceptance.

## Update notes

- The original .58 release updated Web only, without Android, Windows or Linux packages; native catch-up preparation on 2026-11-03 keeps 0.11.1-jms.58+67, does not redeploy Web, and has not published native candidates.
- The Android candidate is planned as a test-key prerelease and cannot serve as an upgrade signed with the existing production key; Windows Setup remains unsigned; the Linux candidate is planned as a signed TEST with the formal Flatpak origin and automatic-update feed unchanged, subject to actual signing and publication records.
- Receiving pauses during SyncPlay so room synchronization and remote control remain separate; account settings and existing subtitle fixes are preserved.

# JMS 0.11.1-jms.57

## Fixed

- Keep a failed Web subtitle selection distinct from Off, confirm the applied selection at playback startup, and allow another selection after a failure.
- Bind video and subtitles to the same media source identifier and stream index to avoid selecting the wrong subtitle when multiple sources arrive in a different order.
- Confirm a replacement Web subtitle has loaded before removing the previous track, preserve the current subtitle on failure, and guard repeated input, dismissed menus, and stale playback sessions.

## Known issues

- Tesla vehicle and real two-device SyncPlay acceptance remain incomplete; the original Traditional and Simplified Chinese mismatch has not been confirmed on the vehicle.
- Web text subtitles support SRT and VTT; ASS, SSA, bitmap, burned-in subtitle and HLS limitations remain, while native ASS and SSA paths are unchanged.

## Update notes

- This version updates the Web application and does not include Android, Windows, or Linux installation packages.
- SyncPlay retains room synchronization and reload guards without independently changing the group stream after a subtitle selection failure.

# JMS 0.11.1-jms.56

## Fixed

- Fixes SyncPlay waiting loops after subtitle changes when temporary renderer idle is mistaken for insufficient buffering, while preserving real cache-wait and stale-event protection.
- Touch player backgrounds toggle the controls, which hide after ten idle seconds; held interactions and open menus keep controls available.
- Failed home refreshes preserve existing content and allow retry, while stale responses cannot overwrite newer state.
- Fixes animation and focus-resource cleanup after horizontal scrolling is cancelled or its page closes.

## Known issues

- Physical native decoding, live two-client Jellyfin, Steam Deck and Flatpak Portal acceptance remain incomplete.
- Android stable releases remain subject to version-specific device and signing acceptance.

## Update notes

- The Windows installer is unsigned; Linux test packages do not change the production Flatpak update origin.
- SyncPlay continues to coordinate manual chapter and segment seeks through the room, with per-device automatic skipping disabled during group playback.

# JMS 0.11.1-jms.55

## Fixed

- Touch player backgrounds toggle the controls, which hide after ten idle seconds even when paused; held interactions and open menus keep controls available.
- Failed home refreshes preserve existing content and allow another attempt, while stale responses cannot overwrite state after navigation or a newer refresh.
- Fixes animation exceptions after horizontal scrolling is cancelled or its page closes, and cleans up focus resources owned by the list.

## Known issues

- Older Android installations that include test releases may still be unable to retrieve updates because historical releases have incomplete update metadata.
- Linux Portal upgrades, physical Steam Deck operation and touch on physical devices still require validation in the corresponding environments.
- SyncPlay continues to coordinate manual chapter and segment seeks through the room, with per-device automatic skipping disabled during group playback.

## Update notes

- This candidate preserves historical releases and the existing signed Linux update origin, without automatically changing the production origin.

# JMS 0.11.1-jms.54

## Added
- Adds Previous Chapter and Next Chapter controls using video chapter metadata, with Steam Deck navigation hints.
- Adds separate Off, Prompt only and Auto skip choices for opening and ending segments; prompts are the default and require explicit server start and end markers.
- Uses one JMS launcher on Linux and Steam Deck, with automatic interface selection and manual Desktop or Handheld preferences.

## Fixed
- Keeps mobile Web controls available during touch interaction, menus and fullscreen transitions.
- Prevents repeated automatic skips after manual replay, duplicate playback events or mode changes, and keeps prompts from stealing focus.

## Known issues
- SyncPlay uses manual chapter and segment seeks coordinated by the room; automatic skipping is disabled for individual participants.
- Servers without reliable media-segment markers do not show opening or ending prompts; ordinary video chapters remain available.
- Recovery after a denied SyncPlay media request remains a known limitation.
- Physical Steam Deck Gaming Mode detection and KDE or Steam menu-cache behavior after upgrading an older version still require device validation.

## Update notes
- Hides the legacy Steam Deck launcher while preserving existing Steam shortcuts and --handheld activation; user-created shortcuts are not deleted.
- Linux and Steam Deck retain the existing signed Flatpak update origin, with installation confirmed by the system.

# JMS 0.11.1-jms.53

## Fixed
- Retries one failed early renderer initialization when playback is explicitly requested; concurrent requests share that retry and user stop prevents stale playback.
- Records fixed, redacted startup failure phases and keeps the first failure class distinct from a retry failure.

## Known issues
- Physical Steam Deck playback and GPU combinations still need device validation. This candidate is not a stable release.

# JMS 0.11.1-jms.52

## Windows
- Adds an explicit, validated isolated profile directory for diagnostic startup of the normal Windows binary. Ordinary startup keeps the existing installation and profile behavior.
- Keeps settings, accounts, databases and caches inside that directory; isolated startup blocks native Seerr persistence and system integrations, and cannot launch a new process with the normal profile.

# JMS 0.11.1-jms.51

## Fixed
- Keeps a successfully opened Flatpak Portal monitor waiting for meaningful update or current-state evidence when no notification has arrived.
- Shows an error and keeps retry available after an actual Portal opening failure, without treating an unreported state as up to date.

## Known issues
- Physical Steam Deck devices, SteamOS Gaming Mode and real hardware combinations still require validation.

## Update notes
- Linux and Steam Deck continue using the signed Flatpak update origin, with installation confirmed by the system.

# JMS 0.11.1-jms.50

## Fixed
- Waits for the latest renderer initialization and prevents stale loads or routes from replacing newer requests.
- Shares pending native stop operations while preserving cancellation and sleep timer intent.
- Keeps unattributed native messages as diagnostic context instead of treating them as confirmed current-playback failures.

## Known issues
- SteamOS, physical controllers and GPU network playback still require device validation.
- Cross-device synchronization and all hardware combinations have not been fully verified.

## Update notes
- Linux and Steam Deck share the signed update origin, with installation still confirmed by the system.

# JMS 0.11.1-jms.49

## Added
- Adds Flatpak Portal update checks, installation confirmation and progress, with automatic checks following the saved preference.
- Linux and Steam Deck share the app ID and stable branch while retaining desktop and handheld launchers.
- Keeps playback active after installation and offers reopening after playback ends; updates that add permissions use the system software center.

## Fixed
- Preserves explicit leave intent during reconnection and releases local playback while room departure is awaiting confirmation.
- Preserves the latest player loading state and performs at most one initial room-position correction to avoid repeated seeks.

## Known issues
- Cross-device synchronization, physical Steam Deck, SteamOS Gaming Mode and native analog input have not been fully verified.
- The existing Windows HDR10-to-SDR correction remains, while other HDR formats and all display hardware combinations have not been fully verified.

## Update notes
- Flatpak updates require the configured signed JMS origin; existing standalone installations must first confirm their origin and public-key trust.

# JMS 0.11.1-jms.47

## Added
- Open Watch Together from the home screen or side navigation without first playing an arbitrary video.
- Added directional controller navigation, visible focus and handheld layouts while retaining keyboard, mouse and touch input.

## Changed
- Windows mouse-wheel input accumulates into short continuous scrolling animations and responds immediately to direction changes.
- Watch Together adjusts prebuffering and recovery using actual media buffers, with clear synchronization state while a slow participant catches up.
- Windows uses an installer, Android retains the established production package signature, Arch-based Linux uses a native package, and Steam Deck uses a user-scoped Flatpak installation entry.

## Fixed
- Failed or missing movie details now offer retry and back instead of a blank page; retry waits for the bounded connection check.
- When Linux cannot read system network status, use a bounded server reachability check instead of forcing media detail requests into offline caches.
- Corrected HDR10-to-SDR conversion in the Windows software renderer without applying another conversion to SDR or inapplicable media.

## Known issues
- Controllers on Linux and Steam Deck currently require Steam Input keyboard mappings for directions, confirm and back; native analog axes are not implemented.
- Some account and server combinations may still be unable to find a Watch Together room; network conditions, transcoding and device performance affect cross-device synchronization, and not every scenario has been accepted.
- The Windows installer still has no publisher code signature; other HDR formats, physical Steam Deck hardware and all hardware combinations have not been fully verified.

## Update notes
- Older clients with test releases enabled may encounter incomplete update data; turn that option off temporarily or download the production installer once from the relevant platform release page.
- The production Android package differs from the previous .dev test app; update with the installer for the relevant platform to retain existing accounts and settings.
- On Steam Deck, open the Flatpak installer in a supporting software center in Desktop Mode; disabling SteamOS read-only protection is unnecessary, and a standalone bundle does not imply a configured automatic-update repository.

# JMS 0.11.1-jms.45

## Added
- Watch together with separate accounts on the same Jellyfin server. Create a room in the video player or enter its six-digit code to synchronize playback, pause and seeking.
- View participants and connection status, coordinate buffering, reconnect to confirm room state, and leave a room.

## Changed
- Watch Together uses normal playback speed and the Jellyfin room queue. Each participant can choose their own audio track, subtitles and volume.
- Switching accounts or servers ends the previous synchronization connection so stale commands cannot affect playback under the new account.

## Fixed
- Improved Watch Together connection compatibility with Jellyfin servers that do not enable legacy authentication.

## Known issues
- Watch Together requires separate accounts on the same Jellyfin server, access to the video and SyncPlay permission. Cross-server rooms, anonymous viewers, offline videos, music, live TV, Android TV and the manually selected Native player are not supported.
- Synchronization depends on network latency, transcoding and device performance. The Windows app and installer do not yet have a publisher code signature.

## Update notes
- The six-digit code locates a Jellyfin room; it is not a password or private-room protection. Other authorized clients on the server may still list the room. Each participant streams directly from Jellyfin without sharing login credentials.
- Open an online video before selecting Watch Together in the player. Closing the room dialog keeps the connection; select Leave room or close the player to leave.
- Prerelease updates are available for Android, Windows x64 and EndeavourOS/Arch x86_64. Upgrade over the existing installation to retain accounts and settings. After the private Web app updates, use a normal refresh to load the new version.

# JMS 0.11.1-jms.44

## Changed
- The Traditional Chinese interface now uses bundled Noto Sans TC with consistent heading, body and button weights across platforms.
- Refined line height and letter spacing make Chinese and English content easier to scan while preserving system text scaling.

## Fixed
- Details and playback screens retain the current language's typeface when colors are derived from movie or music artwork.

## Known issues
- The Windows app and installer do not yet have a publisher code signature.

## Update notes
- Fonts are included with the app and require no separate installation or online download. These changes apply to the interface; subtitles continue to use their existing settings.
- Prerelease updates are available for Android, Windows x64 and EndeavourOS/Arch x86_64. Upgrade over the existing installation to retain accounts and settings. After the server updates the Web app, use a normal refresh to load the new version.

# JMS 0.11.1-jms.43

## Added
- Enter subtitle offsets directly in seconds during playback, with two decimal places such as `0.01` or `-0.05` seconds.
- Adjust subtitle timing with a slider and apply it when released. Primary and supported secondary subtitles can be adjusted separately, from −60 to +60 seconds.

## Changed
- Subtitle offsets and adjustment buttons now use seconds. Move subtitles earlier or later in 0.01-second steps, or reset the offset to zero.

## Fixed
- Typing an offset or using the slider with a keyboard no longer triggers playback, seeking, volume or screenshot shortcuts.
- Failed offset changes restore the last confirmed display value. Switching media or making a subtitle track unavailable clears unapplied input and slider previews.
- On mobile, the subtitle timing panel stays above the keyboard and supports scrolling.

## Known issues
- Subtitle timing controls require MPV. Android TV and the manually selected Native player are not yet supported. Android and Web support primary subtitle timing only.
- ASS/SSA subtitles with effects and bitmap subtitles use native single-subtitle mode. The Web app supports text subtitles that it can load; subtitles burned into the video cannot be adjusted.
- The Windows app and installer do not yet have a publisher code signature.

## Update notes
- Prerelease updates are available for Android, Windows x64 and EndeavourOS/Arch x86_64. Upgrade over the existing installation to retain accounts and settings.
- After the server updates the Web app, use a normal refresh to load the new version.

# JMS 0.11.1-jms.42

## Added
- Open the subtitle timing panel during playback to move subtitles earlier or later in 100 ms steps, within a range of ±60 seconds. Offsets can be reset to zero and reset automatically when switching media.
- Native MPV can display two text subtitle tracks at once, with the secondary subtitles shown in a smaller font below the primary subtitles. Players with the required support can adjust the timing of each track independently.
- Discord playback presence on Linux supports sharing public cover artwork. Sharing playback status, media titles and cover artwork each requires separate consent.

## Changed
- The Web app uses the service configuration supplied by the website deployment. Server URL input, server discovery and the website entry configuration editor are hidden. Username/password login and Quick Connect remain available.
- If the website's service configuration is temporarily unavailable, the app shows a retry prompt and retains existing accounts and settings.

## Fixed
- Fixed loading of SRT text subtitles in the Web app, with primary subtitle timing adjustments applied immediately during playback.

## Known issues
- Subtitle timing controls require the MPV player option. Android TV and the manually selected Native player are not yet supported. The bundled MPV backend on Android supports primary subtitle timing only.
- ASS/SSA subtitles with effects and bitmap subtitles use native single-subtitle mode. The Web app supports text subtitles that it can load; subtitles burned into the video cannot be adjusted.
- The Windows app and installer do not yet have a publisher code signature.

## Update notes
- Prerelease updates are available for Android, Windows x64 and EndeavourOS/Arch x86_64. Keep existing accounts and settings; do not uninstall the app or clear its data.
- After the server updates the Web app, use a normal refresh to load the new version.
- Discord sharing is off by default. Media titles and cover artwork are not shared without separate consent.
