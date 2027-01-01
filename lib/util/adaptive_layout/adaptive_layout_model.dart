import 'package:material_ui/material_ui.dart';

import 'package:jms/screens/home_screen.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/poster_defaults.dart';

@immutable
class AdaptiveLayoutModel {
  final ViewSize viewSize;
  final LayoutMode layoutMode;
  final InputDevice inputDevice;
  final bool controllerMode;
  final TargetPlatform platform;
  final bool isDesktop;
  final PosterDefaults posterDefaults;
  final Map<HomeTabs, ScrollController> controller;
  final double sideBarWidth;
  final double topBarHeight;
  final double statusBarHeight;

  // isDesktop identifies native windows only. Browser windows on these
  // platforms have desktop geometry but no native window controls.
  bool get hasDesktopViewport =>
      isDesktop ||
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux ||
      platform == TargetPlatform.macOS;

  bool get useDesktopCinematicLayout => hasDesktopViewport && !controllerMode && viewSize != ViewSize.television;

  const AdaptiveLayoutModel({
    required this.viewSize,
    required this.layoutMode,
    required this.inputDevice,
    this.controllerMode = false,
    required this.platform,
    required this.isDesktop,
    required this.posterDefaults,
    required this.controller,
    required this.sideBarWidth,
    required this.topBarHeight,
    required this.statusBarHeight,
  });

  AdaptiveLayoutModel copyWith({
    ViewSize? viewSize,
    LayoutMode? layoutMode,
    InputDevice? inputDevice,
    bool? controllerMode,
    TargetPlatform? platform,
    bool? isDesktop,
    PosterDefaults? posterDefaults,
    Map<HomeTabs, ScrollController>? controller,
    double? sideBarWidth,
    double? topBarHeight,
    double? statusBarHeight,
  }) {
    return AdaptiveLayoutModel(
      viewSize: viewSize ?? this.viewSize,
      layoutMode: layoutMode ?? this.layoutMode,
      inputDevice: inputDevice ?? this.inputDevice,
      controllerMode: controllerMode ?? this.controllerMode,
      platform: platform ?? this.platform,
      isDesktop: isDesktop ?? this.isDesktop,
      posterDefaults: posterDefaults ?? this.posterDefaults,
      controller: controller ?? this.controller,
      sideBarWidth: sideBarWidth ?? this.sideBarWidth,
      topBarHeight: topBarHeight ?? this.topBarHeight,
      statusBarHeight: statusBarHeight ?? this.statusBarHeight,
    );
  }

  @override
  bool operator ==(covariant AdaptiveLayoutModel other) {
    if (identical(this, other)) return true;
    return other.viewSize == viewSize &&
        other.layoutMode == layoutMode &&
        other.sideBarWidth == sideBarWidth &&
        other.inputDevice == inputDevice &&
        other.controllerMode == controllerMode &&
        other.posterDefaults.size == posterDefaults.size &&
        other.posterDefaults.ratio == posterDefaults.ratio;
  }

  @override
  int get hashCode => Object.hash(
      viewSize, layoutMode, sideBarWidth, inputDevice, controllerMode, posterDefaults.size, posterDefaults.ratio);
}
