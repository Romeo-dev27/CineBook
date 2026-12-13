"""
movie_utils.py — Utilitaires partagés pour la sérialisation et la vectorisation des films
"""

from typing import Dict, List, Optional
import numpy as np

from models import Movie
from schemas import MovieBriefOut, WatchProviderOut
from watch_providers_service import watch_providers_service

# Taxonomies alignées avec data_pipeline/build_vectors.py et enrich_tags.py
TMDB_GENRES: List[str] = [
    "Action", "Adventure", "Animation", "Comedy", "Crime",
    "Documentary", "Drama", "Family", "Fantasy", "History",
    "Horror", "Music", "Mystery", "Romance", "Science Fiction",
    "TV Movie", "Thriller", "War", "Western",
]

ATMOSPHERE_TAGS: List[str] = [
    "melancholic", "joyful", "tense", "dreamlike", "raw",
    "tender", "nostalgic", "dark", "epic", "intimate",
    "poetic", "surreal", "chaotic", "meditative", "elegant",
    "bleak", "warm", "cold", "kinetic", "disturbing",
]

COLOR_KEYS: List[str] = [
    "warmth", "coolness", "avg_brightness", "avg_saturation",
    "contrast", "colorfulness", "darkness_ratio", "vividness_ratio",
    "teal_ratio", "orange_ratio",
]

MOOD_TO_ATMOSPHERES: Dict[str, List[str]] = {
    "contemplatif": ["meditative", "poetic", "dreamlike"],
    "adrenaline": ["kinetic", "tense", "chaotic"],
    "nostalgique": ["nostalgic", "warm", "melancholic"],
    "sombre": ["dark", "bleak", "disturbing"],
    "lumineux": ["joyful", "warm", "tender"],
    "epique": ["epic", "kinetic", "elegant"],
    "onirique": ["dreamlike", "surreal", "poetic"],
    "intime": ["intimate", "tender", "raw"],
}


def l2_normalize(vec: np.ndarray) -> List[float]:
    norm = float(np.linalg.norm(vec))
    if norm == 0.0:
        return vec.tolist()
    return (vec / norm).tolist()


def compute_movie_vectors(
    genres: List[str],
    atmosphere_tags: List[str],
    year: int,
    pacing: float,
    palette: Optional[Dict[str, float]],
) -> Dict[str, object]:
    """
    Calcule les 5 sous-vecteurs alignés avec data_pipeline/build_vectors.py.

    Sans palette, le vecteur visuel est nul : sa similarité cosinus vaut 0, donc le
    film n'est jamais présenté comme visuellement proche d'un autre.
    """
    genre_set = {g.strip().lower() for g in genres}
    genre_vec = np.array([1.0 if g.lower() in genre_set else 0.0 for g in TMDB_GENRES], dtype=float)

    atmo_set = {t.strip().lower() for t in atmosphere_tags}
    atmo_vec = np.array([1.0 if t.lower() in atmo_set else 0.0 for t in ATMOSPHERE_TAGS], dtype=float)

    if palette:
        vis_vec = np.array([float(palette.get(k, 0.5)) for k in COLOR_KEYS], dtype=float)
    else:
        vis_vec = np.zeros(len(COLOR_KEYS), dtype=float)

    era_scalar = max(0.0, min(1.0, (int(year) - 1920) / (2026 - 1920)))
    pacing_scalar = max(0.0, min(1.0, float(pacing)))

    return {
        "genre_vec": l2_normalize(genre_vec),
        "atmosphere_vec": l2_normalize(atmo_vec),
        "visual_vec": l2_normalize(vis_vec),
        "era_scalar": round(era_scalar, 4),
        "pacing_scalar": round(pacing_scalar, 4),
    }


def to_movie_brief_out(movie: Movie) -> MovieBriefOut:
    return MovieBriefOut(
        id=movie.id,
        title=movie.title,
        year=movie.year,
        poster_path=movie.poster_path,
        backdrop_path=movie.backdrop_path,
        vote_average=movie.vote_average,
        vote_count=movie.vote_count,
        pacing=movie.pacing,
        genres=[g.name for g in movie.genres],
        atmosphere_tags=[t.name for t in movie.atmosphere_tags],
        streaming_providers=[
            WatchProviderOut(**p)
            for p in watch_providers_service.get_providers_for_movie(movie.id)
        ],
    )
