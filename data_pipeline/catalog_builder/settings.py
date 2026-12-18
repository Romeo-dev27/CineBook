"""
settings.py — Tous les réglages de la sélection au même endroit.

Modifier un quota ou un critère de qualité se fait ICI, nulle part ailleurs.
Les parts (« share ») sont des fractions du catalogue final (TARGET_SIZE films).
"""

from pathlib import Path
from typing import Dict, Tuple

ROOT_DIR = Path(__file__).resolve().parents[2]
PHASE_DIR = ROOT_DIR / "data_pipeline" / "data" / "catalog_phase2"
CACHE_DIR = PHASE_DIR / "cache"            # réponses TMDb brutes (non versionné)
SNAPSHOT_FILE = PHASE_DIR / "current_catalog_snapshot.json"   # les 142 films actuels
SEED_FILE = ROOT_DIR / "data_pipeline" / "movies_seed.json"

TARGET_SIZE = 1000
PROVIDERS_REGION = "FR"      # même région que backend/data/watch_providers.json

# ── Genres TMDb (id → nom, mêmes noms que la base CineBook) ─────────────────────
GENRE_NAMES: Dict[int, str] = {
    28: "Action", 12: "Adventure", 16: "Animation", 35: "Comedy", 80: "Crime",
    99: "Documentary", 18: "Drama", 10751: "Family", 14: "Fantasy", 36: "History",
    27: "Horror", 10402: "Music", 9648: "Mystery", 10749: "Romance",
    878: "Science Fiction", 10770: "TV Movie", 53: "Thriller", 10752: "War",
    37: "Western",
}

# Le « genre principal » d'un film sert à compter les quotas. On prend le genre
# le plus RARE dans le catalogue parmi ceux du film (sinon tout serait « Drama »).
GENRE_RARITY_ORDER = [
    "Western", "Music", "War", "History", "Documentary", "Family", "Fantasy",
    "Animation", "Horror", "Science Fiction", "Mystery", "Romance", "Adventure",
    "Crime", "Thriller", "Action", "Comedy", "Drama",
]
EXCLUDED_GENRES = {"TV Movie"}   # téléfilms : hors identité cinéma de CineBook
# Émissions spéciales TV que TMDb classe en « Documentary » sans le genre « TV Movie »
# (repérées à la relecture du 18/12/2026). id TMDb → motif affiché dans exclusions.json.
EXCLUDED_IDS: Dict[int, str] = {
    691179: "émission spéciale TV (Friends: The Reunion), pas un film de cinéma",
    899082: "émission spéciale TV (Harry Potter 20th Anniversary), pas un film de cinéma",
}

# ── Quotas : (part minimale, part maximale) du catalogue final ──────────────────
GENRE_QUOTAS: Dict[str, Tuple[float, float]] = {
    "Drama": (0.14, 0.20), "Comedy": (0.08, 0.13), "Thriller": (0.07, 0.11),
    "Action": (0.03, 0.10), "Crime": (0.04, 0.07), "Science Fiction": (0.06, 0.09),
    "Horror": (0.05, 0.08), "Animation": (0.06, 0.09), "Romance": (0.04, 0.07),
    "Adventure": (0.03, 0.06), "Fantasy": (0.03, 0.05), "Mystery": (0.02, 0.04),
    "War": (0.02, 0.04), "History": (0.015, 0.03), "Western": (0.015, 0.03),
    "Music": (0.015, 0.03), "Family": (0.01, 0.03), "Documentary": (0.01, 0.025),
}

# Note Action (voir GENRE_QUOTAS, 18/12/2026, après la collecte réelle) : avec la règle du « genre le plus
# rare », un film n'est compté « Action » que si ses autres genres sont Comédie et/ou Drame
# (un film Action + SF compte en SF). Toute la collecte n'a fourni que 38 films de ce type
# pour un minimum initial de 60 (6 %), alors que 239 films du catalogue ont le genre Action.
# Le minimum est donc ramené à 3 % : c'est le quota qui était mal calibré, pas le catalogue.

DECADE_QUOTAS: Dict[str, Tuple[float, float]] = {
    "<1950": (0.02, 0.05), "1950": (0.04, 0.07), "1960": (0.05, 0.08),
    "1970": (0.07, 0.10), "1980": (0.08, 0.11), "1990": (0.11, 0.14),
    "2000": (0.14, 0.18), "2010": (0.20, 0.26), "2020": (0.08, 0.13),
}

# Langue d'origine (code ISO 639-1). « other » regroupe toutes les langues non listées.
LANGUAGE_QUOTAS: Dict[str, Tuple[float, float]] = {
    "en": (0.38, 0.55), "fr": (0.08, 0.14), "ja": (0.05, 0.09), "ko": (0.03, 0.06),
    "es": (0.04, 0.07), "it": (0.03, 0.06), "de": (0.02, 0.05), "hi": (0.02, 0.04),
    "zh": (0.02, 0.05), "other": (0.06, 0.14),
}

# Pays principal de production (code ISO 3166-1). « other » = tous les autres.
COUNTRY_QUOTAS: Dict[str, Tuple[float, float]] = {
    "US": (0.30, 0.42), "GB": (0.06, 0.10), "FR": (0.08, 0.14), "JP": (0.05, 0.09),
    "KR": (0.03, 0.06), "IT": (0.03, 0.06), "DE": (0.02, 0.05), "ES": (0.02, 0.05),
    "IN": (0.02, 0.04), "CA": (0.01, 0.03), "other": (0.08, 0.18),
}

# ── Critères de qualité (filtres éliminatoires) ─────────────────────────────────
MIN_VOTE_AVERAGE = 6.3
MIN_VOTE_COUNT_DEFAULT = 1000
MIN_VOTE_COUNT_RELAXED = 300     # films non anglophones OU d'avant 1980 : moins de votants
RELAXED_BEFORE_YEAR = 1980
MIN_YEAR = 1920
MIN_RUNTIME = 60                 # minutes : écarte courts métrages et formats atypiques
MIN_OVERVIEW_CHARS = 40
MAX_PER_COLLECTION = 3           # ex. au plus 3 films d'une même saga

# Score de qualité = note bayésienne (formule type IMDb) : une note de 8.5 sur
# 20 votes pèse moins qu'une note de 8.0 sur 20 000 votes.
BAYES_PRIOR_VOTES = 1000
BAYES_PRIOR_MEAN = 6.5

# ── Collecte (limites de requêtes) ──────────────────────────────────────────────
DISCOVER_PAGES_PER_QUERY = 2          # 2 × 20 films par requête discover
SHORTLIST_SIZE = 1800                 # nombre max de candidats enrichis (≈ 2,1 × les ~858 films à ajouter)
REQUEST_DELAY_SECONDS = 0.28          # ≈ 35 requêtes / 10 s (limite TMDb ≈ 40)
REQUEST_TIMEOUT_SECONDS = 15
MAX_RETRIES = 4
