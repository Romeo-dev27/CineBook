"""
catalog_builder — Outil hors ligne pour préparer le catalogue de ~1 000 films.

Étapes (voir docs/CATALOGUE_PHASE2.md) :
  collect  → candidats TMDb (discover)         → cache local
  enrich   → détails + plateformes (1 requête/film) → cache local
  select   → sélection équilibrée par quotas   → selection.json, rapport, providers
  validate → contrôles de cohérence des fichiers générés

Rien ici ne touche à la base de production ni au catalogue de 142 films.
"""
