import 'package:flutter/material.dart';
import 'app_colors.dart';

export 'app_colors.dart';

part 'app_text_theme.dart';
part 'app_component_themes.dart';

class AppTheme {
  static const String displayFont = 'Bodoni Moda';
  static const String bodyFont = 'DM Sans';

  static ThemeData get lightTheme =>
      _build(brightness: Brightness.light, colors: CineBookColors.light);

  static ThemeData get darkTheme =>
      _build(brightness: Brightness.dark, colors: CineBookColors.dark);

  static ThemeData _build({
    required Brightness brightness,
    required CineBookColors colors,
  }) {
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: colors.accent,
      onPrimary: colors.onAccent,
      secondary: colors.cyan,
      onSecondary: brightness == Brightness.dark
          ? const Color(0xFF102024)
          : const Color(0xFFFFFFFF),
      surface: colors.surface,
      onSurface: colors.textPrimary,
      surfaceContainerHighest: colors.surfaceElevated,
      onSurfaceVariant: colors.textSecondary,
      outline: colors.border,
      error: colors.ruby,
      onError: brightness == Brightness.dark
          ? const Color(0xFF251013)
          : const Color(0xFFFFFFFF),
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: bodyFont,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colors.background,
      canvasColor: colors.background,
      primaryColor: colors.accent,
      visualDensity: VisualDensity.standard,
      extensions: [colors],
    );
    final textTheme = _textTheme(base.textTheme, colors);
    return base.copyWith(
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      appBarTheme: _appBarTheme(colors, textTheme),
      cardTheme: _cardTheme(colors),
      drawerTheme: _drawerTheme(colors),
      dialogTheme: _dialogTheme(colors),
      inputDecorationTheme: _inputDecorationTheme(colors, textTheme),
      elevatedButtonTheme: _elevatedButtonTheme(colors, textTheme),
      outlinedButtonTheme: _outlinedButtonTheme(colors, textTheme),
      textButtonTheme: _textButtonTheme(colors, textTheme),
      iconButtonTheme: _iconButtonTheme(colors),
      chipTheme: _chipTheme(colors, textTheme),
      sliderTheme: _sliderTheme(colors),
      dividerTheme: _dividerTheme(colors),
      listTileTheme: _listTileTheme(colors, textTheme),
      expansionTileTheme: _expansionTileTheme(colors),
      progressIndicatorTheme: _progressIndicatorTheme(colors),
      snackBarTheme: _snackBarTheme(colors, textTheme),
      tooltipTheme: _tooltipTheme(colors, brightness),
      scrollbarTheme: _scrollbarTheme(colors),
      popupMenuTheme: _popupMenuTheme(colors, textTheme),
    );
  }
}
