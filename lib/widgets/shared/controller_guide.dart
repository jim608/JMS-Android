import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Open from the focused route (the global shortcuts live above Navigator).
void showControllerGuide() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null || !context.mounted || Navigator.maybeOf(context) == null) return;
  showDialog<void>(context: context, builder: (_) => const ControllerGuide());
}

class ControllerGuide extends StatelessWidget {
  const ControllerGuide({super.key});

  @override
  Widget build(BuildContext context) {
    String label(String zh, String en) => Localizations.localeOf(context).languageCode == 'zh' ? zh : en;
    void close() => Navigator.of(context).pop();
    final hints = [
      ('✚', label('移動焦點。影片播放中可喚出控制列。', 'Move focus or reveal playback controls.')),
      ('A', label('開啟項目或執行選取的動作。', 'Open an item or activate the selected control.')),
      (label('長按 A', 'Hold A'), label('在支援的海報上開啟更多選項。', 'Open more options on supported posters.')),
      ('B', label('返回。播放時先收起控制列，再按一次離開。', 'Go back. During playback, hide controls first, then exit.')),
      ('L1 / R1', label('在首頁推薦區切換上一部或下一部。', 'Browse previous or next titles on the featured carousel.')),
      ('← / →', label('在時間軸上預覽位置，放開即跳轉。', 'On the timeline, preview a position and release to seek.')),
      ('View', label('開啟或關閉這份按鍵說明。', 'Open or close this guide.')),
    ];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.gameButtonSelect, includeRepeats: false): close,
        const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): close,
      },
      child: AlertDialog(
        title: Text(label('手把按鍵', 'Controller buttons')),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (button, action) in hints)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SizedBox(width: 84, child: Text(button, style: Theme.of(context).textTheme.titleSmall)),
                    Expanded(child: Text(action)),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: close,
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
  }
}
