import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/screens/video_player/components/scene_bookmarks.dart';
import 'package:jms/widgets/shared/ambient_controls.dart';
import 'package:jms/providers/playback_orientation_provider.dart';
import 'package:jms/screens/video_player/components/phone_player_tools.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/playback/direct_playback_model.dart';
import 'package:jms/models/playback/offline_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/playback/transcode_playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/primary_subtitle_selection_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/video_player/components/sleep_timer_dialog.dart';
import 'package:jms/screens/video_player/components/subtitle_offset_dialog.dart';
import 'package:jms/screens/video_player/components/playback_diagnostics.dart';
import 'package:jms/screens/seerr/seerr_report_dialog.dart';
import 'package:jms/screens/seerr/seerr_support_text.dart';
import 'package:jms/seerr/seerr_connection.dart';
import 'package:jms/screens/collections/add_to_collection.dart';
import 'package:jms/screens/metadata/info_screen.dart';
import 'package:jms/screens/playlists/add_to_playlists.dart';
import 'package:jms/screens/video_player/components/video_player_quality_controls.dart';
import 'package:jms/screens/video_player/components/video_player_queue.dart';
import 'package:jms/screens/video_player/components/video_subtitle_controls.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/dual_subtitle.dart';
import 'package:jms/util/device_orientation_extension.dart';
import 'package:jms/util/input_handler.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/map_bool_helper.dart';
import 'package:jms/util/refresh_state.dart';
import 'package:jms/util/string_extensions.dart';
import 'package:jms/widgets/shared/enum_selection.dart';
import 'package:jms/widgets/shared/jms_slider.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/util/jms_smooth_scroll.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:jms/widgets/shared/spaced_list_tile.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';

const _panelColor = JmsCinematicStyle.panelColor;
const _selectedColor = Color(0x20A8EAF0);
final _panelShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(28),
  side: const BorderSide(color: Colors.white12),
);

bool _bottomPanel(BuildContext context) => MediaQuery.orientationOf(context) == Orientation.portrait;
Alignment _panelAlignment(BuildContext context) =>
    _bottomPanel(context) ? Alignment.bottomCenter : Alignment.centerRight;
EdgeInsets _panelInset(BuildContext context) => EdgeInsets.all(MediaQuery.sizeOf(context).shortestSide < 500 ? 12 : 28);

Widget _panelHeader(BuildContext context, String title, {Widget? accessory}) {
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (_bottomPanel(context))
        Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(3)),
        ),
      Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
          ?accessory,
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            style: IconButton.styleFrom(backgroundColor: Colors.white10, foregroundColor: Colors.white),
            icon: Icon(Icons.close_rounded, size: 21, semanticLabel: context.localized.close),
          ),
        ],
      ),
    ],
  );
}

Widget _trackPanel(BuildContext context, String title, {Widget? accessory, required List<Widget>? children}) {
  return SimpleDialog(
    alignment: _panelAlignment(context),
    insetPadding: _panelInset(context),
    constraints: BoxConstraints.tightFor(
      width: _bottomPanel(context)
          ? 460
          : MediaQuery.sizeOf(context).width < 1000
          ? 340
          : 400,
    ),
    shape: _panelShape,
    backgroundColor: _panelColor,
    surfaceTintColor: Colors.transparent,
    titlePadding: const EdgeInsets.fromLTRB(22, 10, 12, 4),
    title: _panelHeader(context, title, accessory: accessory),
    contentPadding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
    children: children,
  );
}

Future<void> showVideoPlayerOptions(BuildContext context, Function() minimizePlayer) {
  return _showTrackSelection(
    context: context,
    builder: (context) => Dialog(
      shape: _panelShape,
      backgroundColor: _panelColor,
      surfaceTintColor: Colors.transparent,
      alignment: _panelAlignment(context),
      insetPadding: _panelInset(context),
      constraints: BoxConstraints.tightFor(width: _bottomPanel(context) ? 460 : 430),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 10, 12, 6),
            child: _panelHeader(context, context.localized.moreOptions),
          ),
          Flexible(child: VideoOptions(minimizePlayer: minimizePlayer)),
        ],
      ),
    ),
  );
}

