"""
search_utils.py — Normalisation de texte pour la recherche de films par titre.

Une seule fonction, partagée par le modèle (qui mémorise le titre normalisé), la migration
(qui remplit les films déjà présents) et la route de recherche (qui normalise la requête).
Utiliser la même fonction partout garantit que « Amélie » et « amelie » se retrouvent.
"""

import unicodedata


def normalize_text(text: str) -> str:
    """Minuscules, sans accents, sans espaces autour : « Amélie » -> « amelie »."""
    return "".join(
        c for c in unicodedata.normalize("NFD", text or "")
        if unicodedata.category(c) != "Mn"
    ).lower().strip()
