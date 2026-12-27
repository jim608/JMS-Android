import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/themes_data.dart';

class AdaptiveColor extends ConsumerStatefulWidget {
  final Widget Function(ThemeData dark, ThemeData light) child;
  const AdaptiveColor({required this.child, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => AdaptiveColorState();
}

class AdaptiveColorState extends ConsumerState<AdaptiveColor> with WidgetsBindingObserver {
  Object? _key;
  late ThemeData _lightTheme, _darkTheme;
  ColorScheme? _light, _dark;
  Color? _accent;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!kIsWeb) {
      ref.listenManual(
        clientSettingsProvider.select((v) => v.themeColor == null),
        (_, useSystem) => _fetchColors(useSystem),
        fireImmediately: true,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!kIsWeb && state == AppLifecycleState.resumed) {
      _fetchColors(ref.read(clientSettingsProvider).themeColor == null);
    }
  }

  Future<void> _fetchColors(bool useSystem) async {
    final request = ++_request;
    if (!useSystem) return;
    bool current() => mounted && _request == request;
    try {
      final palette = await DynamicColorPlugin.getCorePalette();
      if (!current()) return;
      if (palette != null) {
        final light = palette.toColorScheme(brightness: Brightness.light);
        final dark = palette.toColorScheme(brightness: Brightness.dark);
        if (light == _light && dark == _dark) return;
        setState(() {
          _accent = null;
          _light = light;
          _dark = dark;
        });
        return;
      }
    } on PlatformException {
      if (kDebugMode) debugPrint('dynamic_color: Failed to obtain core palette.');
    }
    if (!current()) return;
    try {
      final color = await DynamicColorPlugin.getAccentColor();
      if (color == null || !current() || color == _accent) return;
      setState(() {
        _accent = color;
        _light = ColorScheme.fromSeed(seedColor: color, brightness: Brightness.light);
        _dark = ColorScheme.fromSeed(seedColor: color, brightness: Brightness.dark);
      });
    } on PlatformException {
      if (kDebugMode) debugPrint('dynamic_color: Failed to obtain accent color.');
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (mounted && ref.read(clientSettingsProvider).selectedLocale == null) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final (language, color, variant) = ref.watch(
      clientSettingsProvider.select((v) => (v.selectedLocale, v.themeColor, v.schemeVariant)),
    );
    final locale = language ?? WidgetsBinding.instance.platformDispatcher.locale;
    final classic = ref.watch(classicInterfaceProvider);
    final cinematic = ref.watch(adaptiveCinematicInterfaceProvider);
    final key = (defaultTargetPlatform, locale, color, variant, classic, cinematic, _light, _dark);
    // Cache the most recent theme pair, never the application or its routes.
    if (key != _key) {
      ThemeData make(ColorScheme scheme) =>
          JmsTheme.theme(scheme, variant, locale: locale, useClassicInterface: classic);
      final light = make(color?.schemeLight ?? _light ?? JmsTheme.defaultScheme(Brightness.light));
      final dark = make(color?.schemeDark ?? _dark ?? JmsTheme.defaultScheme(Brightness.dark));
      final linux = defaultTargetPlatform == TargetPlatform.linux;
      _lightTheme = linux
          ? light
          : JmsTheme.applyChineseFontToTheme(lightTheme: light, darkTheme: dark, locale: locale);
      _darkTheme = linux ? dark : JmsTheme.applyChineseFontToDarkTheme(darkTheme: dark, locale: locale);
      if (cinematic) _darkTheme = JmsCinematicStyle.theme(_darkTheme);
      _key = key;
    }

    return ThemesData(light: _lightTheme, dark: _darkTheme, child: widget.child(_darkTheme, _lightTheme));
  }
}
