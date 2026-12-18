import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jms/widgets/shared/remote_playback_tools.dart';
import 'package:jms/widgets/shared/remote_lock_screen.dart';
import 'package:jms/providers/playback_orientation_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/playback_handoff.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/remote_control_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/services/remote_control/remote_receiver.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:jms/widgets/shared/selectable_icon_button.dart';

class RemoteControlStrings {
  RemoteControlStrings(BuildContext context)
      : zh = Localizations.localeOf(context).languageCode == 'zh';
  final bool zh;
  String text(String chinese, String english) => zh ? chinese : english;
  String get title => text('遠端遙控', 'Remote control');
  String get playElsewhere => text('在其他裝置播放', 'Play on another device');
  String get receiving =>
      text('接受此帳號的遙控', 'Allow this account to control this device');
  String get description => text('允許其他裝置在這裡開播影片。請讓 JMS 保持在前景。',
      'Let other devices start videos here. Keep JMS visible.');
  String get setup => text(
      '在播放裝置登入同一帳號，從首頁「更多」或導覽列開啟「遠端遙控」，打開「接受此帳號的遙控」。讓 JMS 保持在前景，再回到這裡重新整理。',
      'On the playback device, sign in to the same account. On Home, open Remote control from More or the navigation bar. Turn on “Allow this account to control this device.” Keep JMS visible, then refresh here.');
  String get chooseMovie => text('在電影或單集詳情選擇「在其他裝置播放」。',
      'Choose “Play on another device” on a movie or episode page.');
  String localCode(String code) => text('本機裝置碼  $code', 'This device’s code  $code');
  String get sendHere => text('從另一台裝置選片', 'Play here from another device');
  String get senderHelp => text('用另一台裝置登入同一帳號。$chooseMovie',
      'On another device, sign in to the same account. $chooseMovie');
  String get device => text('播放裝置', 'Playback device');
  String get choose => text('選擇播放裝置', 'Choose a playback device');
  String get empty =>
      text('尚無可遙控的同帳號 JMS 裝置。', 'No available JMS devices for this account.');
  String get idle =>
      text('請先在播放裝置開啟影片。', 'Open a video on the playback device first.');
  String get play => text('播放', 'Play');
  String get pause => text('暫停', 'Pause');
  String get position => text('播放進度', 'Playback position');
  String get subtitle => text('字幕', 'Subtitles');
  String get off => text('關閉', 'Off');
  String get refresh => text('重新整理狀態', 'Refresh status');
  String get close => text('關閉面板', 'Close remote control');
  String get waiting =>
      text('已送出，等待播放裝置回報。', 'Sent; waiting for the playback device.');
  String get confirmed => text('播放裝置已確認。', 'Confirmed by the playback device.');
  String get unknown => text('未收到確認，操作結果未明。請先重新整理狀態。',
      'No confirmation received. The result is unknown; refresh status first.');
  String receiverState(RemoteReceiverState state) => switch (state) {
        RemoteReceiverState.disabled =>
          text('此裝置未接受遙控', 'This device is not receiving commands'),
        RemoteReceiverState.connecting => text('正在連線', 'Connecting'),
        RemoteReceiverState.enabled =>
          text('已開啟同帳號遙控', 'Receiving commands from this account'),
        RemoteReceiverState.blocked =>
          text('一起看期間暫停遙控', 'Remote control is paused during SyncPlay'),
        RemoteReceiverState.busy => text('播放器仍在完成上一個操作，遙控暫不可用',
            'The player is finishing an earlier operation; remote control is unavailable'),
        RemoteReceiverState.disconnected =>
          text('裝置已離線，可重新開啟連線', 'Disconnected; enable again to reconnect'),
        RemoteReceiverState.error => text('無法啟用遙控，請確認連線與權限',
            'Unable to enable remote control; check connection and permissions'),
      };
  String failure(RemoteControlFailure error) => switch (error.code) {
        RemoteFailureCode.denied => text('此帳號沒有可用的遙控權限。',
            'Remote control is not permitted for this account.'),
        RemoteFailureCode.stale || RemoteFailureCode.invalidTarget => text(
            '裝置或影片已變更，請重新選擇。', 'The device or video changed. Select it again.'),
        RemoteFailureCode.timeoutUnknown => unknown,
        RemoteFailureCode.unsupported => text('此裝置或字幕目前不支援此操作。',
            'This device or subtitle does not support this action.'),
        _ => text('無法完成遙控操作，請重新整理狀態。',
            'Unable to complete the action. Refresh status.'),
      };
}

