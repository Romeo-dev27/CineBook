part of 'app_theme.dart';

/// Angles communs aux boutons, puces et listes.
const _compactShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(8)),
);

AppBarTheme _appBarTheme(CineBookColors colors, TextTheme textTheme) {
  return AppBarTheme(
    backgroundColor: colors.surface,
    foregroundColor: colors.textPrimary,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    centerTitle: false,
    titleTextStyle: textTheme.titleLarge,
    iconTheme: IconThemeData(color: colors.textSecondary, size: 22),
    actionsIconTheme: IconThemeData(color: colors.textSecondary, size: 22),
    shape: Border(bottom: BorderSide(color: colors.border)),
  );
}

CardThemeData _cardTheme(CineBookColors colors) {
  return CardThemeData(
    color: colors.surface,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: colors.border),
    ),
  );
}

DrawerThemeData _drawerTheme(CineBookColors colors) {
  return DrawerThemeData(
    backgroundColor: colors.surface,
    surfaceTintColor: Colors.transparent,
    scrimColor: Colors.black.withValues(alpha: 0.45),
    shape: const RoundedRectangleBorder(),
  );
}

DialogThemeData _dialogTheme(CineBookColors colors) {
  return DialogThemeData(
    backgroundColor: colors.surface,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: colors.border),
    ),
  );
}

InputDecorationTheme _inputDecorationTheme(
  CineBookColors colors,
  TextTheme textTheme,
) {
  return InputDecorationTheme(
    filled: true,
    fillColor: colors.surfaceElevated,
    hintStyle: textTheme.bodyMedium?.copyWith(color: colors.textMuted),
    labelStyle: textTheme.bodySmall?.copyWith(color: colors.textMuted),
    prefixIconColor: colors.textMuted,
    suffixIconColor: colors.textMuted,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    border: OutlineInputBorder(
      borderRadius: const BorderRadius.all(Radius.circular(8)),
      borderSide: BorderSide(color: colors.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: colors.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: colors.accent, width: 1.2),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: colors.ruby),
    ),
  );
}

ElevatedButtonThemeData _elevatedButtonTheme(
  CineBookColors colors,
  TextTheme textTheme,
) {
  return ElevatedButtonThemeData(
    style: ElevatedButton.styleFrom(
      backgroundColor: colors.accent,
      foregroundColor: colors.onAccent,
      disabledBackgroundColor: colors.surfaceElevated,
      disabledForegroundColor: colors.textMuted,
      elevation: 0,
      minimumSize: const Size(0, 46),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      shape: _compactShape,
      textStyle: textTheme.labelLarge,
    ),
  );
}

OutlinedButtonThemeData _outlinedButtonTheme(
  CineBookColors colors,
  TextTheme textTheme,
) {
  return OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      foregroundColor: colors.textPrimary,
      disabledForegroundColor: colors.textMuted,
      side: BorderSide(color: colors.border),
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      shape: _compactShape,
      textStyle: textTheme.labelLarge,
    ),
  );
}

TextButtonThemeData _textButtonTheme(
  CineBookColors colors,
  TextTheme textTheme,
) {
  return TextButtonThemeData(
    style: TextButton.styleFrom(
      foregroundColor: colors.accent,
      disabledForegroundColor: colors.textMuted,
      shape: _compactShape,
      textStyle: textTheme.labelLarge,
    ),
  );
}

IconButtonThemeData _iconButtonTheme(CineBookColors colors) {
  return IconButtonThemeData(
    style: IconButton.styleFrom(
      foregroundColor: colors.textSecondary,
      minimumSize: const Size(40, 40),
      shape: _compactShape,
    ),
  );
}

ChipThemeData _chipTheme(CineBookColors colors, TextTheme textTheme) {
  return ChipThemeData(
    backgroundColor: colors.surfaceElevated,
    selectedColor: colors.accent,
    disabledColor: colors.surfaceElevated,
    side: BorderSide(color: colors.border),
    shape: _compactShape,
    labelStyle: textTheme.bodySmall?.copyWith(
      color: colors.textPrimary,
      fontWeight: FontWeight.w600,
    ),
    secondaryLabelStyle: textTheme.bodySmall?.copyWith(
      color: colors.onAccent,
      fontWeight: FontWeight.w700,
    ),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  );
}

SliderThemeData _sliderTheme(CineBookColors colors) {
  return SliderThemeData(
    activeTrackColor: colors.accent,
    inactiveTrackColor: colors.surfaceElevated,
    thumbColor: colors.accent,
    overlayColor: colors.accent.withValues(alpha: 0.12),
    trackHeight: 3,
    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
  );
}

DividerThemeData _dividerTheme(CineBookColors colors) {
  return DividerThemeData(color: colors.border, thickness: 1, space: 1);
}

ListTileThemeData _listTileTheme(CineBookColors colors, TextTheme textTheme) {
  return ListTileThemeData(
    iconColor: colors.textMuted,
    textColor: colors.textPrimary,
    subtitleTextStyle: textTheme.bodySmall,
    titleTextStyle: textTheme.titleSmall,
    shape: _compactShape,
  );
}

ExpansionTileThemeData _expansionTileTheme(CineBookColors colors) {
  return ExpansionTileThemeData(
    iconColor: colors.accent,
    collapsedIconColor: colors.textMuted,
    tilePadding: EdgeInsets.zero,
    childrenPadding: EdgeInsets.zero,
    shape: const Border(),
    collapsedShape: const Border(),
  );
}

ProgressIndicatorThemeData _progressIndicatorTheme(CineBookColors colors) {
  return ProgressIndicatorThemeData(
    color: colors.accent,
    linearTrackColor: colors.surfaceElevated,
    circularTrackColor: colors.surfaceElevated,
  );
}

SnackBarThemeData _snackBarTheme(CineBookColors colors, TextTheme textTheme) {
  return SnackBarThemeData(
    backgroundColor: colors.surfaceElevated,
    contentTextStyle: textTheme.bodyMedium?.copyWith(color: colors.textPrimary),
    actionTextColor: colors.goldLight,
    elevation: 0,
    behavior: SnackBarBehavior.floating,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: colors.border),
    ),
  );
}

TooltipThemeData _tooltipTheme(CineBookColors colors, Brightness brightness) {
  return TooltipThemeData(
    decoration: BoxDecoration(
      color: colors.textPrimary,
      borderRadius: BorderRadius.circular(4),
    ),
    textStyle: TextStyle(
      fontFamily: AppTheme.bodyFont,
      fontSize: 11,
      color: brightness == Brightness.dark ? colors.background : colors.surface,
    ),
  );
}

ScrollbarThemeData _scrollbarTheme(CineBookColors colors) {
  return ScrollbarThemeData(
    thumbColor: WidgetStateProperty.all(colors.border),
    trackColor: WidgetStateProperty.all(Colors.transparent),
    radius: const Radius.circular(4),
    thickness: WidgetStateProperty.all(5),
  );
}

PopupMenuThemeData _popupMenuTheme(CineBookColors colors, TextTheme textTheme) {
  return PopupMenuThemeData(
    color: colors.surface,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: colors.border),
    ),
    textStyle: textTheme.bodyMedium,
  );
}
