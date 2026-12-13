import 'package:flutter/material.dart';

/// Demande une confirmation avant une action ; vrai seulement si elle est acceptée.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required Widget title,
  required Widget content,
  required Widget action,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: title,
      content: content,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Annuler'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: action,
        ),
      ],
    ),
  );
  return confirmed == true;
}
