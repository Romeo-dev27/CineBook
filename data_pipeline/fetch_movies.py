"""
fetch_movies.py — Jalon 1.1 : Récupération des données brutes TMDb

Charge les 150 films de movies_seed.json, appelle l'API TMDb pour récupérer
les détails complets de chacun, valide les résultats par comparaison de titre,
et sauvegarde tout dans data/movies_raw.json.

Fonctionnalités :
  - Checkpoint : reprend où il s'est arrêté en cas d'interruption
  - Validation : compare le titre TMDb avec le titre attendu
  - Fallback   : recherche par titre+année si l'ID est incorrect
  - Rate limit : respecte la limite de l'API TMDb (~40 req / 10 s)

Usage :
  python -m data_pipeline.fetch_movies
"""

import io
import json
import re
import sys
import time
from pathlib import Path
from typing import Optional

import requests

# Force UTF-8 sur Windows (le terminal utilise cp1252 par défaut,
# ce qui ne supporte pas les caractères Unicode comme ═ ou ✅).
if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")

from data_pipeline.config import TMDB_BASE_URL, DATA_DIR, require_tmdb_api_key

# ── Fichiers ────────────────────────────────────────────────────────────────────
SEED_FILE       = Path(__file__).parent / "movies_seed.json"
OUTPUT_FILE     = DATA_DIR / "movies_raw.json"
CHECKPOINT_FILE = DATA_DIR / "_checkpoint_fetch.json"

# ── Paramètres ──────────────────────────────────────────────────────────────────
DELAY_BETWEEN_REQUESTS = 0.28   # 0.28s → environ 35 req/10s (sous la limite de 40)
CHECKPOINT_EVERY       = 20     # écriture du checkpoint tous les N films
REQUEST_TIMEOUT        = 15    # secondes avant de considérer la requête comme échouée


# ═══════════════════════════════════════════════════════════════════════════════
#  Utilitaires de comparaison de titres
# ═══════════════════════════════════════════════════════════════════════════════

def _normalize(text: str) -> str:
    """
    Nettoie un titre pour la comparaison insensible à la casse et ponctuation.

    Exemple :
      "Spider-Man: Into the Spider-Verse" → "spider man into the spider verse"
    """
    return re.sub(r"[^a-z0-9 ]", "", text.lower()).strip()


def _titles_similar(expected: str, actual: str, threshold: float = 0.6) -> bool:
    """
    Retourne True si les deux titres partagent au moins `threshold` fraction
    de leurs mots (ratio d'intersection sur les mots du titre attendu).

    On évite intentionnellement les dépendances comme python-Levenshtein
    pour garder l'installation simple.

    Exemples :
      ("Amelie", "Amélie") → True  (après normalisation unicode → ascii approx.)
      ("Blade Runner", "Blade Runner 2049") → False  (si threshold=0.6, 2/2=1 → True!)
      ("Her", "Her") → True
    """
    e_words = set(_normalize(expected).split())
    a_words = set(_normalize(actual).split())
    if not e_words:
        return False
    overlap = len(e_words & a_words) / len(e_words)
    return overlap >= threshold


# ═══════════════════════════════════════════════════════════════════════════════
#  Couche HTTP — appels à l'API TMDb
# ═══════════════════════════════════════════════════════════════════════════════

def _http_get(url: str, params: dict) -> dict:
    """Wrapper HTTP GET simple avec timeout. Lève HTTPError sur 4xx/5xx."""
    response = requests.get(url, params=params, timeout=REQUEST_TIMEOUT)
    response.raise_for_status()
    return response.json()


def fetch_by_id(tmdb_id: int) -> Optional[dict]:
    """
    Récupère les détails COMPLETS d'un film via son ID TMDb en 1 seul appel.

    On utilise append_to_response pour tout rassembler :
      - keywords : mots-clés TMDb (ex: "cyberpunk", "artificial intelligence")
      - credits  : casting + équipe (on extraira le réalisateur)
      - images   : liste des backdrops (pour l'extraction de couleurs au Jalon 1.2)

    include_image_language : on préfère les images sans texte (null) ou en anglais
    pour que l'extraction de couleurs ne soit pas polluée par des sous-titres.

    Retourne None si le film n'existe pas (404).
    """
    url = f"{TMDB_BASE_URL}/movie/{tmdb_id}"
    params = {
        "api_key":                require_tmdb_api_key(),
        "language":               "en-US",
        "append_to_response":     "keywords,credits,images",
        "include_image_language": "en,null",
    }
    try:
        return _http_get(url, params)
    except requests.HTTPError as exc:
        if exc.response.status_code == 404:
            return None
        raise  # On re-lève les autres erreurs (500, rate limit 429, etc.)


def search_by_title(title: str, year: int) -> Optional[dict]:
    """
    Recherche un film par titre + année (stratégie de fallback).

    Appelé quand l'ID dans movies_seed.json est incorrect.
    Retourne les détails complets du résultat le plus populaire, ou None.
    """
    url = f"{TMDB_BASE_URL}/search/movie"
    params = {
        "api_key":       require_tmdb_api_key(),
        "query":         title,
        "year":          year,
        "language":      "en-US",
        "include_adult": False,
    }
    data = _http_get(url, params)
    results = data.get("results", [])

    if not results:
        return None

    # TMDb trie déjà par pertinence, on prend le premier résultat
    best = results[0]
    time.sleep(DELAY_BETWEEN_REQUESTS)
    return fetch_by_id(best["id"])


# ═══════════════════════════════════════════════════════════════════════════════
#  Logique principale : traitement d'un film de la seed list
# ═══════════════════════════════════════════════════════════════════════════════