class VideoOptions extends ConsumerStatefulWidget {
  final Function() minimizePlayer;
  const VideoOptions({required this.minimizePlayer, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoOptionsMobileState();
}

class _VideoOptionsMobileState extends ConsumerState<VideoOptions> {
  int page = 0;
  final _controller = JmsSmoothScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentItem = ref.watch(playBackModel.select((value) => value?.item));
    final videoSettings = ref.watch(videoPlayerSettingsProvider);
    final currentMediaStreams = ref.watch(playBackModel.select((value) => value?.mediaStreams));
    final bitRateOptions = ref.watch(playBackModel.select((value) => value?.bitRateOptions));

    Widget mainPage() {
      return ListView(
        key: const Key("mainPage"),
        shrinkWrap: true,
        controller: _controller,
        children: [
          InkWell(
            onTap: () => setState(() => page = 2),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: currentItem?.title ?? "",
                      excludeFromSemantics: true,
                      child: Text(
                        currentItem?.title ?? "",
                        style: Theme.of(context).textTheme.titleLarge,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        semanticsLabel: currentItem?.title ?? "",
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Icon(Icons.info_outline_rounded, color: Colors.white70)
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 12),
          const SceneBookmarks(),
          ListTile(
            leading: const Icon(Icons.monitor_heart_outlined),
            title: Text(context.localized.jmsPlaybackDiagnostics),
            onTap: () {
              ref.read(playbackDiagnosticsVisibleProvider.notifier).state = true;
              Navigator.of(context).pop();
            },
          ),
          if (!AdaptiveLayout.of(context).isDesktop)
            ListTile(
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(flex: 1, child: Text(context.localized.screenBrightness)),
                  Flexible(
                    child: Row(
                      children: [
                        Flexible(
                          child: Opacity(
                            opacity: videoSettings.screenBrightness == null ? 0.5 : 1,
                            child: Slider(
                              value: videoSettings.screenBrightness ?? 1.0,
                              min: 0,
                              max: 1,
                              onChanged: (value) =>
                                  ref.read(videoPlayerSettingsProvider.notifier).setScreenBrightness(value),
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => ref.read(videoPlayerSettingsProvider.notifier).setScreenBrightness(null),
                          icon: Opacity(
                            opacity: videoSettings.screenBrightness != null ? 0.5 : 1,
                            child: Icon(
                              IconsaxPlusBold.autobrightness,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        )
                      ],
                    ),
                  ),
                ],
              ),
            ),
          SpacedListTile(
            title: Text(context.localized.subtitles),
            content: Text(primarySubtitleLabel(context, ref.watch(playBackModel),
                ref.watch(videoPlayerProvider), ref.watch(primarySubtitleSelectionProvider))),
            onTap: currentMediaStreams?.subStreams.isNotEmpty == true
                ? () {
                    final navigator = Navigator.of(context);
                    navigator.pop();
                    showSubSelection(navigator.context);
                  }
                : null,
          ),
          const _SecondarySubtitleTile(),
          const SubtitleOffsetTile(),
          const SleepTimerTile(),
          if (currentItem != null)
            ListTile(
              leading: const Icon(Icons.report_problem_outlined),
              title: Text(seerrText(context, 'Report a problem', '回報問題')),
              onTap: () => openSeerrReport(context, ref,
                  item: currentItem,
                  position: ref.read(mediaPlaybackProvider).position,
                  tracks:
                      'Audio: ${seerrTrackAttribute(currentMediaStreams?.currentAudioStream?.language)} / ${seerrTrackAttribute(currentMediaStreams?.currentAudioStream?.codec)}\nSubtitle: ${seerrTrackAttribute(currentMediaStreams?.currentSubStream?.language)} / ${seerrTrackAttribute(currentMediaStreams?.currentSubStream?.codec)}'),
            ),
          SpacedListTile(
            title: Text(context.localized.audio(1)),
            content: Text(currentMediaStreams?.currentAudioStream?.label(context) ?? context.localized.off),
            onTap: currentMediaStreams?.audioStreams.isNotEmpty == true ? () => showAudioSelection(context) : null,
          ),
          ListTile(
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: EnumSelection(
                    label: Text(context.localized.scale),
                    current: videoSettings.videoFit.name.toUpperCaseSplit(),
                    itemBuilder: (context) => BoxFit.values
                        .map((value) => ItemActionButton(
                              label: Text(value.name.toUpperCaseSplit()),
                              action: () => ref.read(videoPlayerSettingsProvider.notifier).setFitType(value),
                            ))
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          SwitchListTile(
            title: Text(context.localized.playerSettingsAmbientBlurTitle),
            value: videoSettings.ambientBlur,
            onChanged: (value) {
              ref.read(videoPlayerSettingsProvider.notifier).setAmbientBlur(value == true);
            },
          ),
          if (videoSettings.ambientBlur) const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: AmbientEdgesToggle(),
          ),
          if (ref.watch(playbackOrientationProvider).isAndroidPhone)
            const PhonePlayerTools()
          else if (!AdaptiveLayout.of(context).isDesktop)
            ListTile(
              onTap: () => ref.read(videoPlayerSettingsProvider.notifier).setFillScreen(!videoSettings.fillScreen),
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(context.localized.videoScalingFill),
                  ),
                  const Spacer(),
                  Switch(
                    value: videoSettings.fillScreen,
                    onChanged: (value) => ref.read(videoPlayerSettingsProvider.notifier).setFillScreen(value),
                  )
                ],
              ),
            ),
          if (!AdaptiveLayout.of(context).isDesktop && !kIsWeb)
            SpacedListTile(
              title: Text(context.localized.playerSettingsOrientationTitle),
              onTap: () => showOrientationOptions(context, ref),
            ),
          ListTile(
            onTap: () {
              Navigator.of(context).pop();
              showPlaybackSpeed(context);
            },
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Expanded(
                  flex: 3,
                  child: Text(context.localized.playbackRate),
                ),
                const Spacer(),
                Text("x${ref.watch(playbackRateProvider)}")
              ],
            ),
          ),
          if (bitRateOptions?.isNotEmpty == true)
            ListTile(
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(context.localized.qualityOptionsTitle),
                  ),
                  const Spacer(),
                  Text(bitRateOptions?.enabledFirst.keys.firstOrNull?.label(context) ?? "")
                ],
              ),
              onTap: () {
                Navigator.of(context).pop();
                openQualityOptions(context);
              },
            )
        ],
      );
    }

    Widget playbackSettings() {
      final playbackState = ref.watch(playBackModel);
      return ListView(
        key: const Key("PlaybackSettings"),
        shrinkWrap: true,
        controller: _controller,
        children: [
          navTitle(context.localized.playBackSettings, null),
          if (playbackState?.queue.isNotEmpty == true)
            ListTile(
              leading: const Icon(Icons.video_collection_rounded),
              title: Text(context.localized.queue),
              onTap: () {
                Navigator.of(context).pop();
                ref.read(videoPlayerProvider).pause();
                showFullScreenItemQueue(
                  context,
                  items: playbackState?.queue ?? [],
                  currentItem: playbackState?.item,
                  onSectionReorder: (section, oldIndex, newIndex) {
                    return ref.read(videoPlayerProvider.notifier).reorderAudioQueueSection(
                          section,
                          oldIndex,
                          newIndex,
                        );
                  },
                  playSelected: ref.read(videoPlayerProvider.notifier).playAudioQueueItem,
                );
              },
            )
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: AnimatedSize(
            duration: const Duration(milliseconds: 250),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: switch (page) {
                1 => playbackSettings(),
                2 => itemInfo(currentItem, context),
                _ => mainPage(),
              },
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  ListView itemInfo(ItemBaseModel? currentItem, BuildContext context) {
    return ListView(
      shrinkWrap: true,
      controller: _controller,
      children: [
        navTitle(currentItem?.title, currentItem?.subTextShort(context.localized)),
        if (currentItem != null) ...{
          if (currentItem is EpisodeModel)
            ListTile(
              onTap: () {
                Navigator.of(context).pop();
                widget.minimizePlayer();
                currentItem.parentBaseModel.navigateTo(context);
              },
              title: Text(context.localized.openShow),
            ),
          ListTile(
            onTap: () async {
              Navigator.of(context).pop();
              widget.minimizePlayer();
              await currentItem.navigateTo(context);
            },
            title: Text(context.localized.showDetails),
          ),
          if (currentItem.type != FladderItemType.boxset)
            ListTile(
              onTap: () async {
                await addItemToCollection(context, [currentItem]);
                if (context.mounted) {
                  context.refreshData();
                }
              },
              title: Text(context.localized.addToCollection),
            ),
          if (currentItem.type != FladderItemType.playlist)
            ListTile(
              onTap: () async {
                await addItemToPlaylist(context, [currentItem]);
                if (context.mounted) {
                  context.refreshData();
                }
              },
              title: Text(context.localized.addToPlaylist),
            ),
          ListTile(
            onTap: () async {
              final response = await ref
                  .read(userProvider.notifier)
                  .setAsFavorite(!(currentItem.userData.isFavourite == true), currentItem.id);
              final newItem = currentItem.copyWith(userData: response?.body);
              final playbackModel = switch (ref.read(playBackModel)) {
                DirectPlaybackModel value => value.copyWith(item: newItem),
                TranscodePlaybackModel value => value.copyWith(item: newItem),
                OfflinePlaybackModel value => value.copyWith(item: newItem),
                _ => null
              };
              ref.read(playBackModel.notifier).update((state) => playbackModel);
              Navigator.of(context).pop();
            },
            title: Text(currentItem.userData.isFavourite == true
                ? context.localized.removeAsFavorite
                : context.localized.addAsFavorite),
          ),
          ListTile(
            onTap: () {
              Navigator.of(context).pop();
              showInfoScreen(context, currentItem);
            },
            title: Text(context.localized.info),
          ),
        }
      ],
    );
  }

  Widget navTitle(String? title, String? subText) {
    return Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 8),
            BackButton(onPressed: () => setState(() => page = 0)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                children: [
                  if (title != null) Text(title, style: Theme.of(context).textTheme.titleLarge),
                  if (subText != null) Text(subText, style: Theme.of(context).textTheme.titleMedium),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 12),
      ],
    );
  }
}

// A dialog is a separate route, outside the player's shortcut boundary.
// Keep raw seek shortcuts out even while a pending track disables its row.
Future<void> _showTrackSelection({required BuildContext context, required WidgetBuilder builder}) {
  // A nested player can sit below the root navigator used by showDialog.
  final playerLayout = AdaptiveLayout.maybeOf(context)?.data;
  return showDialog<void>(
    context: context,
    builder: (context) => PlayerShortcutBoundary(
      child: FocusScope(
        autofocus: true,
        onKeyEvent: (_, event) =>
            event is KeyRepeatEvent &&
                const [
                  LogicalKeyboardKey.enter,
                  LogicalKeyboardKey.space,
                  LogicalKeyboardKey.select,
                  LogicalKeyboardKey.gameButtonA,
                  LogicalKeyboardKey.gameButtonB,
                  LogicalKeyboardKey.escape,
                ].contains(event.logicalKey)
            ? KeyEventResult.handled
            : KeyEventResult.ignored,
        child: Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme.copyWith(
              primary: JmsCinematicStyle.ice,
              onPrimary: JmsCinematicStyle.canvasColor,
              surface: _panelColor,
              onSurface: Colors.white,
              onSurfaceVariant: Colors.white70,
            ),
            textTheme: Theme.of(context).textTheme.apply(bodyColor: Colors.white, displayColor: Colors.white),
            listTileTheme: ListTileThemeData(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              minTileHeight: 48,
              selectedColor: JmsCinematicStyle.ice,
              selectedTileColor: _selectedColor,
              iconColor: Colors.white70,
              textColor: Colors.white,
            ),
          ),
          // A hover tooltip under a stationary Deck pointer intercepts Escape.
          child: TooltipVisibility(
            visible: (AdaptiveLayout.maybeOf(context)?.data ?? playerLayout)?.controllerMode != true,
            child: playerLayout != null && AdaptiveLayout.maybeOf(context) == null
                ? AdaptiveLayout(data: playerLayout, child: Builder(builder: builder))
                : Builder(builder: builder),
          ),
        ),
      ),
    ),
  );
}

