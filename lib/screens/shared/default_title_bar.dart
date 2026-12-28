import 'dart:async';

import 'package:jms/util/brand.dart';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' hide ConnectionState;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:jms/widgets/shared/status_banners.dart';

class DefaultTitleBar extends ConsumerStatefulWidget {
  final String? label;
  final double? height;
  final Brightness? brightness;
  const DefaultTitleBar({this.height = defaultTitleBarHeight, this.label, this.brightness, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DefaultTitleBarState();
}

class _DefaultTitleBarState extends ConsumerState<DefaultTitleBar> with WindowListener {
  bool hovering = false;
  bool _maximized = false;
  bool _changingWindowState = false;
  int _windowStateGeneration = 0;

  @override
  void initState() {
    windowManager.addListener(this);
    super.initState();
    if (!kIsWeb &&
        {TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS}.contains(defaultTargetPlatform)) {
      unawaited(_refreshWindowState());
    }
  }

  Future<void> _refreshWindowState() async {
    final generation = ++_windowStateGeneration;
    try {
      final maximized = await windowManager.isMaximized();
      if (mounted && generation == _windowStateGeneration) {
        setState(() => _maximized = maximized);
      }
    } catch (_) {
      // Window events remain authoritative if the window is being disposed.
    }
  }

  void _setMaximized(bool maximized) {
    ++_windowStateGeneration;
    if (mounted) setState(() => _maximized = maximized);
  }

  @override
  void onWindowMaximize() => _setMaximized(true);

  @override
  void onWindowUnmaximize() => _setMaximized(false);

  @override
  void onWindowRestore() => unawaited(_refreshWindowState());

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(argumentsStateProvider.select((value) => value.htpcMode))) return const SizedBox.shrink();
    final layout = AdaptiveLayout.of(context);
    final platform = layout.platform;
    final handheld = platform == TargetPlatform.linux && layout.controllerMode && layout.layoutMode == LayoutMode.single;
    if (handheld || platform == TargetPlatform.android || platform == TargetPlatform.iOS) return const StatusBanners();

    final theme = Theme.of(context);
    final brightness = widget.brightness ?? theme.brightness;
    final iconColor = theme.colorScheme.onSurface.withValues(alpha: 0.65);

    final surfaceColor = theme.colorScheme.surface;
    final titleBarHeight = widget.height ?? defaultTitleBarHeight;

    return ExcludeFocus(
      child: MouseRegion(
        onEnter: (event) => setState(() => hovering = true),
        onExit: (event) => setState(() => hovering = false),
        child: AnimatedContainer(
          duration: InterfaceMotion.of(context, quick: true),
          curve: InterfaceMotion.curve,
          decoration: BoxDecoration(
              gradient: LinearGradient(
            colors: [
              surfaceColor.withValues(alpha: hovering ? 0.7 : 0),
              surfaceColor.withValues(alpha: 0),
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          )),
          height: titleBarHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (!kIsWeb)
                switch (platform) {
                  TargetPlatform.android || TargetPlatform.iOS => SizedBox(height: MediaQuery.paddingOf(context).top),
                  TargetPlatform.windows || TargetPlatform.linux => Container(
                      child: Row(
                        children: [
                          Expanded(
                            child: Container(
                              color: Colors.black.withValues(alpha: 0),
                              child: DragToMoveArea(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  mainAxisSize: MainAxisSize.max,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.only(left: 16),
                                      child: DefaultTextStyle(
                                        style: TextStyle(
                                          color: iconColor,
                                          fontSize: 14,
                                        ),
                                        child: Text(widget.label ?? ""),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Container(
                            decoration: BoxDecoration(boxShadow: [
                              BoxShadow(
                                color: surfaceColor.withValues(alpha: 0.5),
                                blurRadius: 32,
                                spreadRadius: 10,
                                offset: const Offset(8, -6),
                              ),
                            ]),
                            child: Row(
                              children: [
                                FutureBuilder<List<bool>>(future: Future.microtask(() async {
                                  final isMinimized = await windowManager.isMinimized();
                                  return [isMinimized];
                                }), builder: (context, snapshot) {
                                  final isMinimized = snapshot.data?.firstOrNull ?? false;
                                  return IconButton(
                                    style: IconButton.styleFrom(
                                        hoverColor: brightness == Brightness.light
                                            ? Colors.black.withValues(alpha: 0.1)
                                            : Colors.white.withValues(alpha: 0.2),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2))),
                                    onPressed: () async {
                                      fullScreenHelper.closeFullScreen(ref);
                                      if (isMinimized) {
                                        windowManager.restore();
                                      } else {
                                        windowManager.minimize();
                                      }
                                    },
                                    icon: Transform.translate(
                                      offset: const Offset(0, -2),
                                      child: Icon(
                                        Icons.minimize_rounded,
                                        color: iconColor,
                                        size: 20,
                                      ),
                                    ),
                                  );
                                }),
                                Builder(
                                  builder: (BuildContext context) {
                                    return IconButton(
                                      key: const Key('jms-window-maximize'),
                                      style: IconButton.styleFrom(
                                        hoverColor: brightness == Brightness.light
                                            ? Colors.black.withValues(alpha: 0.1)
                                            : Colors.white.withValues(alpha: 0.2),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                                      ),
                                      onPressed: _changingWindowState ? null : () async {
                                        setState(() => _changingWindowState = true);
                                        try {
                                          await fullScreenHelper.closeFullScreen(ref);
                                          if (await windowManager.isMaximized()) {
                                            await windowManager.unmaximize();
                                          } else {
                                            await windowManager.maximize();
                                          }
                                          await _refreshWindowState();
                                        } finally {
                                          if (mounted) setState(() => _changingWindowState = false);
                                        }
                                      },
                                      icon: Transform.translate(
                                        offset: const Offset(0, 0),
                                        child: Icon(
                                          _maximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
                                          color: iconColor,
                                          size: 19,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                IconButton(
                                  style: IconButton.styleFrom(
                                    hoverColor: Colors.red,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                  onPressed: () async {
                                    windowManager.close();
                                  },
                                  icon: Transform.translate(
                                    offset: const Offset(0, -2),
                                    child: Icon(
                                      Icons.close_rounded,
                                      color: iconColor,
                                      size: 23,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  TargetPlatform.macOS => const SizedBox.shrink(),
                  _ => Text(widget.label ?? Brand.name),
                },
              const StatusBanners()
            ],
          ),
        ),
      ),
    );
  }
}
