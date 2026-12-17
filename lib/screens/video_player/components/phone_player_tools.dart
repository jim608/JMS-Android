import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/phone_player_preferences.dart';

String _t(BuildContext c, String zh, String en) => Localizations.localeOf(c).languageCode == 'zh' ? zh : en;

class PhonePlayerTools extends ConsumerWidget {
  const PhonePlayerTools({super.key, this.settingsOnly = false});
  final bool settingsOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = _t(context, '滑動手勢與單手操作', 'Swipes and one-handed controls');
    final zoomLabels = [
      _t(context, '自動', 'Automatic'),
      _t(context, '原始比例', 'Original'),
      _t(context, '滿版', 'Fill'),
      _t(context, '電影模式', 'Cinema'),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!settingsOnly) ...[
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: Text(_t(context, '鎖定畫面', 'Lock controls')),
            onTap: () {
              ref.read(phoneLockedProvider.notifier).state = true;
              Navigator.of(context).pop();
            },
          ),
          ListTile(
            leading: const Icon(Icons.aspect_ratio),
            title: Text(_t(context, '畫面縮放', 'Zoom')),
            trailing: Text(zoomLabels[ref.watch(phoneZoomProvider).index]),
            onTap: () async {
              final playback = ref.read(playBackModel);
              final owner = ref.read(phonePlayerPreferencesProvider.notifier);
              final id = playback?.item.id;
              final current = ref.read(phoneZoomProvider);
              final mode = await showDialog<PhoneZoom>(
                context: context,
                builder: (c) => SimpleDialog(
                  title: Text(_t(c, '這部影片的畫面縮放', 'Zoom for this video')),
                  children: [
                    for (final option in PhoneZoom.values)
                      ListTile(
                        title: Text(zoomLabels[option.index]),
                        subtitle: option == PhoneZoom.cinema
                            ? Text(_t(c, '放大有黑邊的電影，畫面兩側可能會裁切', 'Zoom into letterboxed video. Sides may be cropped.'))
                            : null,
                        trailing: option == current ? const Icon(Icons.check) : null,
                        onTap: () => Navigator.pop(c, option),
                      ),
                  ],
                ),
              );
              if (mode != null &&
                  context.mounted &&
                  identical(ref.read(playBackModel), playback) &&
                  identical(ref.read(phonePlayerPreferencesProvider.notifier), owner)) {
                await ref.read(phonePlayerPreferencesProvider.notifier).setZoom(id, mode);
              }
            },
          ),
        ],
        ListTile(
          leading: const Icon(Icons.swipe_vertical),
          title: Text(title),
          onTap: () {
            final initial = ref.read(phonePlayerPreferencesProvider);
            double sensitivity = initial.sensitivity, area = initial.area;
            PhoneHand hand = initial.hand;
            showDialog<void>(
              context: context,
              builder: (c) => StatefulBuilder(
                builder: (c, change) => AlertDialog(
                  title: Text(title),
                  scrollable: true,
                  content: SizedBox(
                    width: 360,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${_t(c, '亮度與音量靈敏度', 'Brightness and volume sensitivity')}  ${sensitivity.toStringAsFixed(1)}×',
                        ),
                        Slider(
                          value: sensitivity,
                          min: .5,
                          max: 2,
                          divisions: 15,
                          onChanged: (v) => change(() => sensitivity = v),
                        ),
                        Text('${_t(c, '左右各側可滑動範圍', 'Swipe area on each side')}  ${(area * 100).round()}%'),
                        Slider(value: area, min: .2, max: .5, divisions: 6, onChanged: (v) => change(() => area = v)),
                        Text(_t(c, '播放按鈕位置', 'Playback controls')),
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final option in [PhoneHand.left, PhoneHand.center, PhoneHand.right])
                              ChoiceChip(
                                label: Text(
                                  [_t(c, '置中', 'Center'), _t(c, '靠左', 'Left'), _t(c, '靠右', 'Right')][option.index],
                                ),
                                selected: hand == option,
                                onSelected: (_) => change(() => hand = option),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: Text(MaterialLocalizations.of(c).cancelButtonLabel),
                    ),
                    FilledButton(
                      onPressed: () {
                        if (context.mounted) {
                          ref
                              .read(phonePlayerPreferencesProvider.notifier)
                              .configure(sensitivity: sensitivity, area: area, hand: hand);
                        }
                        Navigator.pop(c);
                      },
                      child: Text(MaterialLocalizations.of(c).okButtonLabel),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class LockedPhoneScreen extends StatefulWidget {
  final VoidCallback unlock;
  const LockedPhoneScreen({super.key, required this.unlock});
  @override
  State<LockedPhoneScreen> createState() => _LockedPhoneScreenState();
}

class _LockedPhoneScreenState extends State<LockedPhoneScreen> {
  Timer? timer;
  bool visible = true;
  void _show() {
    timer?.cancel();
    timer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => visible = false);
    });
  }

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) widget.unlock();
    },
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        setState(() => visible = true);
        _show();
      },
      child: SafeArea(
        child: Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: visible
                ? FilledButton.tonalIcon(
                    onPressed: widget.unlock,
                    icon: const Icon(Icons.lock_open),
                    label: Text(_t(context, '解鎖', 'Unlock')),
                  )
                : null,
          ),
        ),
      ),
    ),
  );
}
