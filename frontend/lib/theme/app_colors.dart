import 'package:flutter/material.dart';

class CineBookColors extends ThemeExtension<CineBookColors> {
  final Color background;
  final Color surface;
  final Color surfaceElevated;
  final Color border;
  final Color accent;
  final Color onAccent;
  final Color gold;
  final Color goldLight;
  final Color cyan;
  final Color purple;
  final Color emerald;
  final Color ruby;
  final Color amber;
  final Color lime;
  final Color orange;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color posterPlaceholder;

  const CineBookColors({
    required this.background,
    required this.surface,
    required this.surfaceElevated,
    required this.border,
    required this.accent,
    required this.onAccent,
    required this.gold,
    required this.goldLight,
    required this.cyan,
    required this.purple,
    required this.emerald,
    required this.ruby,
    required this.amber,
    required this.lime,
    required this.orange,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.posterPlaceholder,
  });

  static const dark = CineBookColors(
    background: Color(0xFF101214),
    surface: Color(0xFF17191C),
    surfaceElevated: Color(0xFF222529),
    border: Color(0xFF35393D),
    accent: Color(0xFFD8B36D),
    onAccent: Color(0xFF1B1509),
    gold: Color(0xFFD8B36D),
    goldLight: Color(0xFFF0D8A4),
    cyan: Color(0xFF79B7BD),
    purple: Color(0xFFAAA0CA),
    emerald: Color(0xFF7DB79C),
    ruby: Color(0xFFDB7C80),
    amber: Color(0xFFD8B36D),
    lime: Color(0xFFADBD8B),
    orange: Color(0xFFD09870),
    textPrimary: Color(0xFFF2EFE8),
    textSecondary: Color(0xFFB9B7B0),
    textMuted: Color(0xFF858781),
    posterPlaceholder: Color(0xFF2B2F33),
  );

  static const light = CineBookColors(
    background: Color(0xFFF2EFE8),
    surface: Color(0xFFFCFAF5),
    surfaceElevated: Color(0xFFE8E3D9),
    border: Color(0xFFD3CCC0),
    accent: Color(0xFF8E3038),
    onAccent: Color(0xFFFFFFFF),
    gold: Color(0xFF986A27),
    goldLight: Color(0xFF744C18),
    cyan: Color(0xFF2B6C73),
    purple: Color(0xFF6B5C91),
    emerald: Color(0xFF356B55),
    ruby: Color(0xFFA13C43),
    amber: Color(0xFF986A27),
    lime: Color(0xFF65713B),
    orange: Color(0xFFA35E34),
    textPrimary: Color(0xFF1D1D1B),
    textSecondary: Color(0xFF575750),
    textMuted: Color(0xFF78776F),
    posterPlaceholder: Color(0xFFDDD7CB),
  );

  @override
  CineBookColors copyWith({
    Color? background,
    Color? surface,
    Color? surfaceElevated,
    Color? border,
    Color? accent,
    Color? onAccent,
    Color? gold,
    Color? goldLight,
    Color? cyan,
    Color? purple,
    Color? emerald,
    Color? ruby,
    Color? amber,
    Color? lime,
    Color? orange,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? posterPlaceholder,
  }) {
    return CineBookColors(
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      border: border ?? this.border,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      gold: gold ?? this.gold,
      goldLight: goldLight ?? this.goldLight,
      cyan: cyan ?? this.cyan,
      purple: purple ?? this.purple,
      emerald: emerald ?? this.emerald,
      ruby: ruby ?? this.ruby,
      amber: amber ?? this.amber,
      lime: lime ?? this.lime,
      orange: orange ?? this.orange,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      posterPlaceholder: posterPlaceholder ?? this.posterPlaceholder,
    );
  }

  @override
  CineBookColors lerp(ThemeExtension<CineBookColors>? other, double t) {
    if (other is! CineBookColors) return this;
    return CineBookColors(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      border: Color.lerp(border, other.border, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      gold: Color.lerp(gold, other.gold, t)!,
      goldLight: Color.lerp(goldLight, other.goldLight, t)!,
      cyan: Color.lerp(cyan, other.cyan, t)!,
      purple: Color.lerp(purple, other.purple, t)!,
      emerald: Color.lerp(emerald, other.emerald, t)!,
      ruby: Color.lerp(ruby, other.ruby, t)!,
      amber: Color.lerp(amber, other.amber, t)!,
      lime: Color.lerp(lime, other.lime, t)!,
      orange: Color.lerp(orange, other.orange, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      posterPlaceholder: Color.lerp(
        posterPlaceholder,
        other.posterPlaceholder,
        t,
      )!,
    );
  }
}

extension CineBookThemeContext on BuildContext {
  CineBookColors get cineColors =>
      Theme.of(this).extension<CineBookColors>() ?? CineBookColors.dark;
}
