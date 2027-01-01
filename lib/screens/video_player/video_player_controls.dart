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
import 'package:jms/screens/video_player/components/player_controls_fade.dart';
import 'package:jms/screens/video_player/components/segment_skip_overlay.dart';
import 'package:jms/widgets/shared/remote_control_entry.dart';
import 'package:jms/screens/video_player/components/video_player_adjustment_indicator.dart';
import 'package:jms/screens/video_player/components/video_player_options_sheet.dart';
import 'package:jms/screens/video_player/components/subtitle_offset_dialog.dart';
import 'package:jms/screens/video_player/components/syncplay_dialog.dart';
import 'package:jms/screens/video_player/components/video_player_quality_controls.dart';
import 'package:jms/screens/video_player/components/video_player_screenshot_indicator.dart';
import 'package:jms/screens/video_player/components/video_player_seek_indicator.dart';
import 'package:jms/screens/video_player/components/video_progress_bar.dart';
import 'package:jms/screens/video_player/components/video_volume_slider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/duration_extensions.dart';
import 'package:jms/util/input_handler.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/string_extensions.dart';
import 'package:jms/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:jms/wrappers/pip_manager.dart';

bool usesPortraitPlayer(Size size) => size.height >= 535 && size.height > size.width * 1.42;

// The title, full-screen button and transport share the lower portrait band.
const _portraitControlsFraction = .55;

double _footerGap(double height, double inset) =>
    inset + (height < 435 ? 8 : (height * .035).clamp(12.0, 40.0));

class _LandscapeShade extends StatelessWidget {
  const _LandscapeShade();

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final gap = _footerGap(height, MediaQuery.paddingOf(context).bottom);
    // Preserve the caption line above the phone gesture area. On desktops
    // the footer gap is part of the toolbar and stays shaded to the edge.
    final captions = !AdaptiveLayout.of(context).hasDesktopViewport && gap >= 16 && height >= 300 && gap <= height * .18;
    const header = [Color(0xBA000000), Color(0x15000000), Color(0x19000000)];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: captions
              ? const [...header, Color(0x9E000000), Color(0xAD000000), Color(0x1C000000), Color(0x14000000)]
              : const [...header, Color(0xDA000000)],
          stops: captions
              ? [0, .34, .57, .73, 1 - (gap + kMinInteractiveDimension / 2) / height, 1 - .75 * gap / height, 1]
              : const [0, .34, .57, 1],
        ),
      ),
    );
  }
}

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

