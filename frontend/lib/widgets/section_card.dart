import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Encadré d'une section : surface, bordure fine et angles peu arrondis.
class SectionCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.border),
      ),
      child: child,
    );
  }
}

/// Petit titre en capitales d'une section.
TextStyle sectionLabelStyle(Color color) => TextStyle(
  fontSize: 11,
  fontWeight: FontWeight.w800,
  letterSpacing: 1,
  color: color,
);
