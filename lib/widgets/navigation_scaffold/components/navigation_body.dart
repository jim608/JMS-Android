import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/dashboard_mode_provider.dart';
import 'package:jms/providers/views_provider.dart';
import 'package:jms/routes/auto_router.dart';
import 'package:jms/screens/home_screen.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/widgets/navigation_scaffold/components/destination_model.dart';
import 'package:jms/widgets/navigation_scaffold/components/cinema_navigation.dart';
import 'package:jms/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:jms/widgets/navigation_scaffold/components/top_navigation_bar.dart';
import 'package:jms/widgets/shared/back_intent_dpad.dart';
import 'package:jms/widgets/shared/horizontal_list.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';

class NavigationBody extends ConsumerStatefulWidget {
  final BuildContext parentContext;
  final Widget child;
  final int currentIndex;
  final List<DestinationModel> destinations;
  final String currentLocation;
  final GlobalKey<ScaffoldState> drawerKey;
  const NavigationBody({
    required this.parentContext,
    required this.child,
    required this.currentIndex,
    required this.destinations,
    required this.currentLocation,
    required this.drawerKey,
    super.key,
  });

  static bool focusNavigationFrom(FocusNode current) {
    final body = current.context?.findAncestorStateOfType<_NavigationBodyState>();
    if (body == null || body._homeFocus.context?.mounted != true || !body._homeFocus.canRequestFocus) return false;
    body._returnTo = current;
    body._homeFocus.requestFocus();
    return true;
  }

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _NavigationBodyState();
}

class _NavigationBodyState extends ConsumerState<NavigationBody> {
  final _homeFocus = FocusNode(debugLabel: 'JMS top navigation');
  FocusNode? _returnTo;
  @override
  void dispose() {
    _homeFocus.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((value) {
      ref.read(viewsProvider.notifier).fetchViews();
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasOverlay =
        AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual ||
        homeRoutes.any((element) => element.name.contains(context.router.current.name));

    ref.listen(clientSettingsProvider, (previous, next) {
      if (previous != next) {
        SystemChrome.setSystemUIOverlayStyle(
          SystemUiOverlayStyle(statusBarIconBrightness: next.statusBarBrightness(context)),
        );
      }
    });

    Widget paddedChild() => MediaQuery(data: semiNestedPadding(widget.parentContext, hasOverlay), child: widget.child);

    final newTVLayout =
        AdaptiveLayout.viewSizeOf(context) >= ViewSize.television &&
        ref.watch(clientSettingsProvider.select((value) => value.useTVExpandedLayout));

    final layout = AdaptiveLayout.layoutOf(context);
    final wideCinema =
        ref.watch(adaptiveCinematicInterfaceProvider) && (layout == ViewSize.tablet || layout == ViewSize.desktop);
    Widget cinemaBody() {
      if (widget.currentIndex < 0) return paddedChild();
      final header = Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          final previous = _returnTo;
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.gameButtonB || event.logicalKey == LogicalKeyboardKey.escape) &&
              previous != null &&
              previous.context?.mounted == true &&
              previous.canRequestFocus) {
            previous.requestFocus();
            _returnTo = null;
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: CinemaHeader(
          homeFocus: _homeFocus,
          destinations: widget.destinations,
          currentIndex: widget.currentIndex,
          openDrawer: () => widget.drawerKey.currentState?.openDrawer(),
        ),
      );
      if (widget.currentIndex == 0 && !ref.watch(musicDashboardModeProvider)) {
        final scroll = AdaptiveLayout.scrollOf(context, HomeTabs.dashboard);
        final feed = Stack(
          children: [
            // Keep the carousel's web accessibility targets below the header.
            Positioned.fill(
              child: Semantics(container: true, explicitChildNodes: true, child: paddedChild()),
            ),
            // Let the header measure its own height so its gradient and hit area
            // end above the banner controls, even in a maximized window.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ListenableBuilder(
                listenable: scroll,
                child: header,
                builder: (context, child) {
                  final position = scroll.positions.lastOrNull;
                  final offset = position != null && position.hasPixels ? position.pixels : 0.0;
                  return ColoredBox(
                    key: const Key('home-header-background'),
                    color: JmsCinematicStyle.canvasColor.withValues(alpha: (offset / 48).clamp(0.0, 1.0)),
                    child: child!,
                  );
                },
              ),
            ),
          ],
        );
        if (!AdaptiveLayout.of(context).controllerMode || MediaQuery.sizeOf(context).height < 470) return feed;
        return Column(
          children: [
            Expanded(child: feed),
            const _HandheldHints(),
          ],
        );
      }
      return Column(
        children: [
          header,
          Expanded(child: paddedChild()),
        ],
      );
    }

    return BackIntentDpad(
      child: FocusTraversalGroup(
        policy: GlobalFallbackTraversalPolicy(
          fallbackNode: wideCinema ? _homeFocus : navBarNode,
          onFallback: wideCinema ? (node) => _returnTo = node : null,
        ),
        child: wideCinema
            ? cinemaBody()
            : switch (layout) {
                ViewSize.phone => paddedChild(),
                ViewSize.tablet =>
                  hasOverlay
                      ? SideNavigationRail(
                          currentIndex: widget.currentIndex,
                          destinations: widget.destinations,
                          currentLocation: widget.currentLocation,
                          child: paddedChild(),
                          scaffoldKey: widget.drawerKey,
                        )
                      : paddedChild(),
                ViewSize.desktop || ViewSize.television =>
                  newTVLayout
                      ? TopNavigationBar(
                          currentIndex: widget.currentIndex,
                          destinations: widget.destinations,
                          currentLocation: widget.currentLocation,
                          child: paddedChild(),
                          scaffoldKey: widget.drawerKey,
                        )
                      : SideNavigationRail(
                          currentIndex: widget.currentIndex,
                          destinations: widget.destinations,
                          currentLocation: widget.currentLocation,
                          child: paddedChild(),
                          scaffoldKey: widget.drawerKey,
                        ),
              },
      ),
    );
  }

  MediaQueryData semiNestedPadding(BuildContext context, bool hasOverlay) {
    final paddingOf = MediaQuery.paddingOf(context);
    final isRTL = Directionality.of(context) == TextDirection.rtl;
    return MediaQuery.of(context).copyWith(
      padding: EdgeInsetsDirectional.only(
        start: isRTL
            ? hasOverlay
                  ? 0
                  : paddingOf.right
            : hasOverlay
            ? 0
            : paddingOf.left,
        end: isRTL ? paddingOf.left : paddingOf.right,
        top: paddingOf.top,
        bottom: paddingOf.bottom,
      ).resolve(Directionality.of(context)),
    );
  }
}

