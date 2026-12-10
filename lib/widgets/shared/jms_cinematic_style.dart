import 'package:material_ui/material_ui.dart';

abstract final class JmsCinematicStyle {
  static const canvasColor = Color(0xFF080B0C);
  static const panelColor = Color(0xFF101718);
  static const panelBorderColor = Color(0xFF344744);
  static const accentColor = Color(0xFFA8DFCD);

  static double contentInset(double width) => (width * .051).clamp(16.0, 112.0).toDouble();

  static ThemeData theme(ThemeData theme) {
    if (theme.brightness == Brightness.light) return theme;

    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        surface: canvasColor,
        surfaceContainerLowest: canvasColor,
        surfaceContainerLow: panelColor,
        surfaceContainer: const Color(0xFF162021),
        surfaceContainerHigh: const Color(0xFF1C2828),
        surfaceContainerHighest: const Color(0xFF243130),
        outlineVariant: panelBorderColor,
      ),
      canvasColor: canvasColor,
      scaffoldBackgroundColor: canvasColor,
    );
  }
}
