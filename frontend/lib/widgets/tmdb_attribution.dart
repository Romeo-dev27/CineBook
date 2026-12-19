import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Mention d'attribution exigée par TMDB (données, affiches et visuels des films).
/// Affichée en bas des pages qui présentent des films, en texte discret.
class TmdbAttribution extends StatelessWidget {
  const TmdbAttribution({super.key});

  static const String text =
      'Données et visuels des films fournis par TMDB. '
      'Disponibilités de streaming : source JustWatch. '
      'Ce produit utilise l’API TMDB mais n’est ni approuvé ni certifié par TMDB.';

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 32, 0, 8),
      child: Text(
        text,
        key: const ValueKey('tmdb-attribution'),
        textAlign: TextAlign.center,
        style: TextStyle(color: colors.textMuted, fontSize: 12, height: 1.4),
      ),
    );
  }
}
