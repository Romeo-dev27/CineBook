import 'package:flutter/material.dart';
import '../services/api_exception.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';

/// Libellés français des statuts de la bibliothèque personnelle.
const Map<String, String> watchStatusLabels = {
  'to_watch': 'À regarder',
  'watched': 'Vu',
  'favorite': 'Favori',
};

const Map<String, IconData> _statusIcons = {
  'to_watch': Icons.bookmark_add_outlined,
  'watched': Icons.check_circle_outline,
  'favorite': Icons.favorite_border,
};

/// Bouton unique « statut du titre » : affiche le statut actuel et propose de le changer
/// ou de retirer le titre de la bibliothèque.
class WatchStatusButton extends StatelessWidget {
  /// Statut actuel, ou null si le titre n'est pas dans la bibliothèque.
  final String? status;

  /// Action en cours : le bouton est désactivé (pas de double envoi).
  final bool busy;

  /// Nouveau statut choisi.
  final ValueChanged<String> onSelect;

  /// Retrait de la bibliothèque.
  final VoidCallback onRemove;

  const WatchStatusButton({
    super.key,
    required this.status,
    required this.onSelect,
    required this.onRemove,
    this.busy = false,
  });

  static const _removeValue = '__remove__';

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return PopupMenuButton<String>(
      enabled: !busy,
      tooltip: 'Statut du titre',
      onSelected: (value) =>
          value == _removeValue ? onRemove() : onSelect(value),
      itemBuilder: (context) => _menuItems(colors),
      child: _trigger(colors),
    );
  }

  /// Un choix par statut (coche sur le statut actuel), puis « Retirer » si le titre est dans la bibliothèque.
  List<PopupMenuEntry<String>> _menuItems(CineBookColors colors) {
    final current = status;
    return [
      for (final entry in watchStatusLabels.entries)
        PopupMenuItem<String>(
          value: entry.key,
          child: Row(
            children: [
              Icon(
                entry.key == current ? Icons.check : _statusIcons[entry.key],
                size: 18,
                color: entry.key == current ? colors.accent : null,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(entry.value, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
      if (current != null) ...[
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: _removeValue,
          child: Row(
            children: [
              Icon(Icons.delete_outline, size: 18, color: colors.ruby),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Retirer de ma bibliothèque',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.ruby),
                ),
              ),
            ],
          ),
        ),
      ],
    ];
  }

  /// Bouton visible : icône du statut (ou indicateur d'attente), libellé et flèche.
  Widget _trigger(CineBookColors colors) {
    final current = status;
    final label = current == null
        ? 'Ajouter à ma bibliothèque'
        : watchStatusLabels[current] ?? 'Dans ma bibliothèque';
    final icon = current == null
        ? Icons.add
        : _statusIcons[current] ?? Icons.bookmark_border;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        border: Border.all(
          color: current == null ? colors.border : colors.accent,
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  icon,
                  size: 18,
                  color: current == null ? null : colors.accent,
                ),
          const SizedBox(width: 8),
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
          const Icon(Icons.arrow_drop_down, size: 20),
        ],
      ),
    );
  }
}

/// Change (ou retire, si [status] est null) le statut d'un titre, puis confirme par un message
/// avec « Annuler ». Retourne vrai si le serveur a accepté la modification.
Future<bool> changeWatchStatus(
  BuildContext context,
  AuthService auth, {
  required int movieId,
  required String title,
  required String? status,
}) => _applyWatchStatus(
  ScaffoldMessenger.of(context),
  auth,
  movieId: movieId,
  title: title,
  status: status,
);

Future<bool> _applyWatchStatus(
  ScaffoldMessengerState messenger,
  AuthService auth, {
  required int movieId,
  required String title,
  required String? status,
  bool isUndo = false,
}) async {
  final previous = auth.watchStatusOf(movieId);
  try {
    if (status == null) {
      await auth.removeFromWatchlist(movieId);
    } else {
      await auth.addToWatchlist(movieId, status: status);
    }
  } catch (e) {
    final message = errorMessageFor(e);
    if (message != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
    return false;
  }
  messenger.hideCurrentSnackBar();
  final text = isUndo
      ? 'Modification annulée pour « $title ».'
      : status == null
      ? '« $title » retiré de votre bibliothèque.'
      : previous == null
      ? '« $title » ajouté : ${watchStatusLabels[status]?.toLowerCase()}.'
      : '« $title » : ${watchStatusLabels[status]?.toLowerCase()}.';
  messenger.showSnackBar(
    SnackBar(
      persist: false,
      duration: const Duration(seconds: 6),
      content: Text(text),
      action: isUndo
          ? null
          : SnackBarAction(
              label: 'Annuler',
              onPressed: () => _applyWatchStatus(
                messenger,
                auth,
                movieId: movieId,
                title: title,
                status: previous,
                isUndo: true,
              ),
            ),
    ),
  );
  return true;
}
