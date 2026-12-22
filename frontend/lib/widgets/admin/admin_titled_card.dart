import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../section_card.dart';

/// Carte du tableau de bord administrateur : un titre en petites capitales
/// suivi du contenu. Factorise l'enveloppe commune aux cartes de statistiques.
class AdminTitledCard extends StatelessWidget {
  final String title;

  /// Espace vertical entre le titre et le premier élément de [children].
  final double gap;
  final List<Widget> children;

  const AdminTitledCard({
    super.key,
    required this.title,
    required this.children,
    this.gap = 12,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return SectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: sectionLabelStyle(colors.accent)),
          SizedBox(height: gap),
          ...children,
        ],
      ),
    );
  }
}
