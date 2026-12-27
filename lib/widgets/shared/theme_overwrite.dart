import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/artwork_color_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/theme.dart';

class ThemeOverwrite extends ConsumerStatefulWidget {
  const ThemeOverwrite({super.key, this.image, this.color, required this.child});

  final ImageProvider? image;
  final Color? color;
  final Widget Function(BuildContext) child;

  @override
  ConsumerState<ThemeOverwrite> createState() => _ThemeOverwriteState();
}

class _ThemeOverwriteState extends ConsumerState<ThemeOverwrite> {
  Object? _cachedThemeKey;
  ThemeData? _cachedTheme;

  @override
  Widget build(BuildContext context) {
    // Keep the child subtree and its scroll / editing state when the color arrives.
    return Theme(data: _theme(context), child: Builder(builder: widget.child));
  }

  ThemeData _theme(BuildContext context) {
    final deriveColorFromItem = ref.watch(clientSettingsProvider.select((value) => value.deriveColorsFromItem));
    if (!deriveColorFromItem) return Theme.of(context);

    final schemeVariant = ref.watch(clientSettingsProvider.select((value) => value.schemeVariant));
    final classic = ref.watch(classicInterfaceProvider);
    final amoledBlack = ref.watch(clientSettingsProvider.select((value) => value.amoledBlack));
    final isDarkTheme = Theme.brightnessOf(context) == Brightness.dark;
    final image = widget.image;
    final effectiveColor = image == null ? widget.color : ref.watch(artworkColorProvider(image)).asData?.value;
    final amoledOverwrite = amoledBlack && isDarkTheme ? Colors.black : null;

    final locale = Localizations.localeOf(context);
    final themeKey = (effectiveColor, isDarkTheme, schemeVariant, amoledOverwrite, locale, classic);
    if (effectiveColor != null && themeKey != _cachedThemeKey) {
      final newColorScheme = ColorScheme.fromSeed(
        seedColor: effectiveColor,
        brightness: Theme.brightnessOf(context),
        dynamicSchemeVariant: schemeVariant,
      );
      _cachedThemeKey = themeKey;
      _cachedTheme = JmsTheme.theme(newColorScheme, schemeVariant, locale: locale, useClassicInterface: classic)
          .copyWith(
            scaffoldBackgroundColor: amoledOverwrite,
            cardColor: amoledOverwrite,
            canvasColor: amoledOverwrite,
            colorScheme: newColorScheme.copyWith(
              surface: amoledOverwrite,
              surfaceContainerHighest: amoledOverwrite,
              surfaceContainerLow: amoledOverwrite,
            ),
          );
    }

    if (effectiveColor != null) return _cachedTheme!;
    final parent = Theme.of(context);
    return amoledOverwrite == null
        ? parent
        : parent.copyWith(scaffoldBackgroundColor: Colors.black, cardColor: Colors.black, canvasColor: Colors.black);
  }
}
