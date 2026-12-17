import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:chinese_font_library/chinese_font_library.dart';
import 'package:dynamic_color/dynamic_color.dart';

import 'package:jms/theme/fonts.dart';
import 'package:jms/theme/rounded_predictive_back.dart';
import 'package:jms/util/custom_color_themes.dart';
import 'package:jms/util/interface_motion.dart';

ColorScheme? generateDynamicColourSchemes(ColorScheme? theme, DynamicSchemeVariant dynamicSchemeVariant) {
  if (theme == null) return null;
  var base = ColorScheme.fromSeed(
    seedColor: theme.primary,
    dynamicSchemeVariant: dynamicSchemeVariant,
    brightness: theme.brightness,
  );

  var newScheme = _insertAdditionalColours(base);

  return newScheme.harmonized();
}

ColorScheme _insertAdditionalColours(ColorScheme scheme) => scheme.copyWith(
      surface: scheme.surface,
      surfaceDim: scheme.surfaceDim,
      surfaceBright: scheme.surfaceBright,
      surfaceContainerLowest: scheme.surfaceContainerLowest,
      surfaceContainerLow: scheme.surfaceContainerLow,
      surfaceContainer: scheme.surfaceContainer,
      surfaceContainerHigh: scheme.surfaceContainerHigh,
      surfaceContainerHighest: scheme.surfaceContainerHighest,
    );

