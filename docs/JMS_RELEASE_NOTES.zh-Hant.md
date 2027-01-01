# JMS 0.12.1-jms.88

## 繁體中文 / Traditional Chinese

### 調整

- 寬螢幕首頁的「繼續觀看」、「即將播放」與各媒體庫的新增影片使用一致的卡片尺寸。輪播片名與橫向小視窗的長標題會依可用空間換行。
- 從「影集」等分類進入媒體庫時，頁面標題與搜尋提示會保留所選分類。減少動畫模式會直接顯示調整後的版面。
- 大型字幕與觀看紀錄改在背景處理，減少切換畫面時的等待。

### 修正

- Steam Deck 與手把模式會在跳過片頭提示出現時選取按鈕，按 A 即可跳過。修正長按重複觸發，以及下一集、字幕同步和直播節目表的焦點與返回操作。
- Windows 更新安裝時會要求對應的舊版視窗正常關閉。調整播放畫面兩側的環境光取樣，減少閃動，並讓桌面與網頁播放控制列的遮罩延伸到視窗底部。
- 修正橫向瀏覽時末列片名遭搜尋列遮住、鍵盤擋住輸入欄位，以及音樂曲目排序後播放錯誤項目的問題。

### 更新注意事項

- Android ARM64 預發行版的版本碼為 2099，可從 .87 直接更新。

## English

### Changed

- Continue Watching, Up Next and recently added videos now use consistent card sizes on wide screens. Carousel titles and long titles in short landscape windows wrap to fit.
- Opening a category such as Series keeps the category name in the page title and search prompt. Reduced motion applies layout changes immediately.
- Large subtitle tracks and viewing histories are processed in the background to keep navigation responsive.

### Fixed

- On Steam Deck and in controller mode, press A when Skip Intro appears. Fixed repeated actions on held buttons and focus or back navigation in Up Next, subtitle sync and the live TV guide.
- Windows Setup asks the matching JMS window to close. Adjusted ambient light sampling to reduce flicker at the sides of the video on Windows. The desktop and web playback overlay now extends to the bottom edge.
- Kept the last row of titles clear of the search bar in landscape and input fields accessible above the keyboard. Selecting a song after sorting plays the displayed track.

### Update notes

- The Android ARM64 prerelease uses version code 2099 and updates .87 in place.