Future<void> showRemoteControlDialog(BuildContext context) => showDialog<void>(
    context: context, builder: (_) => const RemoteControlDialog());

class RemoteControlEntry extends ConsumerWidget {
  const RemoteControlEntry({this.expanded = false, this.inPlayer = false, super.key});
  final bool expanded;
  final bool inPlayer;
  Future<void> _show(BuildContext context, WidgetRef ref) {
    final item = inPlayer ? ref.read(playBackModel)?.item : null;
    if (item == null || ref.read(remotePlaybackPortProvider).snapshot == null) {
      return showRemoteControlDialog(context);
    }
    return showDialog<void>(context: context, builder: (_) => RemoteControlDialog(item: item, transfer: true));
  }
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(userProvider) == null) return const SizedBox.shrink();
    final text = RemoteControlStrings(context);
    final enabled =
        ref.watch(remoteControlProvider.select((s) => s.receivingEnabled));
    final icon =
        Icon(enabled ? Icons.connected_tv : Icons.settings_remote_outlined);
    if (ref.watch(adaptiveCinematicInterfaceProvider)) {
      return Tooltip(
        message: expanded ? '' : text.title,
        child: NavigationButton(
          label: text.title,
          icon: icon,
          selectedIcon: icon,
          horizontal: true,
          expanded: expanded,
          onPressed: () => unawaited(_show(context, ref)),
        ),
      );
    }
    if (expanded) {
      return ListTile(
          leading: icon,
          title: Text(text.title),
          onTap: () => unawaited(_show(context, ref)));
    }
    return IconButton(
        tooltip: text.title,
        icon: icon,
        onPressed: () => unawaited(_show(context, ref)));
  }
}

class RemotePlayButton extends ConsumerWidget {
  const RemotePlayButton({required this.item, super.key});
  final ItemBaseModel item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(userProvider);
    if (user == null ||
        user.policy?.isDisabled == true ||
        user.policy?.enableMediaPlayback == false ||
        !item.playAble ||
        item.id.isEmpty) {
      return const SizedBox.shrink();
    }
    return Tooltip(
      message: RemoteControlStrings(context).playElsewhere,
      child: SelectableIconButton(
        icon: Icons.cast,
        refreshOnEnd: false,
        onPressed: () => unawaited(showDialog<void>(
            context: context, builder: (_) => RemoteControlDialog(item: item))),
      ),
    );
  }
}

class RemoteControlDialog extends ConsumerStatefulWidget {
  const RemoteControlDialog({this.item, this.transfer = false, super.key});
  final bool transfer;
  final ItemBaseModel? item;
  @override
  ConsumerState<RemoteControlDialog> createState() =>
      _RemoteControlDialogState();
}

class _RemoteControlDialogState extends ConsumerState<RemoteControlDialog> {
  // Two receivers can have the same Jellyfin display name. Match names
  // independently of display order and keep the endpoint as the selection.
  static String? _code(RemoteTarget device, Iterable<RemoteTarget> devices) {
    final name = device.name.trim().toLowerCase();
    return devices.any((other) =>
            !other.sameEndpoint(device) && other.name.trim().toLowerCase() == name)
        ? device.deviceCode
        : null;
  }