void _revealFocusedTrack(bool focused) {
  if (!focused) return;
  final target = FocusManager.instance.primaryFocus?.context;
  if (target != null) Scrollable.ensureVisible(target, alignment: 0.5);
}

Widget? _trackDetails(AudioAndSubStreamModel track, String title, {String? error}) {
  final details = [
    if (track.language.isNotEmpty && !title.toLowerCase().contains(track.language.toLowerCase()))
      track.language.capitalize(),
    if (track.codec.isNotEmpty && !title.toLowerCase().contains(track.codec.toLowerCase())) track.codec.toUpperCase(),
    ?error,
  ];
  return details.isEmpty ? null : Text(details.join('  ·  '), style: const TextStyle(color: Colors.white70));
}

Future<void> showSubSelection(BuildContext context) {
  return _showTrackSelection(
    context: context,
    builder: (context) {
      return Consumer(
        builder: (context, ref, child) {
          final playbackModel = ref.watch(playBackModel);
          final player = ref.watch(videoPlayerProvider);
          final selection = ref.watch(primarySubtitleSelectionProvider);
          final controller = ref.read(primarySubtitleSelectionProvider.notifier);
          final sessionSelection = selection.isFor(playbackModel, player);
          final appliedIndex = sessionSelection
              ? selection.appliedIndex
              : playbackModel?.mediaStreams?.defaultSubStreamIndex;
          final pending = sessionSelection && selection.pending;
          return _trackPanel(
            context,
            context.localized.subtitle,
            accessory: player.backend == PlayerOptions.libMPV || player.backend == PlayerOptions.libMDK
                ? IconButton(
                    tooltip: context.localized.subtitleConfiguration,
                    onPressed: () {
                      Navigator.pop(context);
                      showSubtitleControls(context: context, label: context.localized.subtitleConfiguration);
                    },
                    icon: const Icon(Icons.display_settings_rounded),
                  )
                : null,
            children: [
              ...?playbackModel?.subStreams?.mapIndexed((index, subModel) {
                final selected = appliedIndex == subModel.index;
                final failure = sessionSelection && selection.requested?.index == subModel.index
                    ? selection.error
                    : null;
                return ListTile(
                  // Disabled rows lose focus. Re-arm autofocus on completion
                  // even when returning to a previously selected track.
                  key: ValueKey((subModel.index, selected && !pending)),
                  autofocus: selected || (appliedIndex == null && index == 0),
                  onFocusChange: _revealFocusedTrack,
                  enabled: !pending,
                  title: Text(subModel.label(context)),
                  selected: selected,
                  tileColor: selected ? _selectedColor : null,
                  subtitle: _trackDetails(
                    subModel,
                    subModel.label(context),
                    error: failure == null ? null : context.localized.jmsSecondaryUnavailable,
                  ),
                  trailing: pending && selection.requested?.index == subModel.index
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : selected
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: pending
                      ? null
                      : () async {
                          final result = await controller.select(
                            subModel,
                            expectedModel: playbackModel,
                            expectedPlayer: player,
                          );
                          if (context.mounted) showPrimarySubtitleSelectionNotice(context, result);
                        },
                );
              }),
              const Divider(height: 12, color: Colors.white12),
              const SubtitleOffsetTile(quickAdjust: true),
              const _SecondarySubtitleTile(),
            ],
          );
        },
      );
    },
  );
}

