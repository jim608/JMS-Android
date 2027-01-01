import 'package:material_ui/material_ui.dart';

import 'package:jms/util/adaptive_layout/adaptive_layout.dart';

abstract final class JmsCinematicStyle {
  static const canvasColor = Color(0xFF090B0F);
  static const panelColor = Color(0xFF1B2026);
  static const panelBorderColor = Color(0xFF333A41);
  static const accentColor = Color(0xFFF5F5F7);
  static const ice = Color(0xFFA8EAF0);

  static Color selection(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? ice : const Color(0xFF006674);

  static BoxDecoration surface(BuildContext context, {double radius = 22, bool floating = false}) {
    final colors = Theme.of(context).colorScheme;
    return BoxDecoration(
      color: colors.surfaceContainer.withValues(alpha: floating ? .94 : 1),
      border: Border.all(color: colors.onSurface.withValues(alpha: floating ? .15 : .08)),
      borderRadius: BorderRadius.circular(radius),
      boxShadow: floating ? const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 5))] : null,
    );
  }

  static double contentInset(double width) => (width * .051).clamp(16.0, 112.0).toDouble();

  static EdgeInsets contentPadding(BuildContext context) {
    final safe = AdaptiveLayout.adaptivePadding(context, horizontalPadding: 0);
    final width = MediaQuery.sizeOf(context).width - safe.horizontal;
    return safe + EdgeInsets.symmetric(horizontal: contentInset(width));
  }

  static ThemeData theme(ThemeData theme) {
    if (theme.brightness == Brightness.light) return theme;

    const secondaryText = Color(0xFFC0C7D0);
    const selected = Color(0xFF29353C);
    const quiet = Color(0xFF14181D);
    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        primary: Colors.white,
        onPrimary: canvasColor,
        primaryContainer: panelBorderColor,
        onPrimaryContainer: accentColor,
        secondary: ice,
        onSecondary: canvasColor,
        secondaryContainer: selected,
        onSecondaryContainer: ice,
        surface: canvasColor,
        onSurface: accentColor,
        onSurfaceVariant: secondaryText,
        surfaceTint: Colors.transparent,
        surfaceContainerLowest: canvasColor,
        surfaceContainerLow: quiet,
        surfaceContainer: panelColor,
        surfaceContainerHigh: const Color(0xFF262C33),
        surfaceContainerHighest: panelBorderColor,
        outlineVariant: panelBorderColor,
      ),
      textTheme: theme.textTheme.apply(bodyColor: accentColor, displayColor: accentColor),
      cardColor: panelColor,
      dividerTheme: theme.dividerTheme.copyWith(color: panelBorderColor, thickness: .7),
      progressIndicatorTheme: theme.progressIndicatorTheme.copyWith(color: ice, linearTrackColor: panelBorderColor),
      sliderTheme: theme.sliderTheme.copyWith(
        activeTrackColor: ice,
        thumbColor: Colors.white,
        inactiveTrackColor: panelBorderColor,
      ),
      switchTheme: theme.switchTheme.copyWith(
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return null;
          return states.contains(WidgetState.selected) ? ice : panelBorderColor;
        }),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return null;
          return states.contains(WidgetState.selected) ? canvasColor : secondaryText;
        }),
      ),
      dialogTheme: theme.dialogTheme.copyWith(
        backgroundColor: panelColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      ),
      bottomSheetTheme: theme.bottomSheetTheme.copyWith(
        backgroundColor: panelColor,
        modalBackgroundColor: panelColor,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      popupMenuTheme: theme.popupMenuTheme.copyWith(
        color: panelColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      canvasColor: canvasColor,
      scaffoldBackgroundColor: canvasColor,
    );
  }
}
