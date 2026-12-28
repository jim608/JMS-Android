import 'package:material_ui/material_ui.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/watched_state.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/screens/details_screens/components/overview_header.dart';
import 'package:jms/screens/shared/media/components/media_header.dart';
import 'package:jms/screens/shared/media/components/media_play_button.dart';
import 'package:jms/screens/shared/media/components/small_detail_widgets.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/navigation_scaffold/components/top_navigation_bar.dart';
import 'package:jms/widgets/shared/ensure_visible.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';


enum _SlideDirection { left, right }

class TVSliderBanner extends ConsumerStatefulWidget {
  final List<ItemBaseModel> items;
  final Function(ItemBaseModel selected) onSelect;
  final double maxHeight;

  const TVSliderBanner({
    required this.items,
    required this.onSelect,
    required this.maxHeight,
    super.key,
  });

  @override
  ConsumerState<TVSliderBanner> createState() => _FocusedFullBannerState();
}

class _FocusedFullBannerState extends ConsumerState<TVSliderBanner> {
  int _currentIndex = 0;
  _SlideDirection _slideDirection = _SlideDirection.right;

  ItemBaseModel get _currentItem => widget.items[_currentIndex];

  bool _hasFocus = false;

  @override
  void didUpdateWidget(TVSliderBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    final id = oldWidget.items.elementAtOrNull(_currentIndex)?.id;
    final next = widget.items.indexWhere((item) => item.id == id);
    _currentIndex = next < 0 ? 0 : next;
  }

  void _navigateLeft() {
    setState(() {
      _slideDirection = _SlideDirection.left;
      _currentIndex = _currentIndex > 0 ? _currentIndex - 1 : widget.items.length - 1;
    });
  }

  void _navigateRight() {
    setState(() {
      _slideDirection = _SlideDirection.right;
      _currentIndex = (_currentIndex + 1) % widget.items.length;
    });
  }

  bool _focusTopBar() {
    if (!topBarNode.canRequestFocus || topBarNode.context?.mounted != true) {
      return false;
    }

    final focused = topBarNode.focusedChild;
    if (focused != null && focused.canRequestFocus) {
      focused.requestFocus();
      return true;
    }

    for (final descendant in topBarNode.descendants) {
      if (descendant.canRequestFocus && !descendant.skipTraversal) {
        descendant.requestFocus();
        return true;
      }
    }

    return false;
  }

  KeyEventResult _handleFocusKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _navigateLeft();
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _navigateRight();
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (_focusTopBar()) {
        return KeyEventResult.handled;
      }
      Actions.maybeInvoke(context, const DirectionalFocusIntent(TraversalDirection.up));
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final radius = JmsTheme.largeShape.borderRadius;

    final isDpad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;