String primarySubtitleLabel(
  BuildContext context,
  PlaybackModel? model,
  MediaControlsWrapper player,
  PrimarySubtitleSelectionState selection,
) {
  final index = selection.isFor(model, player) ? selection.appliedIndex : model?.mediaStreams?.defaultSubStreamIndex;
  if (index == null) return context.localized.subtitle;
  if (index < 0) return context.localized.off;
  final track = model?.subStreams?.firstWhereOrNull((track) => track.index == index);
  return track?.language.isNotEmpty == true ? track!.language.capitalize() : context.localized.subtitle;
}

void showPrimarySubtitleSelectionNotice(BuildContext context, PrimarySubtitleSelectionResult result) {
  if (result.failure != null) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(context.localized.jmsSecondaryUnavailable)));
  } else if (result.clearedSecondary != null) {
    showSecondarySubtitleNotice(context, result.clearedSecondary!);
  }
}

String secondarySubtitleIssueText(BuildContext context, SecondarySubtitleIssue issue) => switch (issue) {
  SecondarySubtitleIssue.unsupportedBackend => context.localized.jmsSecondaryUnsupportedBackend,
  SecondarySubtitleIssue.primaryOff => context.localized.jmsSecondaryPrimaryOff,
  SecondarySubtitleIssue.primaryFormat => context.localized.jmsSecondaryPrimaryFormat,
  SecondarySubtitleIssue.secondaryFormat => context.localized.jmsSecondaryFormat,
  SecondarySubtitleIssue.sameTrack => context.localized.jmsSecondarySameTrack,
  SecondarySubtitleIssue.unavailable => context.localized.jmsSecondaryUnavailable,
  SecondarySubtitleIssue.selectionFailed => context.localized.jmsSecondaryFailed,
  SecondarySubtitleIssue.mediaChanged => context.localized.jmsSecondaryMediaChanged,
};