  static Widget _deviceName(RemoteTarget device, Iterable<RemoteTarget> devices) {
    final code = _code(device, devices);
    final label = Text(device.name, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (code == null) return label;
    // Keep the distinguishing code visible even if the name is very long.
    return Row(children: [
      Expanded(child: label),
      const SizedBox(width: 8),
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(code, textDirection: TextDirection.ltr),
        ),
      ),
    ]);
  }

  late final RemoteControlNotifier controls;
  RemotePlaybackBinding? _binding;
  String? _deviceId;
  bool? _desiredPaused;
  double? _seekSeconds;
  bool _seeking = false;
  int? _desiredSubtitle;
  RemoteTarget? _chosen;
  RemoteTarget? _requested;
  bool _handoff = false;
  RemotePlaybackSnapshot? _sending;
  bool _unconfirmed = false;
  bool _verifying = false;

  Future<void> _finishTransfer(RemotePlaybackSnapshot start, RemoteTarget destination) async {
    var ok = false;
    _verifying = true;
    try {
      final port = ref.read(remotePlaybackPortProvider);
      final elapsed = Stopwatch()..start();
      for (var i = 0; elapsed.elapsed < const Duration(seconds: 12); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
        if (i % 3 == 2) {
          await controls.refresh().timeout(const Duration(seconds: 3));
          if (!mounted) return;
        }
        final state = ref.read(remoteControlProvider).controller;
        final current = state.target;
        if (!state.canControl || state.failure != null || current == null ||
            !destination.samePlayback(current) ||
            port.blockedBySyncPlay || port.snapshot?.binding != start.binding) {
          break;
        }
        if (PlaybackHandoff.advanced(destination, current)) {
          ok = await PlaybackHandoff.finishPush(port, start, current);
          break;
        }
      }
    } catch (_) {
      ok = false;
    }
    if (mounted) {
      setState(() {
        _verifying = false;
        _unconfirmed = !ok;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    controls = ref.read(remoteControlProvider.notifier);
    Future.microtask(() {
      if (mounted) unawaited(controls.startController());
    });
  }

  @override
  void dispose() {
    unawaited(controls.stopController());
    super.dispose();
  }

  static String _time(double seconds) {
    final total = seconds.isFinite ? seconds.floor().clamp(0, 86400000) : 0;
    return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
  }

  Future<void> _open(RemoteTarget device, Duration position) async {
    final item = widget.item!;
    if (device.canControl) {
      final strings = RemoteControlStrings(context);
      final title = item.windowTitle(context.localized);
      final code = _code(device, ref.read(remoteControlProvider).controller.targets);
      final name = code == null ? device.name : '${device.name} · $code';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(strings.text('取代目前的播放？', 'Replace current playback?')),
          content: Text(strings.text(
              '$name 正在播放影片。要改播《$title》嗎？',
              '$name is playing a video. Switch to “$title”?')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(strings.text('取消', 'Cancel'))),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(strings.text('確認播放', 'Confirm playback'))),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    final state = ref.read(remoteControlProvider).controller;
    if (state.openingItemId != null || !_available(state, device)) return;
    if (widget.transfer) {
      final port = ref.read(remotePlaybackPortProvider);
      final snapshot = port.snapshot;
      if (snapshot == null || snapshot.binding.itemId != item.id || port.blockedBySyncPlay) {
        setState(() => _unconfirmed = true);
        return;
      }
      _sending = snapshot;
      position = PlaybackHandoff.position(snapshot.positionTicks);
    }
    setState(() {
      _unconfirmed = false;
      _requested = device;
    });
    await controls.openItem(device, item.id, position);
  }

  bool _available(RemoteControlState state, RemoteTarget device) =>
      state.targets.any((d) =>
          d.canOpenItem && d.sameEndpoint(device) && d.binding == device.binding);

  Widget _picker(ItemBaseModel item, RemoteControlState state, String? status) {
    final strings = RemoteControlStrings(context);
    final devices = state.targets.where((d) => d.canOpenItem);
    final chosen = _chosen;
    final waiting = state.openingItemId != null;
    final position = item.userData.playBackPosition;
    final duration = item.overview.runTime;
    final canResume = position > Duration.zero &&
        (duration == null || position < duration);
    final time = _time(position.inSeconds.toDouble());
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      scrollable: true,
      title: Text(strings.playElsewhere),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(item.windowTitle(context.localized),
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
            if (state.refreshing) const LinearProgressIndicator(),
            if (devices.isEmpty && !state.refreshing) ...[
              Text(strings.text('此帳號沒有可開播的裝置。',
                  'No devices on this account can start playback.')),
              const SizedBox(height: 8),
              Text(strings.setup),
            ] else if (devices.isNotEmpty)
              Text(strings.choose),
            for (final device in devices)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.connected_tv),
                title: _deviceName(device, state.targets),
                subtitle: Text(device.canControl
                    ? strings.text('播放中', 'Playing')
                    : strings.text('待機中', 'Idle')),
                selected: chosen?.sameEndpoint(device) == true,
                trailing: chosen?.sameEndpoint(device) == true
                    ? const Icon(Icons.check)
                    : null,
                onTap: waiting ? null : () => setState(() => _chosen = device),
              ),
            if (chosen != null && !waiting)
              if (!_available(state, chosen))
                Text(strings.failure(
                    const RemoteControlFailure(RemoteFailureCode.stale)))
              else ...[
                if (widget.transfer)
                  FilledButton.icon(
                    icon: const Icon(Icons.cast_connected),
                    onPressed: () => unawaited(_open(chosen, Duration.zero)),
                    label: Text(strings.text('從目前進度接力播放', 'Transfer current playback')),
                  )
                else ...[
                if (canResume)
                  FilledButton(
                      onPressed: () => unawaited(_open(chosen, position)),
                      child: Text(strings.text('從 $time 繼續播放', 'Resume at $time'))),
                FilledButton.tonal(
                    onPressed: () => unawaited(_open(chosen, Duration.zero)),
                    child: Text(strings.text('從頭播放', 'Play from start'))),
                ],
              ],
            if (widget.transfer && !waiting)
              TextButton(onPressed: () => setState(() => _handoff = true),
                child: Text(strings.text('只開啟遙控器', 'Remote controls only'))),
            if (status != null)
              Semantics(liveRegion: true, child: Text(status)),
          ],
        ),
      ),
      actions: [
        IconButton(
            tooltip: strings.refresh,
            onPressed: waiting ? null : () => unawaited(controls.refresh()),
            icon: const Icon(Icons.refresh)),
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.text('關閉', 'Close'))),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(remoteControlProvider);
    final state = view.controller;
    final target = state.target;
    final strings = RemoteControlStrings(context);
    if (_deviceId != target?.id || _binding != target?.binding) {
      _deviceId = target?.id;
      _binding = target?.binding;
      _desiredPaused = null;
      _desiredSubtitle = null;
      _seekSeconds = null;
      _seeking = false;
    }
    if (_desiredPaused == target?.paused) _desiredPaused = null;
    if (_desiredSubtitle == target?.subtitleIndex) _desiredSubtitle = null;
    final reported = (target?.positionTicks ?? 0) / 10000000;
    final duration = (target?.durationTicks ?? 0) / 10000000;
    if (_seeking &&
        _seekSeconds != null &&
        (reported - _seekSeconds!).abs() < 1.5) {
      _seekSeconds = null;
      _seeking = false;
    }
    if (const {RemoteCommandStatus.unknown, RemoteCommandStatus.failed}
        .contains(state.status)) {
      _desiredPaused = null;
      _desiredSubtitle = null;
      _seekSeconds = null;
      _seeking = false;
    }
    final targetValue = state.targets.any((device) => device.id == target?.id)
        ? target?.id
        : null;
    final canControl = state.canControl && !_verifying;
    final options = state.subtitles;
    final chosenSubtitle = _desiredSubtitle ?? target?.subtitleIndex;
    final subtitleValue =
        chosenSubtitle == -1 || options.any((o) => o.index == chosenSubtitle)
            ? chosenSubtitle
            : null;
    final failure = view.failure ?? state.failure;
    final commandStatus = _verifying ? strings.waiting : _unconfirmed
        ? strings.text('無法確認接力，請檢查兩台裝置的播放狀態。', 'Transfer not confirmed. Check playback on both devices.')
        : failure != null
        ? strings.failure(failure)
        : switch (state.status) {
            RemoteCommandStatus.pending ||
            RemoteCommandStatus.accepted =>
              strings.waiting,
            RemoteCommandStatus.confirmed => strings.confirmed,
            RemoteCommandStatus.unknown => strings.unknown,
            _ => null,
          };
    final item = widget.item;
    if (item != null && !_handoff) {
      ref.listen(remoteControlProvider.select((v) => v.controller), (_, next) {
        final remote = next.target;
        final requested = _requested;
        if (requested == null || next.openingItemId != null) return;
        if (next.status == RemoteCommandStatus.confirmed ||
            next.status == RemoteCommandStatus.unknown ||
            next.status == RemoteCommandStatus.failed) {
          setState(() {
            _handoff = next.status == RemoteCommandStatus.confirmed &&
                next.canControl &&
                remote != null &&
                remote.sameEndpoint(requested) &&
                remote.binding?.itemId == item.id &&
                remote.binding?.playbackId != requested.binding?.playbackId;
            final start = _sending;
            _sending = null;
            if (start != null) {
              if (_handoff && remote != null) {
                unawaited(_finishTransfer(start, remote));
              } else {
                _unconfirmed = true;
              }
            }
            _requested = null;
            _chosen = null;
          });
        }
      });
      return _picker(item, state,
          !_unconfirmed && state.status == RemoteCommandStatus.confirmed ? null : commandStatus);
    }
    final scrollableControls = SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                SwitchListTile.adaptive(
                    autofocus: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(strings.receiving),
                    subtitle: Text(strings.description),
                    value: view.receivingEnabled,
                    onChanged: (value) =>
                        unawaited(controls.setReceiving(value))),
                Semantics(
                    liveRegion: true,
                    child: Text(strings.receiverState(view.receiverStatus),
                        style: Theme.of(context).textTheme.bodySmall)),
                if (view.receivingEnabled && view.deviceCode != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(strings.localCode(view.deviceCode!),
                        style: Theme.of(context).textTheme.titleSmall),
                  ),
                const Divider(height: 28),
                if (state.targets.isNotEmpty)
                  DropdownButtonFormField<String>(
                    key: ValueKey('remote-target-$targetValue'),
                    initialValue: targetValue,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: strings.device),
                    hint: Text(strings.choose),
                    items: state.targets
                        .map((device) => DropdownMenuItem(
                            value: device.id,
                            child: _deviceName(device, state.targets)))
                        .toList(),
                    onChanged: (id) => unawaited(controls.selectTarget(
                        state.targets.where((device) => device.id == id).firstOrNull)),
                  ),
                if (state.refreshing) const LinearProgressIndicator(),
                if (state.targets.isEmpty && !state.refreshing) ...[
                  Text(view.receivingEnabled ? strings.sendHere : strings.empty,
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Text(view.receivingEnabled ? strings.senderHelp : strings.setup),
                ],
                if (state.targets.isNotEmpty) ...[
                if (target != null && !canControl)
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(target.canOpenItem
                          ? strings.chooseMovie
                          : strings.idle)),
                const SizedBox(height: 16),
                FilledButton.icon(
                    icon: Icon((_desiredPaused ?? target?.paused ?? true)
                        ? Icons.play_arrow
                        : Icons.pause),
                    label: Text((_desiredPaused ?? target?.paused ?? true)
                        ? strings.play
                        : strings.pause),
                    onPressed: !canControl
                        ? null
                        : () {
                            final paused =
                                !(_desiredPaused ?? target?.paused ?? true);
                            setState(() => _desiredPaused = paused);
                            unawaited(controls.dispatch(paused
                                ? const RemoteAction.pause()
                                : const RemoteAction.play()));
                          }),
                const SizedBox(height: 12),
                Text(strings.position),
                Semantics(
                    label: strings.position,
                    child: Slider(
                        min: 0,
                        max: duration > 0 ? duration : 1,
                        value: (_seekSeconds ?? reported)
                            .clamp(0, duration > 0 ? duration : 1)
                            .toDouble(),
                        semanticFormatterCallback: _time,
                        onChanged: canControl && target!.canSeek && duration > 0
                            ? (value) => setState(() {
                                  _seekSeconds = value;
                                  _seeking = false;
                                })
                            : null,
                        onChangeEnd:
                            canControl && target!.canSeek && duration > 0
                                ? (value) {
                                    setState(() {
                                      _seekSeconds = value;
                                      _seeking = true;
                                    });
                                    unawaited(controls.dispatch(
                                        RemoteAction.seek(Duration(
                                            microseconds:
                                                (value * 1000000).round()))));
                                  }
                                : null)),
                Text('${_time(reported)} / ${_time(duration)}',
                    textAlign: TextAlign.center),
                if (target != null && canControl) ...[
                  RemotePlaybackTools(key: ValueKey(target.binding), state: state),
                  if (ref.watch(playbackOrientationProvider).isAndroidPhone)
                    RemoteLockScreen(target: target),
                ],
                if (target?.supportsSubtitles != false) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                    key: ValueKey((
                      _deviceId,
                      _binding?.itemId,
                      _binding?.mediaSourceId,
                      _binding?.playbackId,
                      subtitleValue
                    )),
                    initialValue: subtitleValue,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: strings.subtitle),
                    items: [
                      DropdownMenuItem(value: -1, child: Text(strings.off)),
                      ...options.map((track) => DropdownMenuItem(
                          value: track.index,
                          child: Text(
                              '${track.label}${track.language?.isNotEmpty == true ? ' (${track.language})' : ''}',
                              overflow: TextOverflow.ellipsis)))
                    ],
                    onChanged: canControl
                        ? (index) {
                            if (index == null) return;
                            setState(() => _desiredSubtitle = index);
                            unawaited(controls
                                .dispatch(RemoteAction.subtitle(index)));
                          }
                        : null),
                ],
                ],
              ]));
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Row(children: [
        const Icon(Icons.settings_remote_outlined),
        const SizedBox(width: 10),
        Expanded(child: Text(strings.title))
      ]),
      contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(child: scrollableControls),
            if (commandStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Semantics(liveRegion: true, child: Text(commandStatus)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
            onPressed: () => unawaited(controls.refresh()),
            icon: const Icon(Icons.refresh),
            label: Text(strings.refresh)),
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.close))
      ],
    );
  }
}
