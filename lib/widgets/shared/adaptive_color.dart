import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/widgets/shared/jms_cinematic_style.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/themes_data.dart';

class AdaptiveColor extends ConsumerStatefulWidget {
  final Widget Function(ThemeData dark, ThemeData light) child;
  const AdaptiveColor({required this.child, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => AdaptiveColorState();
}

class AdaptiveColorState extends ConsumerState<AdaptiveColor> with WidgetsBindingObserver {
  ColorScheme? _light;
  ColorScheme? _dark;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fetchColors();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _fetchColors();
    }
  }

  Future<void> _fetchColors() async {
    try {
      final corePalette = await DynamicColorPlugin.getCorePalette();
      if (corePalette != null) {
        final light = corePalette.toColorScheme(brightness: Brightness.light);
        final dark = corePalette.toColorScheme(brightness: Brightness.dark);
        if (light == _light && dark == _dark) return;
        if (mounted) {
          setState(() {
            _light = light;
            _dark = dark;
          });
        }
        return;
      }
    } on PlatformException {
      if (kDebugMode) debugPrint('dynamic_color: Failed to obtain core palette.');
    }

    try {
      final accentColor = await DynamicColorPlugin.getAccentColor();
      if (accentColor != null && mounted) {
        setState(() {
          _light = ColorScheme.fromSeed(seedColor: accentColor, brightness: Brightness.light);
          _dark = ColorScheme.fromSeed(seedColor: accentColor, brightness: Brightness.dark);
        });
        return;
      }
    } on PlatformException {
      if (kDebugMode) debugPrint('dynamic_color: Failed to obtain accent color.');
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isLinux = defaultTargetPlatform == TargetPlatform.linux;
    final locale =
        ref.watch(clientSettingsProvider.select((value) => value.selectedLocale)) ??
        WidgetsBinding.instance.platformDispatcher.locale;
    final themeColor = ref.watch(clientSettingsProvider.select((value) => value.themeColor));
    final schemeVariant = ref.watch(clientSettingsProvider.select((value) => value.schemeVariant));
    final classic = ref.watch(classicInterfaceProvider);
    final baseLightTheme = FladderTheme.theme(
      themeColor?.schemeLight ?? _light ?? FladderTheme.defaultScheme(Brightness.light),
      schemeVariant,
      locale: locale,
      useClassicInterface: classic,
    );
    final baseDarkTheme = FladderTheme.theme(
      themeColor?.schemeDark ?? _dark ?? FladderTheme.defaultScheme(Brightness.dark),
      schemeVariant,
      locale: locale,
      useClassicInterface: classic,
    );

    // Apply fonts
    final lightTheme = isLinux
        ? baseLightTheme
        : FladderTheme.applyChineseFontToTheme(lightTheme: baseLightTheme, darkTheme: baseDarkTheme, locale: locale);

    final darkWithFont = isLinux
        ? baseDarkTheme
        : FladderTheme.applyChineseFontToDarkTheme(darkTheme: baseDarkTheme, locale: locale);
    final darkTheme = ref.watch(adaptiveCinematicInterfaceProvider)
        ? JmsCinematicStyle.theme(darkWithFont)
        : darkWithFont;

    return ThemesData(light: lightTheme, dark: darkTheme, child: widget.child(darkTheme, lightTheme));
  }
}