void showSecondarySubtitleNotice(BuildContext context, SecondarySubtitleState state) {
  if (state.issue != null) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(secondarySubtitleIssueText(context, state.issue!))));
  }
}

class _SecondarySubtitleTile extends ConsumerWidget {
  const _SecondarySubtitleTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(videoPlayerProvider);
    final model = ref.watch(playBackModel);
    if (!player.supportsSecondarySubtitles) return const SizedBox.shrink();
    return ValueListenableBuilder<SecondarySubtitleState>(
      valueListenable: player.secondarySubtitleState,
      builder: (context, state, child) => ListTile(
        title: Text(context.localized.jmsSecondarySubtitle),
        subtitle: Text(
          [
            state.selected?.label(context) ?? context.localized.off,
            if (state.issue != null) secondarySubtitleIssueText(context, state.issue!),
          ].join('\n'),
        ),
        onTap: model == null ? null : () => showSecondarySubSelection(context),
      ),
    );
  }
}

Future<void> showSecondarySubSelection(BuildContext context) => _showTrackSelection(
  context: context,
  builder: (context) => Consumer(
    builder: (context, ref, child) {
      final model = ref.watch(playBackModel);
      final player = ref.watch(videoPlayerProvider);
      return ValueListenableBuilder<SecondarySubtitleState>(
        valueListenable: player.secondarySubtitleState,
        builder: (context, state, child) => _trackPanel(
          context,
          context.localized.jmsSecondarySubtitle,
          children: [
            Padding(padding: const EdgeInsets.all(16), child: Text(context.localized.jmsSecondarySubtitleHelp)),
            if (state.issue != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(secondarySubtitleIssueText(context, state.issue!)),
              ),
            ...?model?.subStreams?.map((candidate) {
              final issue = secondarySubtitleIssue(
                supportedBackend: player.supportsSecondarySubtitles,
                primary: model.mediaStreams?.currentSubStream,
                candidate: candidate,
              );
              final selected = candidate.index < 0 ? state.selected == null : candidate.index == state.selected?.index;
              return ListTile(
                autofocus: selected && issue == null,
                onFocusChange: _revealFocusedTrack,
                selected: selected,
                enabled: issue == null,
                trailing: selected ? const Icon(Icons.check_rounded) : null,
                title: Text(candidate.label(context)),
                subtitle: Text(issue == null ? candidate.language : secondarySubtitleIssueText(context, issue)),
                onTap: issue != null ? null : () async {
                    final container = ProviderScope.containerOf(context, listen: false);
                    final current = container.read(playBackModel.notifier);
                    final renderer = player.rendererGeneration;
                    final stopEpoch = player.playbackStopEpoch;
                    await player.setSecondarySubtitleTrack(candidate, model);
                    if (!current.mounted || !identical(current.state, model) ||
                        !identical(container.read(videoPlayerProvider), player) ||
                        renderer != player.rendererGeneration || stopEpoch != player.playbackStopEpoch) {
                      return;
                    }
                    final actual = player.secondarySubtitleState.value;
                    if ((actual.selected?.index ?? -1) == candidate.index && actual.issue == null) {
                      player.rememberSecondary(model, candidate);
                    }
                  },
              );
            }),
          ],
        ),
      );
    },
  ),
);

