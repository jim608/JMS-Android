import 'package:material_ui/material_ui.dart';

abstract final class JmsCinematicStyle {
  static const canvasColor = Color(0xFF08090B);
  static const panelColor = Color(0xFF151619);
  static const panelBorderColor = Color(0xFF303136);
  static const accentColor = Color(0xFFF5F5F7);

  static double contentInset(double width) => (width * .051).clamp(16.0, 112.0).toDouble();

  static ThemeData theme(ThemeData theme) {
    if (theme.brightness == Brightness.light) return theme;

    const secondaryText = Color(0xFFC3C4CA);
    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        primary: Colors.white,
        onPrimary: canvasColor,
        primaryContainer: panelBorderColor,
        onPrimaryContainer: accentColor,
        secondary: secondaryText,
        onSecondary: canvasColor,
        secondaryContainer: const Color(0xFF25262B),
        onSecondaryContainer: accentColor,
        surface: canvasColor,
        onSurface: accentColor,
        onSurfaceVariant: secondaryText,
        surfaceTint: Colors.transparent,
        surfaceContainerLowest: canvasColor,
        surfaceContainerLow: panelColor,
        surfaceContainer: const Color(0xFF1C1D21),
        surfaceContainerHigh: const Color(0xFF25262B),
        surfaceContainerHighest: panelBorderColor,
        outlineVariant: panelBorderColor,
      ),
      textTheme: theme.textTheme.apply(bodyColor: accentColor, displayColor: accentColor),
      canvasColor: canvasColor,
      scaffoldBackgroundColor: canvasColor,
    );
  }
}
