import 'package:flutter/widgets.dart';

/// The root starts preference restoration after the first frame. A splash
/// route may also run in an already configured window, without this wrapper.
class StartupSettings extends InheritedWidget {
  const StartupSettings({required this.ready, required super.child, super.key});

  final Future<void> ready;

  static Future<void>? of(BuildContext context) => context.getInheritedWidgetOfExactType<StartupSettings>()?.ready;

  @override
  bool updateShouldNotify(StartupSettings oldWidget) => ready != oldWidget.ready;
}
