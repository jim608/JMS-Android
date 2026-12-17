import 'package:material_ui/material_ui.dart';

import 'package:jms/util/adaptive_layout/adaptive_layout.dart';

enum GuideInput { touch, mouse, handheld, television }

String guideTitle(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh' ? '使用教學' : 'How to use JMS';

Future<void> showJmsGuide(BuildContext context) {
  final layout = AdaptiveLayout.of(context);
  final input = switch (layout.viewSize) {
    ViewSize.television => GuideInput.television,
    _ when layout.controllerMode || layout.inputDevice == InputDevice.dPad => GuideInput.handheld,
    _ when layout.inputDevice == InputDevice.touch => GuideInput.touch,
    _ => GuideInput.mouse,
  };
  return showDialog<void>(
    context: context,
    builder: (_) => JmsGuide(input: input),
  );
}

class JmsGuide extends StatelessWidget {
  const JmsGuide({required this.input, super.key});
  final GuideInput input;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    String t(String chinese, String english) => zh ? chinese : english;
    final tv = input == GuideInput.television;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final topics = <(IconData, String, List<String>)>[
      (
        switch (input) {
          GuideInput.television => Icons.tv_rounded,
          GuideInput.handheld => Icons.sports_esports_outlined,
          GuideInput.touch => Icons.touch_app_outlined,
          GuideInput.mouse => Icons.mouse_outlined,
        },
        t('找片與操作', 'Browse and navigate'),
        [
          switch (input) {
            GuideInput.television => t(
              '用遙控器左右切換頂部分頁，向下移到影片。按確定開啟，返回首頁後再按返回可選擇是否離開。',
              'Move left or right across the top tabs and down to a title. Press OK to open it. Back on Home asks before exiting.',
            ),
            GuideInput.handheld => t(
              '使用方向鍵移動，A 確認，長按 A 開啟海報選項，B 返回。在首頁推薦影片上按 L1 或 R1 切換。按 View 查看完整按鍵說明。',
              'Move with the D-pad. Press A to select, hold A for poster options, or press B to go back. Use L1 and R1 on featured titles. Press View for the full button guide.',
            ),
            GuideInput.touch => t(
              '左右滑動首頁的影片列，點海報開啟詳情。點放大鏡搜尋片名。',
              'Swipe across a row, tap a poster for details, or tap the magnifying glass to search.',
            ),
            GuideInput.mouse => t(
              '點海報開啟詳情，使用放大鏡搜尋。用 Tab 移動焦點，按 Enter 確認。',
              'Click a poster for details or the magnifying glass to search. Use Tab to move focus and Enter to select.',
            ),
          },
          t(
            '「繼續觀看」會列出沒看完的影片。「接著看」會列出下一集。',
            'Continue Watching lists unfinished videos. Next Up lists upcoming episodes.',
          ),
        ],
      ),
      (
        Icons.play_circle_outline,
        t('播放與跳轉', 'Playback and seeking'),
        [
          switch (input) {
            GuideInput.television => t(
              '按確定顯示控制列。向下移到時間軸，左右預覽位置，按確定跳轉或按返回取消。',
              'Press OK for controls. Move down to the timeline, left or right to preview, then OK to seek or Back to cancel.',
            ),
            GuideInput.handheld => t(
              '用方向鍵選擇暫停或快轉，按 A 執行。按 B 收起選單。',
              'Use the D-pad to select pause or skip and press A. Press B to dismiss a menu.',
            ),
            GuideInput.touch => t(
              '輕點影片顯示控制列，雙擊畫面左右兩側可快退或快轉。拖曳時間軸可跳到指定位置。',
              'Tap to show controls. Double-tap the left or right side to seek, or drag the timeline to a specific position.',
            ),
            GuideInput.mouse => t(
              '移動滑鼠顯示控制列。拖曳進度條跳轉，雙擊影片切換全螢幕。',
              'Move the pointer to reveal controls. Drag the timeline to seek or double-click the video to toggle full screen.',
            ),
          },
          t('開啟播放資訊可確認是直接播放或伺服器轉碼。', 'Open playback information to check whether the server is transcoding the video.'),
        ],
      ),
      (
        Icons.subtitles_outlined,
        t('音軌、字幕與時間偏移', 'Audio, subtitles and timing'),
        [
          t(
            '開啟播放控制列，選「音軌」換語言，或選「字幕」切換字幕及關閉顯示。',
            'Open playback controls. Use Audio to change languages or Subtitles to switch tracks or turn captions off.',
          ),
          t(
            '字幕太早出現時，增加字幕偏移。太晚時，減少偏移。設回 0 秒可還原。可用選項依播放器與字幕格式而定。',
            'If subtitles appear early, increase the offset. If late, decrease it. Reset to 0 to undo. Availability depends on the player and track.',
          ),
        ],
      ),
      (
        Icons.replay_rounded,
        t('重看影集', 'Rewatch a series'),
        [
          t(
            '在影集或季的詳情頁選擇「重新觀看」。重播看完的一季時，也可以在提示中選擇本季、整部或只播放這一集。',
            'Choose Rewatch on a series or season page. When prompted on a completed season, choose this season, the entire series, or just one episode.',
          ),
          t(
            '看完第 1 集後，第 2 集會出現在「接著看」。可在詳情頁結束重看。重看進度只保存在這台裝置上，原本已看紀錄會保留。',
            'After episode 1, episode 2 appears in Next Up. End the rewatch from details. Progress stays on this device and your original watched status is kept.',
          ),
        ],
      ),
      (
        Icons.group_outlined,
        t('一起看', 'Watch together'),
        [
          t(
            '每人用自己的帳號登入同一台 Jellyfin。請有權限的朋友從支援同步播放的播放器建立房間。',
            'Each viewer signs in to the same Jellyfin server with their own account. A friend with permission can create a room in a supported player.',
          ),
          tv
              ? t(
                  '在首頁的「更多」選擇「一起看」，輸入 6 位房間碼。部分原生播放器不支援同步。',
                  'Open More on Home, choose Watch together and enter the six-digit room code. Some native players do not support sync.',
                )
              : t(
                  '開啟「一起看」並輸入 6 位房間碼。請使用支援同步的內建播放器和線上影片。',
                  'Open Watch together and enter the six-digit room code. Use an online video with a supported built-in player.',
                ),
        ],
      ),
      (
        Icons.video_library_outlined,
        t('用 Seerr 點片', 'Request titles with Seerr'),
        [
          t(
            '登入 JMS 時會自動連線到已綁定的 Seerr。開啟「點片」就能搜尋，通常不必再輸入密碼。',
            'When you sign in to JMS, it connects to your linked Seerr account. Open Requests to search without signing in again.',
          ),
          t(
            '如果登入已過期且無法自動恢復，請先核對伺服器，再依提示重新驗證。',
            'If your session expires and cannot be restored, check the server details before signing in again.',
          ),
          t(
            '搜尋片名，確認年份和需要的季數後送出。申請獲准後仍需等待影片加入媒體庫。',
            'Search by title, confirm the year and seasons, then submit. After approval the title still needs to be added to your library.',
          ),
        ],
      ),
    ];

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: tv ? 760 : 570, maxHeight: tv ? 650 : 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 14, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      guideTitle(context),
                      style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  CloseButton(onPressed: () => Navigator.of(context).pop()),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                primary: false,
                padding: const EdgeInsets.only(bottom: 14),
                children: [
                  for (final (index, topic) in topics.indexed)
                    ExpansionTile(
                      key: PageStorageKey('jms-guide-$index'),
                      initiallyExpanded: index == 0,
                      leading: Icon(topic.$1),
                      tilePadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                      title: Text(topic.$2, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      iconColor: scheme.onSecondaryContainer,
                      backgroundColor: scheme.surfaceContainerHigh,
                      shape: const Border(),
                      childrenPadding: const EdgeInsetsDirectional.fromSTEB(18, 0, 18, 8),
                      children: [
                        for (final (step, line) in topic.$3.indexed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  radius: 12,
                                  backgroundColor: scheme.secondaryContainer,
                                  child: Text(
                                    '${step + 1}',
                                    style: TextStyle(color: scheme.onSecondaryContainer, fontSize: 13),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(child: Text(line, style: theme.textTheme.bodyLarge?.copyWith(height: 1.55))),
                              ],
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
