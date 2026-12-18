import 'package:flutter/material.dart';

/// Grille responsive à hauteur de ligne égale : le nombre de colonnes suit la
/// largeur disponible (2 sur mobile, jusqu'à 6 sur grand écran). Les cartes
/// d'une même ligne ont la même hauteur même si leur contenu diffère.
class RecommendationGrid extends StatelessWidget {
  final List<Widget> children;
  final double gap;

  const RecommendationGrid({super.key, required this.children, this.gap = 14});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final minTile = width >= 600 ? 210.0 : 150.0;
        final columns = ((width + gap) / (minTile + gap)).floor().clamp(1, 6);
        final rows = <Widget>[];
        for (var start = 0; start < children.length; start += columns) {
          final end = (start + columns).clamp(0, children.length);
          final slice = children.sublist(start, end);
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < columns; i++) ...[
                    if (i > 0) SizedBox(width: gap),
                    Expanded(
                      child: i < slice.length ? slice[i] : const SizedBox(),
                    ),
                  ],
                ],
              ),
            ),
          );
          if (end < children.length) rows.add(SizedBox(height: gap));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }
}
