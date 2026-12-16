# JMS 0.12.1-jms.76

## 繁體中文 / Traditional Chinese

### 新增

- 在電影或單集詳情選擇「在其他裝置播放」，即可指定同帳號的裝置開始播放或續播，再用手機暫停、繼續或跳轉。若對方正在播放影片，會先請你確認是否換片。
- 在首頁「一起看」選片建房，或從電影、單集詳情直接建房。加入時可從清單挑選房間，也可輸入六位房號。
- 房主可在播放中換片或切到下一集。房間面板會顯示本機相對於房間的播放時間差，播放時會自動校正偏差。

### 更新注意事項

- 請將兩端的 JMS 都更新到各自最新的預發行版。在接收端開啟「遠端遙控」中的「接受此帳號的遙控」，並讓 JMS 留在前景。
- 同步觀影需要同一台 Jellyfin 伺服器的房間及影片播放權限。使用「一起看」時，遠端遙控會暫停。

## English

### Added

- Choose “Play on another device” on a movie or episode page to start or resume playback on a device signed in to your account. Use your phone to pause, resume or seek. JMS asks before replacing a video already playing there.
- Start a SyncPlay room from Home or a movie or episode page. Pick a room from the list or enter its six-digit code to join.
- Hosts can switch titles or play the next episode together. The room panel shows how far ahead or behind you are, and JMS corrects drift during playback.

### Update notes

- Update both devices to their latest JMS prereleases. On the receiving device, enable “Allow this account to control this device” in Remote Control and keep JMS in the foreground.
- SyncPlay requires access to the room and the video on the same Jellyfin server. Remote control pauses while you are in a room.