    final lowResource = ref.watch(lowResourceModeProvider);
    final duration = lowResource ? Duration.zero : InterfaceMotion.of(context);
    final showPager = !isDpad || _hasFocus;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: SizedBox(
        height: widget.maxHeight * 1.3,
        child: FocusButton(
          onTap: () => isDpad ? _currentItem.play(context, ref) : _currentItem.navigateTo(context),
          onLongPress: () => _showBottomSheet(context, ref),
          onSecondaryTapDown: (details) => _showContextMenu(context, ref, details.globalPosition),
          visualizeFocus: false,
          autoFocus: isDpad,
          borderRadius: radius,
          onKeyEvent: _handleFocusKeyEvent,
          onFocusChanged: (focused) {
            setState(() => _hasFocus = focused);
            if (focused) {
              context.ensureVisible();
            }
          },
          child: Container(
            decoration: BoxDecoration(borderRadius: radius, color: Theme.of(context).colorScheme.surfaceContainer),
            foregroundDecoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(width: 1, color: Colors.white.withAlpha(45)),
            ),
            clipBehavior: Clip.hardEdge,
            child: AnimatedSwitcher(
              duration: duration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              // Held direction keys should never composite more than two large images.
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [if (duration != Duration.zero && previous.isNotEmpty) previous.last, ?current],
              ),
              transitionBuilder: (child, animation) {
                final offsetAnimation = Tween<Offset>(
                  begin: Offset(_slideDirection == _SlideDirection.right ? 0.035 : -0.035, 0),
                  end: Offset.zero,
                ).animate(animation);
                return SlideTransition(
                  position: offsetAnimation,
                  child: FadeTransition(opacity: animation, child: child),
                );
              },
              child: JmsImage(
                key: ValueKey(_currentItem.id),
                image: _currentItem.tvPosterLarge,
                preload: lowResource ? null : widget.items[(_currentIndex + 1) % widget.items.length].tvPosterLarge,
                frameBuilder: (_, child, _, _) => child,
                fit: BoxFit.cover,
              ),
            ),
          ),
          overlays: [
            Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    Flexible(
                      child: IgnorePointer(child: _BannerInfoOverlay(poster: _currentItem)),
                    ),
                    Row(
                      spacing: 16,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        MediaPlayButton(
                          item: _currentItem,
                          forceFocusOutline: _hasFocus,
                          showRestartOption: !isDpad,
                          onPressed: (restart) {
                            if (restart) {
                              _currentItem.play(context, ref, startPosition: Duration.zero);
                            } else {
                              _currentItem.play(context, ref);
                            }
                          },
                        ),
                        if (widget.items.length > 1)
                          Flexible(
                            child: IgnorePointer(
                              ignoring: !showPager,
                              child: ExcludeSemantics(
                                excluding: !showPager,
                                child: AnimatedOpacity(
                                  opacity: showPager ? 1 : 0,
                                  duration: lowResource ? Duration.zero : InterfaceMotion.of(context, quick: true),
                                  child: ExcludeFocus(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: _NavigationIndicator(
                                        count: widget.items.length,
                                        currentIndex: _currentIndex,
                                        duration: duration,
                                        onTap: (index) {
                                          setState(() {
                                            _slideDirection = index > _currentIndex
                                                ? _SlideDirection.right
                                                : _SlideDirection.left;
                                            _currentIndex = index;
                                          });
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showBottomSheet(BuildContext context, WidgetRef ref) {
    showBottomSheetPill(
      context: context,
      item: _currentItem,
      content: (scrollContext, scrollController) => ListView(
        shrinkWrap: true,
        controller: scrollController,
        children: _currentItem
            .generateActions(
              context,
              ref,
            )
            .listTileItems(scrollContext, useIcons: true),
      ),
    );
  }

  Future<void> _showContextMenu(BuildContext context, WidgetRef ref, Offset globalPos) async {
    final position = RelativeRect.fromLTRB(globalPos.dx, globalPos.dy, globalPos.dx, globalPos.dy);
    await showMenu(
      context: context,
      position: position,
      items: _currentItem
          .generateActions(
            context,
            ref,
          )
          .popupMenuItems(useIcons: true),
    );
  }
}

class _BannerInfoOverlay extends StatelessWidget {
  final ItemBaseModel poster;

  const _BannerInfoOverlay({required this.poster});

  @override
  Widget build(BuildContext context) {
    const opacity = 0.95;
    final playState = poster.watchedState(context.localized);

    final labelWidget = switch (playState) {
      PartiallyPlayed(:final label) => SimpleLabel(
          color: Theme.of(context).colorScheme.primaryContainer,
          iconColor: Theme.of(context).colorScheme.primary,
          label: Text(label),
        ),
      Played() => SimpleLabel(
          color: Theme.of(context).colorScheme.primaryContainer,
          iconColor: Theme.of(context).colorScheme.primary,
          label: const Icon(
            Icons.check_rounded,
            size: 18,
          ),
        ),
      Unplayed() => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.max,
      spacing: 8,
      children: [
        Expanded(
          child: FractionallySizedBox(
            heightFactor: 0.65,
            child: MediaHeader(
              name: poster.name,
              alignment: Alignment.topLeft,
              textAlign: TextAlign.start,
              logo: poster.tvPosterLogo,
            ),
          ),
        ),
        ...switch (poster) {
          EpisodeModel episode => [
              Row(
                spacing: 12,
                children: [
                  Text(
                    episode.episodeLabel(context.localized),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  const CircleAvatar(
                    radius: 3,
                    backgroundColor: Colors.white,
                  ),
                  MetadataLabels(
                    favourite: poster.userData.isFavourite ? true : null,
                    officialRating: episode.overview.parentalRating,
                    productionYear: episode.overview.productionYear?.toString(),
                    communityRating: episode.overview.communityRating,
                    runTime: episode.overview.runTime,
                    additionalLabels: [?labelWidget],
                  ),
                ],
              ),
              Text(
                episode.overview.summary,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Colors.white.withValues(alpha: opacity),
                      fontWeight: FontWeight.bold,
                    ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          _ => [
              MetadataLabels(
                favourite: poster.userData.isFavourite ? true : null,
                officialRating: poster.overview.parentalRating,
                productionYear: poster.overview.productionYear?.toString(),
                communityRating: poster.overview.communityRating,
                runTime: poster.overview.runTime,
                additionalLabels: [?labelWidget],
              ),
              Genres(
                genres: poster.overview.genreItems.take(6).toList(),
              ),
              Text(
                poster.overview.summary,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Colors.white.withValues(alpha: opacity),
                      fontWeight: FontWeight.bold,
                    ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
        },
      ],
    );
  }
}

class _NavigationIndicator extends StatelessWidget {
  final int count;
  final int currentIndex;
  final ValueChanged<int> onTap;
  final Duration duration;

  const _NavigationIndicator({
    required this.count,
    required this.currentIndex,
    required this.duration,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final visible = count.clamp(1, 7);
    final start = (currentIndex - visible ~/ 2).clamp(0, count - visible);
    final material = MaterialLocalizations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(visible, (offset) {
        final index = start + offset;
        final selected = index == currentIndex;
        return Semantics(
          key: ValueKey(index),
          label: material.tabLabel(tabIndex: index + 1, tabCount: count),
          selected: selected,
          button: true,
          child: InkWell(
            onTap: () => onTap(index),
            child: SizedBox.square(
              dimension: 40,
              child: Center(
                child: AnimatedContainer(
                  key: ValueKey(('tv-legacy-dot', index)),
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  width: selected ? 24 : 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: Colors.white.withAlpha(selected ? 225 : 100),
                    borderRadius: BorderRadius.circular(64),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}