enum _PlayerBand { header, transport, footer, preview }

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
    if (hasChild(_PlayerBand.preview)) {
      // The preview follows the space left by the actual controls. It must
      // never consume height or change the slider's position during a drag.
      final room = math.max(0.0, footerTop - header.height);
      layoutChild(_PlayerBand.preview, BoxConstraints.tight(Size(size.width, room)));
      positionChild(_PlayerBand.preview, Offset(0, header.height));
    }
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
  final LayerLink _portraitPreview = LayerLink();
  final LayerLink _segmentCard = LayerLink();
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
    final viewport = MediaQuery.sizeOf(context);
    final portrait = usesPortraitPlayer(viewport);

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
    final stableMedia = _stableMediaQuery(context);
    final controls = PlayerControllerNavigation(
      enabled: controllerMode,
      active: !widget.nextUpVisible || subtitleOffsetVisible,
      controlsVisible: controlsVisible || subtitleOffsetVisible,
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
                  if (!portrait)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          duration: InterfaceMotion.of(context, quick: controlsVisible),
                          curve: Curves.easeOutCubic,
                          opacity: controlsVisible ? 1 : 0,
                          child: const _LandscapeShade(),
                        ),
                      ),
                    ),
                  if (subtitleWidget != null) subtitleWidget,
                  PlayerControlsFade(
                    visible: controlsVisible,
                    child: LayoutBuilder(builder: _cinemaControls),
                  ),
                  VideoPlayerSeekIndicator(controller: _seekController),
                  const VideoPlayerAdjustmentIndicator(),
                  const VideoPlayerScreenshotIndicator(),
                  SegmentSkipOverlay(
                    onInteraction: resetTimer,
                    focusPrompt: !widget.nextUpVisible && !subtitleOffsetVisible,
                    reservedBottom: portrait ? viewport.height * _portraitControlsFraction : 0,
                    cardBounds: portrait ? _segmentCard : null,
                  ),
                  const Positioned.fill(child: SubtitleOffsetOverlay()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return MediaQuery(data: stableMedia, child: controls);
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
    final bottom = _footerGap(size.height, safe.bottom);
    final portraitHeight = size.height * _portraitControlsFraction - bottom;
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
                if (portrait)
                  LayoutId(id: _PlayerBand.preview, child: CompositedTransformTarget(link: _portraitPreview))
                else
                  LayoutId(id: _PlayerBand.transport, child: transport),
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
                                  _timeline(false, preview: _portraitPreview),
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
          if (episodes) SizedBox(width: compact ? 40 : 48, child: _episodeButton(context, previous, IconsaxPlusLinear.backward)),
          _seekButton(forward: false, dimension: compact ? 48 : skip, portrait: portrait),
          AnimatedScale(
            scale: showOverlay ? 1 : .94,
            duration: InterfaceMotion.of(context, quick: true),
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
          _seekButton(forward: true, dimension: compact ? 48 : skip, portrait: portrait),
          if (episodes) SizedBox(width: compact ? 40 : 48, child: _episodeButton(context, next, IconsaxPlusLinear.forward)),
        ],
      );
    },
  );

  Widget _timeline(bool large, {LayerLink? preview}) => Consumer(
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
                previewArea: preview,
                segmentCard: preview == null ? null : _segmentCard,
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

  Widget? _episodeButton(BuildContext context, ItemBaseModel? video, IconData icon) {
    if (video == null) return null;
    final theme = Theme.of(context);
    return Tooltip(
      message: video.detailedName(context.localized) ?? '',
      textAlign: TextAlign.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: theme.colorScheme.surface.withValues(alpha: 0.95),
      ),
      textStyle: theme.textTheme.labelLarge,
      child: IconButton(
        // Keep the user able to leave an episode that is stuck buffering.
        onPressed: () => ref.read(playbackModelHelper).loadNewVideo(video),
        iconSize: AdaptiveLayout.viewSizeOf(context) == ViewSize.phone ? 24 : 30,
        icon: Icon(icon),
      ),
    );
  }

  int _seekSeconds(bool forward) {
    final settings = ref.read(userProvider)?.userSettings;
    final seconds = (forward ? settings?.skipForwardDuration : settings?.skipBackDuration)?.inSeconds ?? 30;
    return forward ? seconds : -seconds;
  }

  Widget _seekButton({required bool forward, required double dimension, required bool portrait}) {
    final seconds = _seekSeconds(forward);
    final size = dimension * .63;
    return IconButton(
      onPressed: () {
        resetTimer();
        _seek(seconds);
      },
      tooltip: seconds.toString(),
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
                  seconds.abs().toString(),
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

  void _seek(int seconds) {
    final mediaPlayback = ref.read(mediaPlaybackProvider);
    final newPosition = (mediaPlayback.position.inSeconds + seconds).clamp(0, mediaPlayback.duration.inSeconds);
    ref.read(videoPlayerProvider).seek(Duration(seconds: newPosition));
  }

  void _step(int frames) {
    final mediaPlayback = ref.read(mediaPlaybackProvider);
    if (mediaPlayback.playing) {
      ref.read(videoPlayerProvider).playOrPause();
      return;
    }
    final framerate = ref.read(playBackModel)?.mediaStreams?.videoStreams.firstOrNull?.frameRate;
    if (framerate == null || framerate <= 0 || !framerate.isFinite) return;

    final step = ((1000000.0 / framerate) * frames).round();
    final newPosition = (mediaPlayback.position.inMicroseconds + step).clamp(0, mediaPlayback.duration.inMicroseconds);
    ref.read(videoPlayerProvider).seek(Duration(microseconds: newPosition));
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
      _seekController.seekBack();
    } else if (tapX > zoneThird * 2) {
      _seekController.seekForward();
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
    switch (value) {
      case VideoHotKeys.playPause:
        if (_speedBoostActive) {
          return false;
        }
        ref.read(videoPlayerProvider).playOrPause();
        return true;
      case VideoHotKeys.volumeUp:
      case VideoHotKeys.volumeDown:
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(value == VideoHotKeys.volumeUp ? 5 : -5);
        return true;
      case VideoHotKeys.speedUp:
      case VideoHotKeys.speedDown:
        ref.read(videoPlayerSettingsProvider.notifier).steppedSpeed(value == VideoHotKeys.speedUp ? 0.1 : -0.1);
        return true;
      case VideoHotKeys.fullScreen:
        fullScreenHelper.toggleFullScreen(ref);
        return true;
      case VideoHotKeys.skipMediaSegment:
        skipCurrentSegment(ref, resetTimer);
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
        final volume = ref.read(videoPlayerSettingsProvider).volume;
        if (volume != 0) {
          previousVolume = volume;
        }
        ref.read(videoPlayerSettingsProvider.notifier).setVolume(volume == 0 ? (previousVolume ?? 100) : 0);
        return true;
      case VideoHotKeys.nextVideo:
      case VideoHotKeys.prevVideo:
        final model = ref.read(playBackModel);
        final video = value == VideoHotKeys.nextVideo ? model?.nextVideo : model?.previousVideo;
        if (video != null && !ref.read(mediaPlaybackProvider).buffering) {
          ref.read(playbackModelHelper).loadNewVideo(video);
        }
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
      case VideoHotKeys.subtitleOffsetForward:
        final index = ref.read(playBackModel)?.mediaStreams?.defaultSubStreamIndex;
        if (index == null || index == -1) return false;
        final delta = Duration(milliseconds: value == VideoHotKeys.subtitleOffsetForward ? 250 : -250);
        unawaited(ref.read(videoPlayerProvider).shiftSubtitleOffset(delta));
        return true;
      case VideoHotKeys.seekForwardInstant:
      case VideoHotKeys.seekBackInstant:
        _seek(_seekSeconds(value == VideoHotKeys.seekForwardInstant));
        return true;
      case VideoHotKeys.stepForward:
      case VideoHotKeys.stepBack:
        _step(value == VideoHotKeys.stepForward ? 1 : -1);
        return true;
      default:
        return false;
    }
  }
}
