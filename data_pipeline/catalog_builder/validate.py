"""validate.py — Contrôles de cohérence des fichiers générés (aucun appel réseau)."""

import re
from datetime import date
from collections import Counter
from typing import Any, Dict, List

from . import settings as S
from .rules import normalize_title, year_of
from .selection import DIMENSIONS, _bounds

REQUIRED_FIELDS = ("id", "title", "release_date", "overview", "poster_path", "backdrop_path",
                   "vote_average", "vote_count", "genres", "original_language", "countries", "cells")
# « Bearer » seul ne suffit pas (un synopsis peut parler d'un « ring-bearer ») : il faut un jeton derrière.
SECRET_PATTERN = re.compile(r"(?i:api_key)|Bearer\s+[A-Za-z0-9._-]{20,}|eyJ[A-Za-z0-9_-]{20,}|\b[0-9a-fA-F]{32}\b")


def validate_outputs(selected: List[Dict[str, Any]], providers: Dict[str, Any],
                     locked_ids: List[int], raw_texts: List[str], target: int = S.TARGET_SIZE,
                     real_key: str = "") -> Dict[str, List[str]]:
    """Retourne {"errors": [...], "warnings": [...]}. Zéro erreur = fichiers utilisables."""
    errors: List[str] = []
    warnings: List[str] = []

    ids = [m["id"] for m in selected]
    if len(ids) != len(set(ids)):
        errors.append("ids TMDb en double dans la sélection")
    if len(selected) > target:
        errors.append(f"{len(selected)} films : dépasse l'objectif de {target}")
    elif len(selected) < target:
        warnings.append(f"{len(selected)} films seulement pour un objectif de {target}")

    titles = Counter((normalize_title(m["title"]), year_of(m["release_date"])) for m in selected)
    errors += [f"doublon titre/année : {t}" for t, n in titles.items() if n > 1]

    missing_locked = set(locked_ids) - set(ids)
    if missing_locked:
        errors.append(f"films actuels absents de la sélection : {sorted(missing_locked)}")

    for movie in selected:
        absent = [f for f in REQUIRED_FIELDS if not movie.get(f)]
        if absent and not movie.get("existing"):
            errors.append(f"film {movie.get('id')} : champs manquants {absent}")

    today = date.today().isoformat()
    for movie in selected:
        mid = movie.get("id")
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", movie.get("release_date") or "") or movie["release_date"] > today:
            errors.append(f"film {mid} : date de sortie invalide ou future")
        if not re.fullmatch(r"[a-z]{2}", movie.get("original_language") or ""):
            errors.append(f"film {mid} : code langue invalide")
        if any(not re.fullmatch(r"[A-Z]{2}", c) for c in movie.get("countries") or []):
            errors.append(f"film {mid} : code pays invalide")
        for field in ("poster_path", "backdrop_path"):
            if movie.get(field) and not re.fullmatch(r"/[A-Za-z0-9_-]+\.(jpg|png)", movie[field]):
                errors.append(f"film {mid} : chemin d'image {field} inattendu")
        if not isinstance(movie.get("genres"), list) or not all(isinstance(g, str) for g in movie["genres"]):
            errors.append(f"film {mid} : genres mal formés")

    counts = {dim: Counter(m["cells"][dim] for m in selected) for dim in DIMENSIONS}
    for dim, cells in _bounds(target).items():
        for cell, (lo, hi) in cells.items():
            if counts[dim][cell] > hi:
                warnings.append(f"{dim}={cell} dépasse son maximum ({counts[dim][cell]} > {hi})")
            if counts[dim][cell] < lo:
                warnings.append(f"{dim}={cell} sous son minimum ({counts[dim][cell]} < {lo})")

    if set(providers) != {str(i) for i in ids}:
        errors.append("watch_providers : les ids ne correspondent pas à la sélection")
    for movie_id, entries in providers.items():
        for entry in entries:
            if not {"id", "name", "logo_path"} <= set(entry):
                errors.append(f"watch_providers {movie_id} : entrée mal formée {entry}")
        names = [e.get("name") for e in entries]
        if len(names) != len(set(names)):
            errors.append(f"watch_providers {movie_id} : plateforme en double {names}")
        if any(e.get("id") == 2 or e.get("name") == "Apple TV Store" for e in entries):
            errors.append(f"watch_providers {movie_id} : Apple TV Store (location/achat) affiché comme disponibilité")
    if sum(1 for v in providers.values() if not v) > len(providers) * 0.5:
        warnings.append("plus de la moitié des films n'ont aucune plateforme en France")

    if real_key and any(real_key in text for text in raw_texts):
        errors.append("LA CLÉ TMDB EST PRÉSENTE dans un fichier généré : NE PAS le commiter")
    if any(SECRET_PATTERN.search(text) for text in raw_texts):
        errors.append("un fichier généré ressemble à une clé/jeton API : NE PAS le commiter")

    return {"errors": errors, "warnings": warnings}