FocusNode? lastMainFocus;

class GlobalFallbackTraversalPolicy extends ReadingOrderTraversalPolicy {
  final FocusNode fallbackNode;

  final ValueChanged<FocusNode>? onFallback;
  GlobalFallbackTraversalPolicy({required this.fallbackNode, this.onFallback})
    : super(requestFocusCallback: railAwareRequestFocus);

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final isRtl = Directionality.of(currentNode.context!) == TextDirection.rtl;
    final towardsSidebar = isRtl ? TraversalDirection.right : TraversalDirection.left;
    lastMainFocus = direction == towardsSidebar ? currentNode : null;
    final scope = currentNode.nearestScope;
    if (scope != null) invalidateScopeData(scope);
    final handled = super.inDirection(currentNode, direction);
    if (!handled && direction == towardsSidebar) {
      if (fallbackNode.canRequestFocus && fallbackNode.context?.mounted == true) {
        onFallback?.call(currentNode);
        final cb = FocusTraversalPolicy.defaultTraversalRequestFocusCallback;
        cb(fallbackNode);
        return true;
      }
    }

    return handled;
  }
}

class _HandheldHints extends StatelessWidget {
  const _HandheldHints();
  @override
  Widget build(BuildContext context) {
    final labels = MaterialLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final colors = Theme.of(context).colorScheme;
    Widget keyCap(String text) => Container(
      constraints: const BoxConstraints(minWidth: 20),
      decoration: BoxDecoration(color: colors.onSurface, borderRadius: BorderRadius.circular(5)),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontWeight: FontWeight.w800, color: colors.surface, fontSize: 12),
      ),
    );
    return IgnorePointer(
      child: ExcludeSemantics(
        child: ColoredBox(
          color: colors.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        spacing: 6,
                        children: [
                          keyCap('✚'), Text(zh ? '移動' : 'Move'),
                          const SizedBox(width: 8),
                          keyCap('L1'), keyCap('R1'), Text(zh ? '切換推薦' : 'Browse featured'),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      spacing: 6,
                      children: [
                        keyCap('A'),
                        Text(zh ? '確認' : labels.okButtonLabel),
                        const SizedBox(width: 8),
                        keyCap('B'),
                        Text(labels.backButtonTooltip),
                        const SizedBox(width: 8),
                        keyCap('View'),
                        Text(zh ? '按鍵說明' : 'Buttons'),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