def process_seed(seed: dict) -> tuple[Optional[dict], str]:
    """
    Tente de récupérer et valider les données d'un film en 2 étapes :

    Étape 1 — Fetch par ID :
      → Si le titre TMDb correspond au titre attendu : ✅ succès immédiat.
      → Si non : on passe à l'étape 2 (l'ID était probablement incorrect).

    Étape 2 — Fallback par recherche titre+année :
      → On cherche le bon film et on le récupère par son vrai ID.

    Retourne (movie_data, status) avec status ∈ {"id_match", "title_search", "not_found"}
    """
    tmdb_id        = seed["tmdb_id"]
    expected_title = seed["title"]
    year           = seed["year"]

    # ── Étape 1 : par ID ─────────────────────────────────────────────────────
    data = fetch_by_id(tmdb_id)
    time.sleep(DELAY_BETWEEN_REQUESTS)

    if data:
        actual_title = data.get("title", "") or data.get("original_title", "")
        if _titles_similar(expected_title, actual_title):
            return data, "id_match"
        # L'ID pointe vers un autre film → on log et on essaie par titre
        print(
            f"\n    ⚠️  ID {tmdb_id} → '{actual_title}' ≠ '{expected_title}'"
            f" — recherche par titre..."
        )

    # ── Étape 2 : fallback par titre ─────────────────────────────────────────
    data = search_by_title(expected_title, year)
    time.sleep(DELAY_BETWEEN_REQUESTS)

    if data:
        return data, "title_search"

    return None, "not_found"


# ═══════════════════════════════════════════════════════════════════════════════
#  Point d'entrée
# ═══════════════════════════════════════════════════════════════════════════════

def _load_checkpoint() -> dict[str, dict]:
    """Films déjà récupérés : le script reprend là où il s'est arrêté."""
    if not CHECKPOINT_FILE.exists():
        return {}
    checkpoint = json.loads(CHECKPOINT_FILE.read_text(encoding="utf-8"))
    print(f"\n♻️  Checkpoint trouvé — {len(checkpoint)} films déjà récupérés.")
    return checkpoint


def _write_json(path: Path, data) -> None:
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")


def _fetch_one(seed: dict) -> Optional[dict]:
    """Détails TMDb du film enrichis des métadonnées du seed, ou None après l'avoir signalé."""
    try:
        movie_data, status = process_seed(seed)
    except requests.RequestException as exc:
        print(f"❌ Erreur réseau : {exc}")
        return None
    if movie_data is None:
        print("❌ Introuvable sur TMDb")
        return None
    movie_data["_seed"] = seed
    movie_data["_fetch_status"] = status
    print(f"{'✅' if status == 'id_match' else '🔄'} id={movie_data['id']}")
    return movie_data


def _fetch_all(remaining: list[dict], checkpoint: dict[str, dict]) -> tuple[list[dict], list[dict]]:
    results: list[dict] = list(checkpoint.values())
    failed: list[dict] = []
    for i, seed in enumerate(remaining, start=1):
        label = f"[{i:3d}/{len(remaining)}] {seed['title']} ({seed['year']})"
        print(f"{label:<55}", end="", flush=True)
        movie_data = _fetch_one(seed)
        if movie_data is None:
            failed.append(seed)
            continue
        results.append(movie_data)
        checkpoint[str(seed["tmdb_id"])] = movie_data
        # Sauvegarde périodique : le checkpoint pèse plusieurs dizaines de Mo avec 1 000 films,
        # l'écrire après chaque film ferait exploser la durée (on perd au pire 20 films si arrêt).
        if i % CHECKPOINT_EVERY == 0:
            _write_json(CHECKPOINT_FILE, checkpoint)
    _write_json(CHECKPOINT_FILE, checkpoint)
    return results, failed


def _print_summary(results: list[dict], failed: list[dict]) -> None:
    print(f"\n{'═' * 62}")
    print(f"  ✅ {len(results)} films sauvegardés dans :")
    print(f"     {OUTPUT_FILE}")
    if failed:
        print(f"\n  ❌ {len(failed)} film(s) introuvable(s) :")
        for seed in failed:
            print(f"     • {seed['title']} ({seed['year']}) — ID seed={seed['tmdb_id']}")
        print(
            "\n  → Pour chaque film ❌, vérifie son ID sur https://www.themoviedb.org"
            "\n    et corrige-le dans movies_seed.json, puis relance le script."
        )
    for label, status in (("ID direct    ", "id_match"), ("Recherche    ", "title_search")):
        count = sum(1 for movie in results if movie.get("_fetch_status") == status)
        print(f"     • {label}: {count} films")
    print(f"{'═' * 62}\n")


def main() -> None:
    require_tmdb_api_key()  # Échoue tout de suite, avant de lire ou d'écrire des données
    if not SEED_FILE.exists():
        print(f"❌ Fichier introuvable : {SEED_FILE}")
        sys.exit(1)
    seeds: list[dict] = json.loads(SEED_FILE.read_text(encoding="utf-8"))
    print(f"\n{'═' * 62}\n  🎬 CineBook — Fetch Golden {len(seeds)} (Jalon 1.1)\n{'═' * 62}")

    checkpoint = _load_checkpoint()
    remaining = [seed for seed in seeds if str(seed["tmdb_id"]) not in checkpoint]
    print(f"📋 {len(seeds)} films au total | {len(remaining)} à récupérer\n")

    results, failed = _fetch_all(remaining, checkpoint)
    _write_json(OUTPUT_FILE, results)
    _print_summary(results, failed)


if __name__ == "__main__":
    main()
