import 'package:flutter/material.dart';
import '../services/watch_country.dart';
import '../theme/app_theme.dart';

/// Choix du pays des disponibilités de streaming (Algérie par défaut, France en alternative).
/// Ne fait rien s'il n'y a pas de contrôleur (écran isolé) : le bouton n'est alors pas affiché.
class WatchCountrySelector extends StatelessWidget {
  const WatchCountrySelector({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = WatchCountryScope.controllerOf(context);
    if (controller == null) return const SizedBox.shrink();
    final current = WatchCountryScope.of(context);
    final colors = context.cineColors;
    return PopupMenuButton<String>(
      key: const ValueKey('watch-country-selector'),
      tooltip: 'Pays des disponibilités de streaming',
      initialValue: current,
      onSelected: controller.setCountry,
      itemBuilder: (context) => [
        for (final code in WatchCountry.supported)
          CheckedPopupMenuItem<String>(
            value: code,
            checked: code == current,
            child: Text(WatchCountry.label(code)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.public, size: 18, color: colors.textSecondary),
            const SizedBox(width: 4),
            Text(
              current,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