class JmsTheme {
  static RoundedRectangleBorder get smallShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  static RoundedRectangleBorder get defaultShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  static RoundedRectangleBorder get largeShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(32));

  static BoxDecoration get defaultPosterDecoration => BoxDecoration(
        borderRadius: JmsTheme.smallShape.borderRadius,
        border: Border.all(width: 1, color: Colors.white.withAlpha(45)),
      );

  static ThemeData theme(ColorScheme? colorScheme, DynamicSchemeVariant dynamicSchemeVariant, {
    Locale? locale,
    bool useClassicInterface = false,
  }) {
    final ColorScheme? scheme = generateDynamicColourSchemes(colorScheme, dynamicSchemeVariant);

    final buttonSides = WidgetStateProperty.resolveWith(
      (states) {
        return BorderSide(
          width: 3,
          color: scheme?.onPrimaryContainer.withValues(alpha: states.contains(WidgetState.focused) ? 1.0 : 0.0) ??
              Colors.transparent,
        );
      },
    );

    final controlStyle = ButtonStyle(
      animationDuration: InterfaceMotion.feedback,
      shape: WidgetStatePropertyAll(smallShape),
      side: buttonSides,
    );
    final typography = ThemeData(useMaterial3: true, colorScheme: scheme);
    final textTheme = JmsFonts.interfaceTextTheme(
      typography.textTheme,
      locale: locale,
    );
    return ThemeData(
      useMaterial3: true,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: RoundedPredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
        },
      ),
      colorScheme: scheme,
      fontFamily: textTheme.bodyMedium?.fontFamily,
      primaryTextTheme: JmsFonts.interfaceTextTheme(typography.primaryTextTheme, locale: locale),
      sliderTheme: SliderThemeData(
        trackHeight: 8,
        thumbColor: colorScheme?.onSurface,
        valueIndicatorColor: colorScheme?.primaryContainer,
        valueIndicatorShape: const PaddleSliderValueIndicatorShape(),
        valueIndicatorTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme?.onPrimaryContainer,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: useClassicInterface ? 3 : 0,
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        shape: useClassicInterface ? smallShape : defaultShape,
      ),
      inputDecorationTheme: useClassicInterface
          ? null
          : const InputDecorationThemeData(
              filled: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
            ),
      expansionTileTheme: ExpansionTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: JmsTheme.defaultShape.borderRadius),
        collapsedShape: RoundedRectangleBorder(borderRadius: JmsTheme.defaultShape.borderRadius),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme?.secondaryContainer,
        foregroundColor: scheme?.onSecondaryContainer,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: scheme?.secondary,
        behavior: SnackBarBehavior.fixed,
        shape: RoundedRectangleBorder(borderRadius: JmsTheme.defaultShape.borderRadius),
        elevation: 5,
        dismissDirection: DismissDirection.horizontal,
      ),
      tooltipTheme: TooltipThemeData(
        textAlign: TextAlign.center,
        waitDuration: const Duration(milliseconds: 500),
        textStyle: TextStyle(
          color: scheme?.onSurface,
        ),
        decoration: BoxDecoration(
          borderRadius: defaultShape.borderRadius,
          color: scheme?.surface,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbIcon: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const Icon(Icons.check_rounded);
          }
          return null;
        }),
        trackOutlineWidth: const WidgetStatePropertyAll(1),
      ),
      navigationBarTheme: const NavigationBarThemeData(),
      dialogTheme: DialogThemeData(
        shape: useClassicInterface ? defaultShape : RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      scrollbarTheme: ScrollbarThemeData(
          radius: const Radius.circular(16),
          thumbColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.hovered)) {
              return colorScheme?.primary;
            }
            return null;
          })),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme?.surface,
      ),
      buttonTheme: ButtonThemeData(shape: defaultShape),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          shape: WidgetStatePropertyAll(useClassicInterface ? defaultShape : smallShape),
          backgroundColor: WidgetStatePropertyAll(useClassicInterface ? scheme?.secondaryContainer : scheme?.surfaceContainerHigh),
        ),
      ),
      menuButtonTheme: MenuButtonThemeData(style: controlStyle),
      chipTheme: ChipThemeData(
        side: BorderSide(width: 1, color: scheme?.onSurface.withValues(alpha: 0.05) ?? Colors.white),
        shape: defaultShape,
      ),
      popupMenuTheme: PopupMenuThemeData(
        shape: useClassicInterface ? defaultShape : smallShape,
        color: useClassicInterface ? scheme?.secondaryContainer : scheme?.surfaceContainerHigh,
        iconColor: useClassicInterface ? scheme?.onSecondaryContainer : scheme?.onSurfaceVariant,
        surfaceTintColor: useClassicInterface ? scheme?.onSecondaryContainer : Colors.transparent,
        elevation: useClassicInterface ? null : 2,
      ),
      listTileTheme: ListTileThemeData(
        shape: defaultShape,
      ),
      dividerTheme: DividerThemeData(
        indent: 6,
        endIndent: 6,
        color: scheme?.onSurface.withAlpha(30),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(smallShape),
          animationDuration: InterfaceMotion.feedback,
          backgroundColor: WidgetStateProperty.resolveWith((state) {
            if (state.contains(WidgetState.selected)) {
              return scheme?.primaryContainer;
            }
            return scheme?.surfaceContainer;
          }),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 8, horizontal: 12)),
          elevation: WidgetStatePropertyAll(useClassicInterface ? 5 : 0),
          side: const WidgetStatePropertyAll(BorderSide.none),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(style: controlStyle),
      elevatedButtonTheme: ElevatedButtonThemeData(style: controlStyle),
      filledButtonTheme: FilledButtonThemeData(style: controlStyle),
      outlinedButtonTheme: OutlinedButtonThemeData(style: controlStyle),
      textButtonTheme: TextButtonThemeData(style: controlStyle),
      textTheme: textTheme,
    );
  }

  static ColorScheme defaultScheme(Brightness brightness) {
    return ColorScheme.fromSeed(seedColor: ColorThemes.fladder.color, brightness: brightness);
  }

  /// Apply Chinese system font to a light theme (for Windows, macOS, Android, iOS)
  static ThemeData applyChineseFontToTheme({
    required ThemeData lightTheme,
    required ThemeData darkTheme,
    Locale? locale,
  }) {
    if (kIsWeb) return lightTheme;
    return lightTheme.copyWith(
      textTheme: _chineseTextTheme(lightTheme.textTheme, Brightness.light, locale),
      primaryTextTheme: _chineseTextTheme(lightTheme.primaryTextTheme, Brightness.light, locale),
    );
  }

  /// Apply Chinese system font to a dark theme (for Windows, macOS, Android, iOS)
  static ThemeData applyChineseFontToDarkTheme({required ThemeData darkTheme, Locale? locale}) {
    if (kIsWeb) return darkTheme;
    return darkTheme.copyWith(
      textTheme: _chineseTextTheme(darkTheme.textTheme, Brightness.dark, locale),
      primaryTextTheme: _chineseTextTheme(darkTheme.primaryTextTheme, Brightness.dark, locale),
    );
  }

  static TextTheme _chineseTextTheme(TextTheme textTheme, Brightness brightness, Locale? locale) {
    final isTraditionalChinese = locale?.languageCode == 'zh' &&
        (locale?.scriptCode == 'Hant' ||
            (locale?.scriptCode == null && {'TW', 'HK', 'MO'}.contains(locale?.countryCode)));
    if (defaultTargetPlatform == TargetPlatform.windows && isTraditionalChinese) {
      // Rubik remains the Latin face. All Chinese labels use the same TC glyphs,
      // including headings and primary text, instead of the package's SC fallback.
      return textTheme.apply(fontFamilyFallback: const [
        'Microsoft JhengHei UI',
        'Microsoft JhengHei',
        'Noto Sans TC',
        'sans-serif',
      ]);
    }
    final typography = Typography.material2021();
    final base = brightness == Brightness.dark ? typography.white : typography.black;
    return base.apply(fontFamilyFallback: SystemChineseFont.fontFamilyFallback).merge(textTheme);
  }
}
