import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:volume_controller/volume_controller.dart';

import 'package:jms/providers/phone_player_preferences.dart';
import 'package:jms/screens/video_player/components/phone_player_tools.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/media_playback_model.dart';
import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/pip_provider.dart';
import 'package:jms/providers/playback_orientation_provider.dart';
import 'package:jms/providers/primary_subtitle_selection_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/screens/shared/default_title_bar.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:jms/screens/video_player/components/video_playback_information.dart';
import 'package:jms/screens/video_player/components/player_controller_navigation.dart';
import 'package:jms/screens/video_player/components/chapter_navigation_controls.dart';
import 'package:jms/screens/video_player/components/segment_skip_overlay.dart';
import 'package:jms/providers/segment_skip_provider.dart';
import 'package:jms/widgets/shared/remote_control_entry.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/services/playback/segment_skip_policy.dart';
import 'package:jms/screens/video_player/components/video_player_brightness_indicator.dart';
import 'package:jms/screens/video_player/components/video_player_options_sheet.dart';
import 'package:jms/screens/video_player/components/subtitle_offset_dialog.dart';
import 'package:jms/screens/video_player/components/syncplay_dialog.dart';
import 'package:jms/screens/video_player/components/video_player_quality_controls.dart';
import 'package:jms/screens/video_player/components/video_player_screenshot_indicator.dart';
import 'package:jms/screens/video_player/components/video_player_seek_indicator.dart';
import 'package:jms/screens/video_player/components/video_player_speed_indicator.dart';
import 'package:jms/screens/video_player/components/video_player_subtitle_offset_indicator.dart';
import 'package:jms/screens/video_player/components/video_player_volume_indicator.dart';
import 'package:jms/screens/video_player/components/video_progress_bar.dart';
import 'package:jms/screens/video_player/components/video_volume_slider.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/duration_extensions.dart';
import 'package:jms/util/input_handler.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/string_extensions.dart';
import 'package:jms/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:jms/wrappers/pip_manager.dart';

bool usesPortraitPlayer(Size size) => size.height >= 535 && size.height > size.width * 1.42;

const _touchDevices = {
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

/// Leave two-finger drags in the arena for the player's pinch recognizer.
class _PhoneLevelRecognizer extends VerticalDragGestureRecognizer {
  _PhoneLevelRecognizer(this.singleTouch) : super(supportedDevices: _touchDevices) {
    dragStartBehavior = DragStartBehavior.down;
    onlyAcceptDragOnThreshold = true;
    gestureSettings = const DeviceGestureSettings(touchSlop: 12);
  }

  final bool Function() singleTouch;
  late double _downX;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _downX = event.position.dx;
    super.addAllowedPointer(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind kind, double? deviceTouchSlop) =>
      singleTouch() &&
      globalDistanceMoved.abs() > (lastPosition.global.dx - _downX).abs() &&
      super.hasSufficientGlobalDistanceToAccept(kind, deviceTouchSlop);
}

class _LevelSwipe {
  _LevelSwipe(this.brightness, this.travel);

  final bool brightness;
  final double travel;
  double? level;
  double pending = 0;
  bool ended = false;
}

enum _PlayerBand { header, transport, footer }

/// Keep pause at the picture's center, even with a camera cutout on one side.
/// Only move it if the actual title or timeline would cover a touch target.
class _PlayerLayout extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final bounds = BoxConstraints.tightFor(width: size.width).copyWith(maxHeight: size.height);
    final header = layoutChild(_PlayerBand.header, bounds);
    final reserve = hasChild(_PlayerBand.transport) ? kMinInteractiveDimension : 0.0;
    final footer = layoutChild(
      _PlayerBand.footer,
      bounds.copyWith(maxHeight: math.max(0.0, size.height - header.height - reserve)),
    );
    final footerTop = size.height - footer.height;
    positionChild(_PlayerBand.header, Offset.zero);
    positionChild(_PlayerBand.footer, Offset(0, footerTop));
    if (!hasChild(_PlayerBand.transport)) return;

    final available = footerTop - header.height;
    final transport = layoutChild(_PlayerBand.transport, bounds.copyWith(maxHeight: math.max(reserve, available)));
    final slack = math.max(0.0, available - transport.height);
    final gap = math.min(8.0, slack / 2);
    final ideal = (size.height - transport.height) / 2;
    final top = header.height + (ideal - header.height).clamp(gap, slack - gap);
    positionChild(_PlayerBand.transport, Offset(0, top));
  }

  @override
  bool shouldRelayout(_PlayerLayout oldDelegate) => false;
}

class DesktopControls extends ConsumerStatefulWidget {
  final bool nextUpVisible;