Future<void> showAudioSelection(BuildContext context) {
  var changing = false;
  return _showTrackSelection(
    context: context,
    builder: (context) {
      return Consumer(
        builder: (context, ref, child) {
          final playbackModel = ref.watch(playBackModel);
          final player = ref.watch(videoPlayerProvider);
          return _trackPanel(
            context,
            context.localized.audio(1),
            children: playbackModel?.audioStreams?.mapIndexed((index, audioStream) {
              final currentIndex = playbackModel.mediaStreams?.defaultAudioStreamIndex;
              final selected = currentIndex == audioStream.index;
              return ListTile(
                autofocus: selected || (currentIndex == null && index == 0),
                onFocusChange: _revealFocusedTrack,
                title: Text(audioStream.label(context)),
                trailing: selected ? const Icon(Icons.check_rounded) : null,
                selected: selected,
                tileColor: selected ? _selectedColor : null,
                subtitle: _trackDetails(audioStream, audioStream.label(context)),
                onTap: () async {
                  if (changing) return;
                  changing = true;
                  // Back may dispose this dialog before the player responds.
                  // Only publish into the session that started this change.
                  final container = ProviderScope.containerOf(context, listen: false);
                  final modelState = container.read(playBackModel.notifier);
                  final stopEpoch = player.playbackStopEpoch;
                  final renderer = player.rendererGeneration;
                  try {
                    final newModel = await playbackModel.setAudio(audioStream, player);
                    if (newModel == null ||
                        !modelState.mounted ||
                        !identical(modelState.state, playbackModel) ||
                        !identical(container.read(videoPlayerProvider), player) ||
                        player.rendererGeneration != renderer ||
                        player.playbackStopEpoch != stopEpoch) {
                      return;
                    }
                    modelState.state = newModel;
                    await container.read(playbackModelHelper).shouldReload(newModel);
                  } finally {
                    changing = false;
                  }
                },
              );
            }).toList(),
          );
        },
      );
    },
  );
}

