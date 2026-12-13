part of 'app_theme.dart';

/// Hiérarchie typographique : titres en Bodoni Moda, texte en DM Sans.
TextTheme _textTheme(TextTheme base, CineBookColors colors) {
  final title = colors.textPrimary;
  final body = colors.textSecondary;
  return base.copyWith(
    displayLarge: _display(title, size: 52, height: 1.02, spacing: -1.4),
    displayMedium: _display(title, size: 40, height: 1.05, spacing: -1),
    displaySmall: _display(title, size: 30, height: 1.1, spacing: -0.6),
    headlineSmall: _display(title, size: 24, height: 1.15),
    titleLarge: _label(title, size: 18),
    titleMedium: _label(title, size: 15),
    titleSmall: _label(title, size: 13),
    bodyLarge: TextStyle(fontSize: 15, height: 1.5, color: body),
    bodyMedium: TextStyle(fontSize: 13, height: 1.5, color: body),
    bodySmall: TextStyle(fontSize: 11, height: 1.45, color: colors.textMuted),
    labelLarge: _label(title, size: 12, spacing: 0.5),
    labelMedium: _label(body, size: 10, spacing: 0.9),
    labelSmall: _label(colors.textMuted, size: 9, spacing: 1.1),
  );
}

TextStyle _display(
  Color color, {
  required double size,
  required double height,
  double? spacing,
}) {
  return TextStyle(
    fontFamily: AppTheme.displayFont,
    fontSize: size,
    fontWeight: FontWeight.w600,
    height: height,
    letterSpacing: spacing,
    color: color,
  );
}

TextStyle _label(Color color, {required double size, double? spacing}) {
  return TextStyle(
    fontSize: size,
    fontWeight: FontWeight.w700,
    letterSpacing: spacing,
    color: color,
  );
}