  final ValueChanged<bool>? onOverlayChanged;
  const DesktopControls({this.nextUpVisible = false, this.onOverlayChanged, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DesktopControlsState();
}

class _DesktopControlsState extends ConsumerState<DesktopControls> {
  final GlobalKey _bottomControlsKey = GlobalKey();
  final FocusNode _playControl = FocusNode(debugLabel: 'Player play/pause');

  InputDevice get inputDevice => AdaptiveLayout.inputDeviceOf(context);

  final Set<int> _activePointers = {};
  bool _routeIsCurrent = true;

  late RestartableTimer timer = RestartableTimer(const Duration(seconds: 10), () {
    if (!mounted) return;
    if (AdaptiveLayout.of(context).controllerMode ||
        _activePointers.isNotEmpty ||
        !_routeIsCurrent ||
        ModalRoute.of(context)?.isCurrent == false) {
      timer.cancel();
      return;
    }
    toggleOverlay(value: false);
  });

  double? previousVolume;

  final fadeDuration = const Duration(milliseconds: 350);
  bool showOverlay = true;
  SystemUiMode? _currentSystemUiMode;

  bool _speedBoostActive = false;
  double? _originalSpeed;

  Offset? _doubleTapPosition;

  final SeekIndicatorController _seekController = SeekIndicatorController();

  EdgeInsets _stablePadding = EdgeInsets.zero;
  Orientation? _stablePaddingOrientation;

  bool _multiTouch = false;
  _LevelSwipe? _swipe;

  int? _lastSelectedSubtitleIndex;

  @override
  void initState() {
    super.initState();
    timer.reset();
    _lastSelectedSubtitleIndex = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    if (_routeIsCurrent == isCurrent) return;
    _routeIsCurrent = isCurrent;
    if (!isCurrent) _swipe = null;
    // A menu or another route owns interaction until the player is current.
    // Returning starts a full inactivity window rather than a partial one.
    resetTimer();
  }

  @override
  void dispose() {
    _deactivateSpeedBoost();
    timer.cancel();
    _playControl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isInPip = ref.watch(pipStateProvider).asData?.value ?? false;
    final player = ref.watch(videoPlayerProvider);
    if (isInPip) {
      _swipe = null;
      // Keep only the subtitle widget so it's captured in the PiP frame.
      final pipSubtitleWidget = player.subtitleWidget(false, controlsKey: _bottomControlsKey);
      return Stack(children: [if (pipSubtitleWidget != null) Positioned.fill(child: pipSubtitleWidget)]);
    }
    final controlsVisible = showOverlay && !widget.nextUpVisible;
    final subtitleWidget = player.subtitleWidget(controlsVisible, controlsKey: _bottomControlsKey);
    final isDesktop = AdaptiveLayout.of(context).isDesktop || kIsWeb;
    final speedBoostEnabled = ref.watch(videoPlayerSettingsProvider.select((value) => value.enableSpeedBoost));
    final subtitleOffsetVisible = ref.watch(subtitleOffsetVisibleProvider);

    final controllerMode = AdaptiveLayout.of(context).controllerMode;
    final phone = !isDesktop && !controllerMode && ref.watch(playbackOrientationProvider).isAndroidPhone;
    if (phone && ref.watch(phoneLockedProvider)) {
      _swipe = null;
      final captions = player.subtitleWidget(false, controlsKey: _bottomControlsKey);
      return Stack(children: [
        if (captions != null) captions,
        Positioned.fill(child: LockedPhoneScreen(unlock: () {
          ref.read(phoneLockedProvider.notifier).state = false;
          toggleOverlay(value: true);
        })),
      ]);
    }
    final nativeDrag = !kIsWeb && !phone;
    final controls = PlayerControllerNavigation(
      enabled: controllerMode,
      controlsVisible: controlsVisible,
      primaryControl: _playControl,
      showControls: () => toggleOverlay(value: true),
      hideControls: () => toggleOverlay(value: false),
      dismissOverlay: () {
        if (!ref.read(subtitleOffsetVisibleProvider)) return false;
        ref.read(subtitleOffsetVisibleProvider.notifier).state = false;
        return true;
      },
      exitPlayer: () {
        if (ref.read(subtitleOffsetVisibleProvider)) {
          ref.read(subtitleOffsetVisibleProvider.notifier).state = false;
        } else {
          closePlayer();
        }
      },
      child: Listener(
        onPointerDown: (event) {
          _multiTouch = _activePointers.isNotEmpty;
          _swipe = null;
          _activePointers.add(event.pointer);
          timer.cancel();
        },
        onPointerUp: _endPointerInteraction,
        onPointerCancel: _endPointerInteraction,
        onPointerSignal: subtitleOffsetVisible ? null : setVolume,
        child: InputHandler(
          autoFocus: true,
          keyMap: ref.watch(videoPlayerSettingsProvider.select((value) => value.currentShortcuts)),
          keyMapResult: _onKey,
          onKeyEvent: isDesktop && speedBoostEnabled
              ? (node, event) {
                  if (event.logicalKey == LogicalKeyboardKey.space) {
                    return _handleSpacebarEvent(event);
                  }
                  return KeyEventResult.ignored;
                }
              : null,
          child: PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop) {
                if (ref.read(subtitleOffsetVisibleProvider)) {
                  ref.read(subtitleOffsetVisibleProvider.notifier).state = false;
                } else {
                  closePlayer();
                }
              }
            },
            child: MouseRegion(
              cursor: showOverlay || subtitleOffsetVisible ? SystemMouseCursors.basic : SystemMouseCursors.none,
              // Touch browsers may emit enter/exit around a tap. Only an
              // actual mouse in pointer mode owns hover visibility.
              onExit: (event) {
                if (!controllerMode &&
                    _isMouseHover(event) &&
                    _activePointers.isEmpty &&
                    ModalRoute.of(context)?.isCurrent != false) {
                  toggleOverlay(value: false);
                }
              },
              onEnter: (event) {
                if (_isMouseHover(event)) toggleOverlay(value: true);
              },
              onHover: (event) {
                if (_isMouseHover(event)) toggleOverlay(value: true);
              },
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      supportedDevices: const {PointerDeviceKind.mouse, PointerDeviceKind.trackpad},
                      onDoubleTap: () => fullScreenHelper.toggleFullScreen(ref),
                      //better play/pause handling on Desktop (works with dragging on click)
                      onHorizontalDragDown: (details) => player.playOrPause(),
                      child: GestureDetector(
                        // Select recognizers from this event, including the
                        // first touch before Web's adaptive input mode rebuilds.
                        supportedDevices: _touchDevices,
                        behavior: HitTestBehavior.opaque,
                        onTap: () => toggleOverlay(),
                        onDoubleTapDown: _handleDoubleTapDown,
                        onDoubleTap: _handleDoubleTapSeek,
                        onLongPressStart: _handleLongPressStart,
                        onLongPressEnd: _handleLongPressEnd,
                        // Native display brightness/system volume plugins
                        // have no browser implementation.
                        onVerticalDragStart: nativeDrag ? _handleVerticalDragStart : null,
                        onVerticalDragUpdate: nativeDrag ? _handleVerticalDragUpdate : null,
                        onVerticalDragEnd: nativeDrag ? _handleVerticalDragEnd : null,
                        child: phone ? _phoneSwipeSurface() : const SizedBox.expand(),
                      ),
                    ),
                  ),
                  if (!usesPortraitPlayer(MediaQuery.sizeOf(context)))
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          duration: fadeDuration,
                          opacity: controlsVisible ? 1 : 0,
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0xBA000000), Color(0x15000000), Color(0x19000000), Color(0xDA000000)],
                                stops: [0, .34, .57, 1],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (subtitleWidget != null) subtitleWidget,
                  ExcludeFocus(
                    excluding: !controlsVisible,
                    child: IgnorePointer(
                      ignoring: !controlsVisible,
                      child: AnimatedOpacity(
                        duration: fadeDuration,
                        opacity: controlsVisible ? 1 : 0,
                        child: LayoutBuilder(builder: _cinemaControls),
                      ),
                    ),
                  ),
                  VideoPlayerSeekIndicator(controller: _seekController),
                  const VideoPlayerVolumeIndicator(),
                  const VideoPlayerBrightnessIndicator(),
                  const VideoPlayerSpeedIndicator(),
                  const VideoPlayerSubtitleOffsetIndicator(),
                  const VideoPlayerScreenshotIndicator(),
                  SegmentSkipOverlay(onInteraction: resetTimer),
                  const Positioned.fill(child: SubtitleOffsetOverlay()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return MediaQuery(data: _stableMediaQuery(context), child: controls);
  }

  MediaQueryData _stableMediaQuery(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final current = mediaQuery.viewPadding;
    if (_stablePaddingOrientation != mediaQuery.orientation) {
      _stablePaddingOrientation = mediaQuery.orientation;
      _stablePadding = current;
    } else {
      _stablePadding = EdgeInsets.fromLTRB(
        math.max(_stablePadding.left, current.left),
        math.max(_stablePadding.top, current.top),
        math.max(_stablePadding.right, current.right),
        math.max(_stablePadding.bottom, current.bottom),
      );
    }
    return mediaQuery.copyWith(padding: _stablePadding, viewPadding: _stablePadding);
  }

  Widget _cinemaControls(BuildContext context, BoxConstraints constraints) {
    final size = constraints.biggest;
    final safe = MediaQuery.paddingOf(context);
    final portrait = usesPortraitPlayer(size);
    final large = size.width >= 1024 && size.height >= 540;
    final compact = size.height < 435;
    final inset = math.min(size.width * .047, 84.0);
    final gutter = math.max(inset, math.max(safe.left, safe.right) + 8);
    // On narrow split screens, keep the toolbar buttons rather than mirroring
    // a large one-sided cutout into the opposite edge.
    final horizontal = size.width - 2 * gutter < 280
        ? EdgeInsets.only(left: safe.left + 8, right: safe.right + 8)
        : EdgeInsets.symmetric(horizontal: gutter);
    final bottom = safe.bottom + (compact ? 8 : (size.height * .035).clamp(12.0, 40.0));
    final portraitHeight = size.height * .55 - bottom;
    final compactPortrait = portraitHeight < 310 || MediaQuery.textScalerOf(context).scale(16) > 23;
    final header = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // StatusBanners already accounts for the system bar on mobile.
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: safe.top),
          child: const DefaultTitleBar(),
        ),
        Padding(
          padding: horizontal.copyWith(top: compact ? 4 : (size.height * .024).clamp(6.0, 28.0)),
          child: _header(portrait, large, size.width - horizontal.horizontal),
        ),
      ],
    );
    final transport = Padding(
      padding: horizontal,
      child: _transport(large: large),
    );
    final landscapeFooter = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _timeline(large),
        SizedBox(height: compact ? 0 : 6),
        _toolbar(),
      ],
    );
    // With browser chrome or a split window there may not be room for
    // three button rows plus the timeline. Keep them in one scroll view.
    final scrollControls = size.height - safe.vertical < 224;
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: JmsCinematicStyle.ice,
          onPrimary: JmsCinematicStyle.canvasColor,
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white38,
            focusColor: Colors.white30,
          ).copyWith(side: theme.iconButtonTheme.style?.side),
        ),
        iconTheme: theme.iconTheme.copyWith(color: Colors.white),
        sliderTheme: theme.sliderTheme.copyWith(trackHeight: 5),
      ),
      child: scrollControls
          ? SingleChildScrollView(
              primary: false,
              child: Column(
                children: [
                  header,
                  SizedBox(height: kMinInteractiveDimension, child: transport),
                  Padding(
                    key: _bottomControlsKey,
                    padding: horizontal.copyWith(bottom: bottom),
                    child: landscapeFooter,
                  ),
                ],
              ),
            )
          : CustomMultiChildLayout(
              delegate: _PlayerLayout(),
              children: [
                LayoutId(id: _PlayerBand.header, child: header),
                if (!portrait) LayoutId(id: _PlayerBand.transport, child: transport),
                LayoutId(
                  id: _PlayerBand.footer,
                  child: SingleChildScrollView(
                    key: _bottomControlsKey,
                    primary: false,
                    reverse: true,
                    child: Padding(
                      padding: horizontal.copyWith(bottom: bottom),
                      child: portrait
                          ? ConstrainedBox(
                              constraints: BoxConstraints(minHeight: math.max(256.0, portraitHeight)),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _title(
                                          large: !compactPortrait,
                                          short: compactPortrait && portraitHeight < 310,
                                        ),
                                      ),
                                      _expandButton(),
                                    ],
                                  ),
                                  _timeline(false),
                                  _transport(portrait: true),
                                  _toolbar(portrait: true),
                                ],
                              ),
                            )
                          : landscapeFooter,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _header(bool portrait, bool large, double width) {
    return Row(
      spacing: large ? 12 : 4,
      children: [
        IconButton(
          style: _glassButton,
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => minimizePlayer(context),
          icon: const Icon(IconsaxPlusLinear.arrow_down_1),
        ),
        if (!portrait)
          Expanded(
            child: _title(large: large, short: MediaQuery.sizeOf(context).height <= 320),
          )
        else
          const Spacer(),
        const SyncPlayButton(),
        const RemoteControlEntry(inPlayer: true),
        if (pipPlatformSupported && !portrait && width >= 440)
          IconButton(
            tooltip: context.localized.pictureInPictureTitle,
            onPressed: () async {
              final ok = await ref.read(pipManagerProvider).enter();
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(context.localized.pictureInPictureNotSupported)));
              }
            },
            icon: const Icon(IconsaxPlusLinear.screenmirroring),
          ),
        IconButton(tooltip: context.localized.stop, onPressed: closePlayer, icon: const Icon(Icons.stop_rounded)),
        IconButton(
          style: _glassButton,
          onPressed: () => showVideoPlayerOptions(context, () => minimizePlayer(context)),
          tooltip: context.localized.moreOptions,
          icon: const Icon(IconsaxPlusLinear.more),
        ),
      ],
    );
  }

  static final _glassButton = IconButton.styleFrom(
    backgroundColor: const Color(0x6611161B),
    foregroundColor: Colors.white,
    side: const BorderSide(color: Colors.white12),
    shape: const CircleBorder(),
  );

  Widget _title({required bool large, bool short = false}) => Consumer(
    builder: (context, ref, _) {
      final model = ref.watch(playBackModel);
      final item = model?.item;
      if (model == null) return const SizedBox.shrink();
      final title = item?.parentBaseModel.name ?? '';
      final episode = item?.label(context.localized);
      final rate = ref.watch(playbackRateProvider);
      final end = ref.watch(
        mediaPlaybackProvider.select(
          (state) =>
              DateTime.now()
                  .add(Duration(milliseconds: (state.duration - state.position).inMilliseconds ~/ rate))
                  .millisecondsSinceEpoch ~/
              60000,
        ),
      );
      final details = [
        if (episode != title) episode,
        model.label(context),
        item?.streamModel?.mediaInfoTag,
        context.localized.endsAt(DateTime.fromMillisecondsSinceEpoch(end * 60000)),
      ].nonNulls.where((value) => value.isNotEmpty).join('  ·  ');
      return Tooltip(
        message: details,
        child: InkWell(
          onTap: () => showVideoPlaybackInformation(context),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title.isNotEmpty)
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white, fontSize: large ? 23 : 17, fontWeight: FontWeight.w700),
                  ),
                if (!short || title.isEmpty)
                  Text(
                    details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white70, fontSize: large ? 15 : 12, fontWeight: FontWeight.w500),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _expandButton() {
    if ((kIsWeb || AdaptiveLayout.of(context).isDesktop) && fullScreenHelper.canToggleFullScreen) {
      return const FullScreenButton();
    }
    // The portrait player reserves space below the picture. Reveal the full
    // viewport without forcing rotation or cropping the user's chosen fit.
    if (usesPortraitPlayer(MediaQuery.sizeOf(context))) {
      return IconButton(
        tooltip: context.localized.fullScreen,
        onPressed: () => toggleOverlay(value: false),
        icon: const Icon(Icons.fullscreen_rounded, size: 29),
      );
    }
    if (kIsWeb || AdaptiveLayout.of(context).isDesktop) return const SizedBox.shrink();
    final phone = ref.watch(playbackOrientationProvider).isAndroidPhone;
    final fill = phone ? ref.watch(phoneZoomProvider) == PhoneZoom.fill
        : ref.watch(videoPlayerSettingsProvider.select((settings) => settings.fillScreen));
    return IconButton(
      tooltip: context.localized.videoScalingFill,
      onPressed: () {
        if (phone) {
          ref.read(phonePlayerPreferencesProvider.notifier).setZoom(
            ref.read(playBackModel)?.item.id, fill ? PhoneZoom.original : PhoneZoom.fill,
          );
        } else {
          ref.read(videoPlayerSettingsProvider.notifier).setFillScreen(!fill, context: context);
        }
      },
      icon: Icon(fill ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, size: 29),
    );
  }

  Widget _transport({bool portrait = false, bool large = false}) => LayoutBuilder(
    builder: (context, constraints) {
      final playing = ref.watch(mediaPlaybackProvider.select((state) => state.playing));
      final previous = ref.watch(playBackModel.select((state) => state?.previousVideo));
      final next = ref.watch(playBackModel.select((state) => state?.nextVideo));
      final episodes = previous != null || next != null;
      final widthLimit = episodes
          ? math.max(kMinInteractiveDimension, constraints.maxWidth - 176)
          : constraints.maxWidth;
      final size = math.min(large ? 94.0 : 70.0, math.min(constraints.maxHeight, widthLimit));
      final skip = math.min(large ? 72.0 : 54.0, size);
      final gap = large
          ? 38.0
          : portrait
          ? 32.0
          : 26.0;
      final compact = constraints.maxWidth < 360 && episodes;
      final spacing = math.max(
        0.0,
        math.min(gap, (constraints.maxWidth - size - 2 * skip - (episodes ? 96 : 0)) / (episodes ? 4 : 2)),
      );
      final hand = ref.watch(playbackOrientationProvider).isAndroidPhone
          ? ref.watch(phonePlayerPreferencesProvider.select((s) => s.hand)) : PhoneHand.center;
      return Row(
        mainAxisAlignment: switch (hand) {
          PhoneHand.left => MainAxisAlignment.start,
          PhoneHand.right => MainAxisAlignment.end,
          _ => MainAxisAlignment.center,
        },
        spacing: spacing,
        children: [
          if (episodes) SizedBox(width: compact ? 40 : 48, child: previous == null ? null : previousButton),
          seekButton(ref, forward: false, dimension: compact ? 48 : skip, portrait: portrait),
          AnimatedScale(
            scale: showOverlay ? 1 : .94,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: IconButton(
              focusNode: _playControl,
              style:
                  IconButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: JmsCinematicStyle.canvasColor,
                    shape: const CircleBorder(),
                    fixedSize: Size.square(size),
                    padding: EdgeInsets.zero,
                    focusColor: JmsCinematicStyle.ice,
                  ).copyWith(
                    side: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.focused)
                          ? const BorderSide(color: Colors.white, width: 3, strokeAlign: 3)
                          : BorderSide.none,
                    ),
                  ),
              iconSize: size * .48,
              onPressed: () {
                ref.read(videoPlayerProvider).playOrPause();
                resetTimer();
              },
              tooltip: context.localized.playPause,
              icon: Icon(playing ? IconsaxPlusBold.pause : IconsaxPlusBold.play),
            ),
          ),
          seekButton(ref, forward: true, dimension: compact ? 48 : skip, portrait: portrait),
          if (episodes) SizedBox(width: compact ? 40 : 48, child: next == null ? null : nextVideoButton),
        ],
      );
    },
  );

  Widget _timeline(bool large) => Consumer(
    builder: (context, ref, _) {
      final media = ref.watch(mediaPlaybackProvider);
      final itemId = ref.watch(playBackModel.select((state) => (state?.item.id, state?.playbackInfo?.playSessionId)));
      final style = TextStyle(
        color: Colors.white,
        fontSize: large ? 17 : 14,
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      Widget time(String value) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .23),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value, style: style, maxLines: 1),
        ),
      );
      return Row(
        spacing: large ? 16 : 10,
        children: [
          time(media.position.readAbleDuration),
          Expanded(
            child: SizedBox(
              height: large ? 44 : 36,
              child: VideoProgressBar(
                key: ValueKey(itemId),
                duration: media.duration,
                position: media.position,
                buffer: media.buffer,
                buffering: media.buffering,
                timerReset: resetTimer,
                onPositionChanged: (position) => ref.read(videoPlayerProvider).seek(position),
              ),
            ),
          ),
          time('-${(media.duration - media.position).readAbleDuration}'),
        ],
      );
    },
  );

  Widget _toolbar({bool portrait = false}) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final spacious = width >= 750;
      final desktop = AdaptiveLayout.of(context).isDesktop || inputDevice == InputDevice.pointer;
      final model = ref.watch(playBackModel);
      final audio = model?.mediaStreams?.currentAudioStream?.language;
      final speed = ref.watch(playbackRateProvider);
      final speedText = '$speed×';

      Widget action(String label, IconData icon, VoidCallback? onPressed, {String? value}) {
        if (portrait) {
          return TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white38,
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 11),
            ),
            onPressed: onPressed,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Icon(icon, size: 23),
                Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          );
        }
        if (!spacious) return IconButton(tooltip: label, icon: Icon(icon), onPressed: onPressed);
        return Tooltip(
          message: label,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white38,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: onPressed,
            icon: Icon(icon, size: 24),
            label: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width >= 900 ? 118 : 80),
              child: Text(
                value ?? label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
              ),
            ),
          ),
        );
      }

      final chapters = ChapterNavigationControls(
        showArrows: !portrait && width >= 384,
        menuBuilder: (open) => action(context.localized.chapter(2), Icons.format_list_bulleted_rounded, open),
      );
      final audioButton = action(
        context.localized.audio(1),
        IconsaxPlusLinear.audio_square,
        () => showAudioSelection(context),
        value: audio?.isNotEmpty == true ? audio!.capitalize() : null,
      );
      final subtitles = action(
        context.localized.subtitles,
        IconsaxPlusLinear.subtitle,
        () => showSubSelection(context),
        value: primarySubtitleLabel(
          context,
          model,
          ref.watch(videoPlayerProvider),
          ref.watch(primarySubtitleSelectionProvider),
        ),
      );
      if (portrait) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: JmsCinematicStyle.panelColor,
            borderRadius: BorderRadius.circular(34),
            border: Border.all(color: Colors.white12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Row(
              children: [
                Expanded(child: chapters),
                Expanded(child: audioButton),
                Expanded(child: subtitles),
                Expanded(child: action(context.localized.speed, Icons.speed_rounded, () => showPlaybackSpeed(context))),
              ],
            ),
          ),
        );
      }
      return Row(
        children: [
          if (model?.chapters?.isNotEmpty == true) chapters,
          if (desktop && width >= 900) VideoVolumeSlider(onChanged: resetTimer),
          const Spacer(),
          if (width >= 980 && AdaptiveLayout.viewSizeOf(context) >= ViewSize.desktop) const SubtitleOffsetButton(),
          if (width >= 600 && model?.bitRateOptions.isNotEmpty == true && ref.read(videoPlayerProvider).hasPlayer)
            IconButton(
              tooltip: context.localized.qualityOptionsTitle,
              onPressed: () => openQualityOptions(context),
              icon: const Icon(IconsaxPlusLinear.speedometer),
            ),
          if (width < 264)
            action(context.localized.speed, Icons.speed_rounded, () => showPlaybackSpeed(context))
          else
            Tooltip(
              message: context.localized.playbackRate,
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  fixedSize: const Size(72, 48),
                ),
                onPressed: () => showPlaybackSpeed(context),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(speedText, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          audioButton,
          subtitles,
          _expandButton(),
        ],
      );
    },
  );

  Widget get previousButton {
    return Consumer(
      builder: (context, ref, child) {
        final previousVideo = ref.watch(playBackModel.select((value) => value?.previousVideo));
        return Tooltip(
          message: previousVideo?.detailedName(context.localized) ?? "",
          textAlign: TextAlign.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
          ),
          textStyle: Theme.of(context).textTheme.labelLarge,
          child: IconButton(
            onPressed: loadPreviousVideo(ref, video: previousVideo),
            iconSize: AdaptiveLayout.viewSizeOf(context) == ViewSize.phone ? 24 : 30,
            icon: const Icon(IconsaxPlusLinear.backward),
          ),
        );
      },
    );
  }

  Function()? loadPreviousVideo(WidgetRef ref, {ItemBaseModel? video}) {
    final previousVideo = video ?? ref.read(playBackModel.select((value) => value?.previousVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    return previousVideo != null && !buffering ? () => ref.read(playbackModelHelper).loadNewVideo(previousVideo) : null;
  }

  Widget get nextVideoButton {
    return Consumer(
      builder: (context, ref, child) {
        final nextVideo = ref.watch(playBackModel.select((value) => value?.nextVideo));
        return Tooltip(
          message: nextVideo?.detailedName(context.localized) ?? "",
          textAlign: TextAlign.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
          ),
          textStyle: Theme.of(context).textTheme.labelLarge,
          child: IconButton(
            onPressed: loadNextVideo(ref, video: nextVideo),
            iconSize: AdaptiveLayout.viewSizeOf(context) == ViewSize.phone ? 24 : 30,
            icon: const Icon(IconsaxPlusLinear.forward),
          ),
        );
      },
    );
  }

  Function()? loadNextVideo(WidgetRef ref, {ItemBaseModel? video}) {
    final nextVideo = video ?? ref.read(playBackModel.select((value) => value?.nextVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    return nextVideo != null && !buffering ? () => ref.read(playbackModelHelper).loadNewVideo(nextVideo) : null;
  }

  Widget seekButton(WidgetRef ref, {required bool forward, required double dimension, required bool portrait}) {
    final settings = ref.read(userProvider)?.userSettings;
    final seconds = (forward ? settings?.skipForwardDuration : settings?.skipBackDuration)?.inSeconds ?? 30;
    final label = forward ? seconds.toString() : '-$seconds';
    final size = dimension * .63;
    return IconButton(
      onPressed: () => forward ? seekForward(ref, seconds: seconds) : seekBack(ref, seconds: seconds),
      tooltip: label,
      style: _glassButton.copyWith(
        fixedSize: WidgetStatePropertyAll(Size.square(dimension)),
        backgroundColor: portrait ? const WidgetStatePropertyAll(Colors.transparent) : null,
        side: portrait ? const WidgetStatePropertyAll(BorderSide.none) : null,
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      ),
      iconSize: size,
      icon: SizedBox.square(
        dimension: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform.flip(
              flipX: forward,
              child: Icon(IconsaxPlusBroken.refresh, size: size),
            ),
            Padding(
              padding: EdgeInsets.all(size * 0.2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  seconds.toString(),
                  maxLines: 1,
                  style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void skipToSegmentEnd(MediaSegment? mediaSegment, String? segmentId) {
    final playback = ref.read(mediaPlaybackProvider);
    final player = ref.read(videoPlayerProvider);
    final sync = ref.read(syncPlayProvider);
    if (mediaSegment != null &&
        mediaSegment.inRange(playback.position) &&
        SegmentSkipPolicy.validSegments(ref.read(playBackModel)?.mediaSegments?.segments ?? const [],
            duration: playback.duration).contains(mediaSegment) &&
        segmentSkipCanSeek(sync.room,
            wrapperActive: player.syncPlayActive,
            busy: sync.busy || sync.leavePending || sync.preparingPlayback || sync.recoveryActive)) {
      resetTimer();
      ref.read(segmentSkipSessionProvider).policy.markSkipped(mediaSegment);
      player.seek(mediaSegment.end);
    }
  }

  void seekBack(WidgetRef ref, {int seconds = 15}) {
    _seek(ref, -seconds);
  }

  void seekForward(WidgetRef ref, {int seconds = 15}) {
    _seek(ref, seconds);
  }

  void _seek(WidgetRef ref, int seconds) {
    final mediaPlayback = ref.read(mediaPlaybackProvider);
    resetTimer();
    final newPosition = (mediaPlayback.position.inSeconds + seconds).clamp(0, mediaPlayback.duration.inSeconds);
    ref.read(videoPlayerProvider).seek(Duration(seconds: newPosition));
  }

  void stepBack(WidgetRef ref) {
    _step(ref, -1);
  }

  void stepForward(WidgetRef ref) {
    _step(ref, 1);
  }

  void _step(WidgetRef ref, int frames) {
    final mediaPlayback = ref.read(mediaPlaybackProvider);
    final framerate = ref.read(playBackModel.select((value) => value?.mediaStreams?.videoStreams.first.frameRate));
    if (framerate == null || framerate == 0) return;

    final step = ((1000000.0 / framerate) * frames).round();
    resetTimer();
    final newPosition = (mediaPlayback.position.inMicroseconds + step).clamp(0, mediaPlayback.duration.inMicroseconds);
    ref.read(videoPlayerProvider).seek(Duration(microseconds: newPosition));
  }

  void seekBackWithIndicator() {
    _seekController.seekBack();
  }

  void seekForwardWithIndicator() {
    _seekController.seekForward();
  }

  void toggleOverlay({bool? value}) {
    final visible = value ?? !showOverlay;
    final changed = showOverlay != visible;
    if (changed) setState(() => showOverlay = visible);
    if (visible) {
      resetTimer();
    } else {
      timer.cancel();
    }
    if (!changed) return;
    widget.onOverlayChanged?.call(visible);

    final desiredMode = showOverlay ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky;

    if (_currentSystemUiMode != desiredMode) {
      _currentSystemUiMode = desiredMode;
      SystemChrome.setEnabledSystemUIMode(desiredMode, overlays: []);
    }

    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
    ));
  }

  Future<void> minimizePlayer(BuildContext context) async {
    await clearOverlaySettings();
    if (!context.mounted) return;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.minimized));
    Navigator.of(context).pop();
  }

  void resetTimer() {
    if (!mounted || !showOverlay || !_routeIsCurrent || _activePointers.isNotEmpty) {
      timer.cancel();
      return;
    }
    timer.reset();
  }

  bool _isMouseHover(PointerEvent event) => event.kind == PointerDeviceKind.mouse && inputDevice == InputDevice.pointer;

  void _endPointerInteraction(PointerEvent event) {
    if (event is PointerCancelEvent) _swipe = null;
    _activePointers.remove(event.pointer);
    if (_activePointers.isEmpty && showOverlay) resetTimer();
  }

  Future<void> closePlayer() async {
    await clearOverlaySettings();
    if (!mounted) return;
    ref.read(videoPlayerProvider).stop();
    await WidgetsBinding.instance.endOfFrame;
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> clearOverlaySettings() async {
    toggleOverlay(value: true);
    timer.cancel();
    if (kIsWeb) {
      await fullScreenHelper.closeFullScreen(ref);
    } else if (inputDevice != InputDevice.pointer) {
      ScreenBrightness().resetApplicationScreenBrightness();
    } else {
      disableFullScreen();
    }

    if (!mounted) return;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: ref.read(clientSettingsProvider.select((value) => value.statusBarBrightness(context))),
    ));
    timer.cancel();
  }

  Future<void> disableFullScreen() async {
    resetTimer();
    if (kIsWeb || (AdaptiveLayout.of(context).isDesktop && defaultTargetPlatform != TargetPlatform.macOS)) {
      await fullScreenHelper.closeFullScreen(ref);
    }
  }

  void setVolume(PointerEvent event) {
    if (event is PointerScrollEvent) {
      resetTimer();
      if (event.scrollDelta.dy > 0) {
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(-5);
      } else {
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(5);
      }
    }
  }

  void _activateSpeedBoost() {
    if (_speedBoostActive || ref.read(videoPlayerProvider).syncPlayActive) return;

    final settings = ref.read(videoPlayerSettingsProvider);
    if (!settings.enableSpeedBoost) return;

    _originalSpeed = ref.read(playbackRateProvider);
    _speedBoostActive = true;
    ref.read(videoPlayerProvider).setSpeed(settings.speedBoostRate);
    ref.read(playbackRateProvider.notifier).state = settings.speedBoostRate;
  }

  void _deactivateSpeedBoost() {
    if (!_speedBoostActive) return;

    _speedBoostActive = false;
    if (_originalSpeed != null) {
      ref.read(videoPlayerProvider).setSpeed(_originalSpeed!);
      ref.read(playbackRateProvider.notifier).state = _originalSpeed!;
      _originalSpeed = null;
    }
  }

  // --- Keyboard Speed Boost Handler (Desktop) ---

  KeyEventResult _handleSpacebarEvent(KeyEvent event) {
    resetTimer();
    if (event is KeyDownEvent) {
      return KeyEventResult.handled;
    } else if (event is KeyRepeatEvent) {
      final isPlaying = ref.read(mediaPlaybackProvider.select((value) => value.playing));
      if (isPlaying) {
        _activateSpeedBoost();
      }
      return KeyEventResult.handled;
    } else if (event is KeyUpEvent) {
      if (_speedBoostActive) {
        _deactivateSpeedBoost();
      } else {
        ref.read(videoPlayerProvider).playOrPause();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // --- Touch Gesture Handlers (Mobile) ---

  void _handleDoubleTapDown(TapDownDetails details) {
    final doubleTapSeekEnabled = ref.read(videoPlayerSettingsProvider.select((value) => value.enableDoubleTapSeek));
    if (doubleTapSeekEnabled) {
      _doubleTapPosition = details.globalPosition;
    }
  }

  void _handleDoubleTapSeek() {
    final doubleTapSeekEnabled = ref.read(videoPlayerSettingsProvider.select((value) => value.enableDoubleTapSeek));
    if (!doubleTapSeekEnabled) return;

    final screenWidth = MediaQuery.sizeOf(context).width;
    final tapX = _doubleTapPosition?.dx ?? screenWidth / 2;
    final zoneThird = screenWidth / 3;

    if (tapX < zoneThird) {
      seekBackWithIndicator();
    } else if (tapX > zoneThird * 2) {
      seekForwardWithIndicator();
    } else {
      ref.read(videoPlayerProvider).playOrPause();
    }
    _doubleTapPosition = null;
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    final settings = ref.read(videoPlayerSettingsProvider);
    final isPlaying = ref.read(mediaPlaybackProvider.select((value) => value.playing));
    if (settings.enableSpeedBoost && isPlaying) {
      _activateSpeedBoost();
    }
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    _deactivateSpeedBoost();
  }

  Widget _phoneSwipeSurface() {
    if (!ref.watch(videoPlayerSettingsProvider.select((s) => s.enableEdgeGestures))) {
      return const SizedBox.expand();
    }
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        _PhoneLevelRecognizer: GestureRecognizerFactoryWithHandlers<_PhoneLevelRecognizer>(
          () => _PhoneLevelRecognizer(() => !_multiTouch),
          (drag) => drag
            ..onUpdate = _handleVerticalDragUpdate
            ..onEnd = _handleVerticalDragEnd
            ..onCancel = (() => _swipe = null)
            ..onStart = (details) => _handleVerticalDragStart(details, phone: true),
        ),
      },
      child: const SizedBox.expand(),
    );
  }

  Future<void> _handleVerticalDragStart(DragStartDetails details, {bool phone = false}) async {
    final settings = ref.read(videoPlayerSettingsProvider);
    if (!settings.enableEdgeGestures || _multiTouch) return;

    final size = MediaQuery.sizeOf(context);
    final y = details.localPosition.dy;
    final insets = MediaQuery.systemGestureInsetsOf(context);
    final top = phone ? math.max(8.0, insets.top) : size.height * 0.1;
    final bottom = phone ? math.max(8.0, insets.bottom) : size.height * 0.1;
    if (y < top || y > size.height - bottom) return;

    final preferences = phone ? ref.read(phonePlayerPreferencesProvider) : null;
    if (preferences != null && !preferences.accepts(details.localPosition.dx, size.width)) return;
    final isLeft = details.localPosition.dx < size.width / 2;
    final isBrightness = settings.reverseEdgeGestures ? !isLeft : isLeft;
    final swipe = _swipe = _LevelSwipe(isBrightness, size.height * (preferences == null ? 0.7 : 0.55 / preferences.sensitivity));
    try {
      if (isBrightness) {
        swipe.level = settings.screenBrightness ?? (phone ? await ScreenBrightness().application : 1.0);
      } else {
        swipe.level = {TargetPlatform.android, TargetPlatform.iOS}.contains(defaultTargetPlatform)
            ? await VolumeController.instance.getVolume()
            : settings.volume / 100;
      }
    } on PlatformException {
      if (identical(_swipe, swipe)) _swipe = null;
      return;
    } on MissingPluginException {
      if (identical(_swipe, swipe)) _swipe = null;
      return;
    }
    if (!mounted || !identical(_swipe, swipe)) return;
    // A quick flick can end before the native level read completes.
    if (phone && swipe.pending != 0 && ref.read(videoPlayerSettingsProvider).enableEdgeGestures) {
      _applySwipe(swipe, swipe.pending);
    }
    if (swipe.ended) _swipe = null;
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    final swipe = _swipe;
    if (swipe == null) return;
    final delta = -details.primaryDelta! / swipe.travel;
    if (swipe.level == null) {
      swipe.pending += delta;
    } else {
      _applySwipe(swipe, delta);
    }
  }

  void _applySwipe(_LevelSwipe swipe, double delta) {
    final newValue = (swipe.level! + delta).clamp(0.0, 1.0);
    if (newValue == swipe.level) return;
    swipe.level = newValue;
    if (swipe.brightness) {
      ref.read(videoPlayerSettingsProvider.notifier).setScreenBrightness(newValue);
    } else {
      ref.read(videoPlayerSettingsProvider.notifier).setVolume(newValue * 100);
    }
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    _swipe?.ended = true;
    if (_swipe?.level != null) _swipe = null;
  }

  void _toggleSubtitles() {
    final playbackModel = ref.read(playBackModel);
    final player = ref.read(videoPlayerProvider);
    final subStreams = playbackModel?.subStreams;

    if (subStreams == null || subStreams.isEmpty) return;

    // Filter out the "off" track (index == -1)
    final availableSubtitles = subStreams.where((s) => s.index != -1).toList();
    if (availableSubtitles.isEmpty) return;

    final selection = ref.read(primarySubtitleSelectionProvider);
    final currentIndex = selection.isFor(playbackModel, player)
        ? selection.appliedIndex ?? -1
        : playbackModel?.mediaStreams?.defaultSubStreamIndex ?? -1;
    if (currentIndex != -1) {
      // Subtitles are ON -> Turn OFF and remember this index
      _lastSelectedSubtitleIndex = currentIndex;
      _setSubtitleTrack(SubStreamModel.no());
    } else {
      // Subtitles are OFF -> Turn ON
      if (_lastSelectedSubtitleIndex != null) {
        // Use the last selected index
        final lastSub = subStreams.firstWhere(
          (s) => s.index == _lastSelectedSubtitleIndex,
          orElse: () => availableSubtitles.first,
        );
        _setSubtitleTrack(lastSub);
      } else if (availableSubtitles.length == 1) {
        // If only one subtitle is available, just use it
        _setSubtitleTrack(availableSubtitles.first);
      } else {
        // Multiple subtitles and no last selection -> Show selection dialog
        showSubSelection(context).then((_) {
          if (!mounted) return;
          final newModel = ref.read(playBackModel);
          final selectedIndex = newModel?.mediaStreams?.defaultSubStreamIndex;
          if (selectedIndex != null && selectedIndex != -1) {
            _lastSelectedSubtitleIndex = selectedIndex;
          }
        });
      }
    }
  }

  void _setSubtitleTrack(SubStreamModel subModel) async {
    final controller = ref.read(primarySubtitleSelectionProvider.notifier);
    final result = await controller.select(subModel);
    if (mounted) showPrimarySubtitleSelectionNotice(context, result);
  }

  bool _onKey(VideoHotKeys value) {
    resetTimer();
    final mediaSegments = ref.read(playBackModel.select((value) => value?.mediaSegments));
    final position = ref.read(mediaPlaybackProvider).position;
    final playing = ref.read(mediaPlaybackProvider.select((value) => value.playing));
    final subtitlesEnabled = ref.read(playBackModel)?.mediaStreams?.defaultSubStreamIndex != null &&
        ref.read(playBackModel)!.mediaStreams!.defaultSubStreamIndex != -1;

    MediaSegment? segment = mediaSegments?.atPosition(position);

    final volume = ref.read(videoPlayerSettingsProvider.select((value) => value.volume));

    switch (value) {
      case VideoHotKeys.playPause:
        if (_speedBoostActive) {
          return false;
        }
        ref.read(videoPlayerProvider).playOrPause();
        return true;
      case VideoHotKeys.volumeUp:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(5);
        return true;
      case VideoHotKeys.volumeDown:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(-5);
        return true;
      case VideoHotKeys.speedUp:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedSpeed(0.1);
        return true;
      case VideoHotKeys.speedDown:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedSpeed(-0.1);
        return true;
      case VideoHotKeys.fullScreen:
        fullScreenHelper.toggleFullScreen(ref);
        return true;
      case VideoHotKeys.skipMediaSegment:
        if (segment != null) {
          skipToSegmentEnd(segment, null);
        }
        return true;
      case VideoHotKeys.exit:
        if (ref.read(subtitleOffsetVisibleProvider)) {
          ref.read(subtitleOffsetVisibleProvider.notifier).state = false;
          return true;
        }
        if (ModalRoute.of(context)?.isCurrent == true) {
          closePlayer();
          return true;
        }
        return false;

      case VideoHotKeys.mute:
        if (volume != 0) {
          previousVolume = volume;
        }
        ref.read(videoPlayerSettingsProvider.notifier).setVolume(volume == 0 ? (previousVolume ?? 100) : 0);
        return true;
      case VideoHotKeys.nextVideo:
        loadNextVideo(ref)?.call();
        return true;
      case VideoHotKeys.prevVideo:
        loadPreviousVideo(ref)?.call();
        return true;
      case VideoHotKeys.nextChapter:
        ref.read(videoPlayerSettingsProvider.notifier).nextChapter();
        return true;
      case VideoHotKeys.prevChapter:
        ref.read(videoPlayerSettingsProvider.notifier).prevChapter();
        return true;
      case VideoHotKeys.toggleSubtitles:
        _toggleSubtitles();
        return true;
      case VideoHotKeys.subtitleOffsetBackward:
        if (!subtitlesEnabled) return false;
        unawaited(ref.read(videoPlayerProvider).shiftSubtitleOffset(const Duration(milliseconds: -250)));
        return true;
      case VideoHotKeys.subtitleOffsetForward:
        if (!subtitlesEnabled) return false;
        unawaited(ref.read(videoPlayerProvider).shiftSubtitleOffset(const Duration(milliseconds: 250)));
        return true;
      case VideoHotKeys.seekForwardInstant:
        final seekForwardSeconds =
            ref.read(userProvider.select((value) => value?.userSettings?.skipForwardDuration.inSeconds ?? 30));
        seekForward(ref, seconds: seekForwardSeconds);
        return true;
      case VideoHotKeys.seekBackInstant:
        final seekBackSeconds =
            ref.read(userProvider.select((value) => value?.userSettings?.skipBackDuration.inSeconds ?? 30));
        seekBack(ref, seconds: seekBackSeconds);
        return true;
      case VideoHotKeys.stepForward:
        playing ? ref.read(videoPlayerProvider).playOrPause() : stepForward(ref);
        return true;
      case VideoHotKeys.stepBack:
        playing ? ref.read(videoPlayerProvider).playOrPause() : stepBack(ref);
        return true;
      default:
        return false;
    }
  }
}
