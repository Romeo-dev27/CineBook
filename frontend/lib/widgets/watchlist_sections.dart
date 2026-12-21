import 'package:flutter/material.dart';
import '../models/user.dart';

/// Les trois catégories de la bibliothèque personnelle, communes à l'Espace
/// Personnel et au panneau Watchlist : (statut, libellé, icône).
const watchlistSections = <(String, String, IconData)>[
  ('to_watch', 'À regarder', Icons.bookmark_add_outlined),
  ('watched', 'Déjà vus', Icons.check_circle_outline),
  ('favorite', 'Favoris', Icons.favorite_border),
];

/// Titres d'une catégorie. Un statut inconnu compte comme « À regarder » :
/// un titre n'apparaît donc que dans une seule catégorie.
List<WatchlistItem> watchlistItemsOf(
  String status,
  List<WatchlistItem> items,
) => items
    .where(
      (i) =>
          i.status == status ||
          (status == 'to_watch' &&
              !const ['watched', 'favorite'].contains(i.status)),
    )
    .toList();