Future<void> showPlaybackSpeed(BuildContext context) {
  return _showTrackSelection(
    context: context,
    builder: (context) => Consumer(
      builder: (context, ref, child) {
        final player = ref.watch(videoPlayerProvider);
        final speed = ref.watch(playbackRateProvider);
        void setRate(double value) {
          ref.read(playbackRateProvider.notifier).state = value;
          player.setSpeed(value);
        }

        return _trackPanel(
          context,
          context.localized.playbackRate,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: JmsSlider(min: .25, max: 3, value: speed, divisions: 55, onChanged: setRate),
                    ),
                  ),
                  Text('${speed.toStringAsFixed(2)}×', style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
            ),
            for (final rate in [.5, .75, 1.0, 1.25, 1.5, 2.0])
              ListTile(
                autofocus: rate == speed,
                selected: rate == speed,
                title: Text('$rate×'),
                trailing: rate == speed ? const Icon(Icons.check_rounded) : null,
                onTap: () => setRate(rate),
              ),
          ],
        );
      },
    ),
  );
}

Future<void> showOrientationOptions(BuildContext context, WidgetRef ref) async {
  Set<DeviceOrientation> orientations = ref
      .read(videoPlayerSettingsProvider
          .select((value) => value.allowedOrientations ?? Set.from(DeviceOrientation.values)))
      .toSet();

  void toggleOrientation(DeviceOrientation orientation) {
    if (orientations.contains(orientation) && orientations.length > 1) {
      orientations.remove(orientation);
    } else {
      orientations.add(orientation);
    }
  }

  await showDialog(
    context: context,
    builder: (context) {
      return StatefulBuilder(builder: (context, state) {
        return SimpleDialog(
          contentPadding: const EdgeInsets.only(top: 8, bottom: 24),
          title: Row(children: [Text(context.localized.playerSettingsOrientationTitle)]),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12).copyWith(top: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Divider(),
                  ...DeviceOrientation.values.map(
                    (orientation) => CheckboxListTile(
                      title: Text(orientation.label(context)),
                      value: orientations.contains(orientation),
                      onChanged: (value) {
                        state(() => toggleOrientation(orientation));
                      },
                    ),
                  ),
                  const Divider(),
                  Row(
                    mainAxisSize: MainAxisSize.max,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      ElevatedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(context.localized.cancel),
                      ),
                      FilledButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          ref.read(videoPlayerSettingsProvider.notifier).toggleOrientation(orientations);
                        },
                        child: Text(context.localized.save),
                      ),
                    ].addInBetween(const SizedBox(width: 8)),
                  )
                ].addInBetween(const SizedBox(width: 8)),
              ),
            )
          ],
        );
      });
    },
  );
}
