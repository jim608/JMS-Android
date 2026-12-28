import 'dart:async';

import 'package:flutter/rendering.dart' show MatrixUtils, RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/screens/shared/media/banner_play_button.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/jms_slider.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';

class MediaBanner extends ConsumerStatefulWidget {
  final PageController? controller;
  final List<ItemBaseModel> items;
  final double maxHeight;
  final bool useClassicStyle;

  const MediaBanner({
    this.controller,
    required this.items,
    this.maxHeight = 250,
    this.useClassicStyle = false,
    super.key,
  });

  @override
  ConsumerState<MediaBanner> createState() => _MediaBannerState();
}

class _MediaBannerState extends ConsumerState<MediaBanner> with WidgetsBindingObserver {
  final _dragOpacity = ValueNotifier(1.0);
  final _pointers = <int>{};
  int _page = 0;
  int _artworkGeneration = 0;
  Timer? _timer;
  ScrollPosition? _scroll;
  bool _enabled = false;
  bool _hover = false;
  bool _focused = false;
  bool _menuOpen = false;
  bool _visibilityPending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (_scroll != scroll) {
      _scroll?.removeListener(_onScroll);
      _scroll?.isScrollingNotifier.removeListener(_onScroll);
      _scroll = scroll;
      _scroll?.addListener(_onScroll);
      _scroll?.isScrollingNotifier.addListener(_onScroll);
    }
    _onScroll();
  }

  @override
  void didUpdateWidget(MediaBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.items, widget.items)) return;
    final id = oldWidget.items.elementAtOrNull(_page)?.id;
    final index = widget.items.indexWhere((item) => item.id == id);
    _page = index < 0 ? 0 : index;
    if (widget.items.length < 2) _dragOpacity.value = 1;
    if (widget.items.isEmpty) {
      _pointers.clear();
      _hover = false;
      _focused = false;
    }
    if (index < 0) {
      // A pending press belongs to the removed item. Retire its recognizers
      // without disturbing ordinary paging or focus on a reordered item.
      _artworkGeneration++;
      _onScroll();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll?.removeListener(_onScroll);
    _scroll?.isScrollingNotifier.removeListener(_onScroll);
    _pause();
    _dragOpacity.dispose();
    super.dispose();
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncTimer();
    } else {
      _pause();
    }
  }

  // Scroll offsets change before layout. Check visibility once after paint,
  // without rebuilding the artwork or polling while it is outside the viewport.
  void _onScroll() {
    _pause();
    if (_visibilityPending || !_enabled || _scroll?.isScrollingNotifier.value == true) return;
    _visibilityPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _visibilityPending = false;
      _syncTimer();
    });
  }

  bool get _visible {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return false;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return true;
    final bounds = MatrixUtils.transformRect(box.getTransformTo(viewport), box.paintBounds);
    return viewport.paintBounds.overlaps(bounds);
  }

  bool get _canRotate {
    final state = WidgetsBinding.instance.lifecycleState;
    return _enabled &&
        _scroll?.isScrollingNotifier.value != true &&
        !_visibilityPending &&
        !_hover &&
        !_focused &&
        !_menuOpen &&
        _pointers.isEmpty &&
        (state == null || state == AppLifecycleState.resumed) &&
        _visible;
  }

  void _syncTimer() {
    if (!_canRotate) {
      _pause();
      return;
    }
    _timer ??= Timer(const Duration(seconds: 8), () {
      _timer = null;
      if (_canRotate) _select(_page + 1);
    });
  }

  void _select(int index) {
    if (widget.items.length < 2) return;
    final target = index % widget.items.length;
    if (target != _page) setState(() => _page = target);
    _pause();
    _syncTimer();
  }

  Future<void> _showActions(ItemBaseModel item, [Offset? position]) async {
    _menuOpen = true;
    _pause();
    try {
      if (position == null) {
        await showBottomSheetPill(
          context: context,
          item: item,
          content: (scrollContext, scrollController) => ListView(
            shrinkWrap: true,
            controller: scrollController,
            children: item.generateActions(context, ref).listTileItems(scrollContext, useIcons: true),
          ),
        );
      } else {
        await showMenu(
          context: context,
          position: RelativeRect.fromLTRB(position.dx - 320, position.dy, position.dx, position.dy),
          items: item.generateActions(context, ref).popupMenuItems(useIcons: true),
        );
      }
    } finally {
      _menuOpen = false;
      if (mounted) _syncTimer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final multiple = widget.items.length > 1;
    final reduced = MediaQuery.disableAnimationsOf(context) || ref.watch(lowResourceModeProvider);
    final enabled =
        multiple &&
        !reduced &&
        !MediaQuery.accessibleNavigationOf(context) &&
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    if (_enabled != enabled) {
      _enabled = enabled;
      _onScroll();
    }
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final current = widget.items[_page];
    final subtitle = current.label(context.localized) ?? current.subText;
    final duration = reduced ? Duration.zero : InterfaceMotion.feedback;
    final overlayColor = ThemesData.of(context).dark.colorScheme.primaryContainer;
    final input = AdaptiveLayout.inputDeviceOf(context);
    final artwork = FocusButton(
      key: ValueKey(_artworkGeneration),
      onTap: () => current.navigateTo(context),
      onLongPress: input == InputDevice.touch ? () => _showActions(current) : null,
      onSecondaryTapDown: input == InputDevice.touch
          ? null
          : (details) => _showActions(current, details.globalPosition),
      child: Container(
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14)),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10), strokeAlign: BorderSide.strokeAlignInside),
          gradient: LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topCenter,
            colors: [overlayColor.withValues(alpha: 0.85), Colors.transparent],
          ),
        ),
        padding: const EdgeInsets.all(1),
        child: AnimatedSwitcher(
          duration: duration,
          switchInCurve: InterfaceMotion.curve,
          // When dragging the slider, retain at most the last outgoing image.
          layoutBuilder: (active, previous) =>
              Stack(fit: StackFit.expand, children: [if (!reduced && previous.isNotEmpty) previous.last, ?active]),
          child: JmsImage(
            key: ValueKey(current.id),
            fit: BoxFit.cover,
            image: current.bannerImage,
            // Avoid fading the same pixels twice when replacing the banner.
            frameBuilder: (_, child, _, _) => child,
          ),
        ),
      ),
    );
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focus) {
        _focused = focus;
        _syncTimer();
      },
      child: MouseRegion(
        onEnter: (_) {
          _hover = true;
          _pause();
        },
        onExit: (_) {
          _hover = false;
          _syncTimer();
        },
        child: Listener(
          onPointerDown: (event) {
            _pointers.add(event.pointer);
            _pause();
          },
          onPointerUp: (event) {
            _pointers.remove(event.pointer);
            _syncTimer();
          },
          onPointerCancel: (event) {
            _pointers.remove(event.pointer);
            _syncTimer();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: widget.maxHeight),
                  child: Card(
                    elevation: 4,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    surfaceTintColor: overlayColor,
                    color: overlayColor,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (!multiple)
                          artwork
                        else
                          Dismissible(
                            key: const Key('media-banner-swipe'),
                            direction: DismissDirection.horizontal,
                            movementDuration: duration,
                            onUpdate: (details) => _dragOpacity.value = (1 - details.progress * 4).clamp(0.0, 1.0),
                            confirmDismiss: (direction) async {
                              _select(_page + (direction == DismissDirection.startToEnd ? -1 : 1));
                              return false;
                            },
                            child: ValueListenableBuilder(
                              valueListenable: _dragOpacity,
                              builder: (_, opacity, child) => Opacity(opacity: opacity, child: child),
                              child: artwork,
                            ),
                          ),
                        Align(
                          alignment: AlignmentDirectional.bottomStart,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 80, 16),
                            child: IgnorePointer(
                              child: AnimatedSwitcher(
                                duration: duration,
                                switchInCurve: InterfaceMotion.curve,
                                layoutBuilder: (active, previous) => Stack(
                                  alignment: AlignmentDirectional.bottomStart,
                                  children: [
                                    if (!reduced && previous.isNotEmpty) ExcludeSemantics(child: previous.last),
                                    ?active,
                                  ],
                                ),
                                child: Column(
                                  key: ValueKey(current.id),
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        current.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.headlineMedium?.copyWith(color: Colors.white),
                                      ),
                                    ),
                                    if (subtitle != null && subtitle.isNotEmpty && subtitle != current.title)
                                      Flexible(
                                        child: Text(
                                          subtitle,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                            color: Colors.white.withValues(alpha: 0.75),
                                          ),
                                        ),
                                      ),
                                  ].addInBetween(const SizedBox(height: 6)),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (multiple && input != InputDevice.touch)
                          Align(
                            alignment: AlignmentDirectional.topEnd,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: IconButton.filledTonal(
                                tooltip: MaterialLocalizations.of(context).nextPageTooltip,
                                onPressed: () => _select(_page + 1),
                                icon: const Icon(Icons.chevron_right),
                              ),
                            ),
                          ),
                        BannerPlayButton(item: current, useClassicStyle: widget.useClassicStyle),
                      ],
                    ),
                  ),
                ),
                if (multiple)
                  FractionallySizedBox(
                    widthFactor: 0.35,
                    child: JmsSlider(
                      value: _page.toDouble(),
                      animation: duration,
                      thumbWidth: 24,
                      activeTrackColor: Theme.of(context).colorScheme.surfaceDim,
                      inactiveTrackColor: Theme.of(context).colorScheme.surfaceDim,
                      max: widget.items.length.toDouble() - 1,
                      onChanged: (value) => _select(value.round()),
                    ),
                  )
                else
                  const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
