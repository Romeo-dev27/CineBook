import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Échec de chargement avec relance, à distinguer d'une liste réellement vide.
class LoadErrorNotice extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  /// Message et bouton côte à côte, pour les écrans peu hauts.
  final bool compact;

  const LoadErrorNotice({
    super.key,
    required this.message,
    this.onRetry,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final text = Text(
      message,
      textAlign: compact ? TextAlign.start : TextAlign.center,
      style: TextStyle(color: colors.ruby, fontSize: 13, height: 1.4),
    );
    final retry = OutlinedButton.icon(
      onPressed: onRetry,
      icon: const Icon(Icons.refresh, size: 16),
      label: const Text('Réessayer'),
    );
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Expanded(child: text),
            const SizedBox(width: 12),
            retry,
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [text, const SizedBox(height: 8), retry],
      ),
    );
  }
}
