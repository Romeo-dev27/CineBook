"""
candidate_index.py — Vecteurs du catalogue gardés en mémoire pour le moteur de recommandation.

Problème : chaque recommandation relisait et décodait les vecteurs JSON de TOUT le catalogue (plus de
1 Mo pour 2 000 titres), alors que le catalogue ne change que lorsqu'un administrateur le modifie.

Solution : un « index » en mémoire (cache), lu une fois puis réutilisé. Il est relu :
  - dès qu'un titre est ajouté, modifié ou supprimé par CE processus (écoute des commits SQLAlchemy) ;
  - au plus tard après MAX_AGE_SECONDS, pour voir les modifications faites par un AUTRE processus
    (uvicorn lance 2 workers, qui n'ont pas de mémoire commune).

Le cache ne contient que des données publiques du catalogue : aucune donnée d'utilisateur. Titres,
affiches et plateformes ne sont pas ici : ils sont toujours lus au moment de la réponse.
"""

import time
from dataclasses import dataclass
from typing import Any, Dict, List, Optional

import numpy as np
from sqlalchemy import event, select
from sqlalchemy.orm import Session

import anime_affinity
from models import Genre, Movie, MovieVector, movie_genres

MAX_AGE_SECONDS = 300.0

_VECTOR_PARTS = ("genre", "atmosphere", "visual")
_ALL_PARTS = _VECTOR_PARTS + ("era", "pacing")


@dataclass(frozen=True)
class CandidateIndex:
    """Photo du catalogue, triée par identifiant : la position i désigne le même titre dans chaque liste."""

    ids: List[int]
    media_types: List[Optional[str]]
    vote_counts: List[int]
    kinds: List[str]  # anime, autre, incertain (anime_affinity.classify)
    vectors: Dict[str, np.ndarray]  # partie du profil → une ligne (ou une valeur) par titre

    def profile(self, position: int) -> Dict[str, Any]:
        """Profil d'un titre, au format attendu par scoring.similarities (mêmes nombres qu'en base)."""
        return {part: self.vectors[part][position].tolist() for part in _ALL_PARTS}


def load_candidate_index(db: Session) -> CandidateIndex:
    """Lit les vecteurs de tout le catalogue en deux requêtes légères (aucun objet Movie complet)."""
    rows = db.execute(
        select(
            MovieVector.movie_id,
            MovieVector.genre_vec,
            MovieVector.atmosphere_vec,
            MovieVector.visual_vec,
            MovieVector.era_scalar,
            MovieVector.pacing_scalar,
            Movie.vote_count,
            Movie.media_type,
            Movie.tmdb_id,
            Movie.original_language,
            Movie.original_title,
        )
        .join(Movie, Movie.id == MovieVector.movie_id)
        .order_by(MovieVector.movie_id)  # ordre stable : départage les égalités de score
    ).all()
    animation_ids = set(
        db.execute(
            select(movie_genres.c.movie_id)
            .join(Genre, Genre.id == movie_genres.c.genre_id)
            .where(Genre.name == anime_affinity.ANIMATION_GENRE)
        ).scalars()
    )
    return CandidateIndex(
        ids=[row.movie_id for row in rows],
        media_types=[row.media_type for row in rows],
        vote_counts=[row.vote_count for row in rows],
        kinds=[
            anime_affinity.classify(
                row.movie_id in animation_ids,
                row.media_type,
                row.tmdb_id or row.movie_id,
                row.original_language,
                row.original_title,
            )
            for row in rows
        ],
        vectors={
            "genre": np.array([row.genre_vec for row in rows], dtype=float),
            "atmosphere": np.array([row.atmosphere_vec for row in rows], dtype=float),
            "visual": np.array([row.visual_vec for row in rows], dtype=float),
            "era": np.array([row.era_scalar for row in rows], dtype=float),
            "pacing": np.array([row.pacing_scalar for row in rows], dtype=float),
        },
    )


class CandidateCache:
    """Garde le dernier index lu. Pas de verrou : au pire, deux requêtes simultanées lisent la même chose."""

    def __init__(self, max_age: float = MAX_AGE_SECONDS, clock=time.monotonic):
        self._max_age = max_age
        self._clock = clock
        self._version = 0  # augmente à chaque modification du catalogue
        self._entry: Optional[tuple] = None  # (base, version, date de lecture, index)

    def get(self, db: Session) -> CandidateIndex:
        # Session qui a des changements du catalogue non validés : elle voit ses propres données.
        if db.info.get(_CATALOGUE_CHANGED):
            return load_candidate_index(db)
        bind, version, now = db.get_bind(), self._version, self._clock()
        entry = self._entry
        if entry and entry[0] is bind and entry[1] == version and now - entry[2] < self._max_age:
            return entry[3]
        index = load_candidate_index(db)
        # `version` a été lue AVANT la base : si le catalogue change entre-temps, l'entrée est déjà périmée.
        self._entry = (bind, version, now, index)
        return index

    def invalidate(self) -> None:
        self._version += 1


candidate_cache = CandidateCache()


# ── Détection automatique des modifications du catalogue ──────────────────────
# Écouter les sessions évite d'avoir à penser à vider le cache dans chaque route
# (import TMDb, import de séries, modification, suppression...).

_CATALOGUE_CHANGED = "catalogue_changed"


@event.listens_for(Session, "after_flush")
def _note_catalogue_change(session, flush_context):
    if any(isinstance(obj, (Movie, MovieVector, Genre)) for group in (session.new, session.dirty, session.deleted) for obj in group):
        session.info[_CATALOGUE_CHANGED] = True


@event.listens_for(Session, "after_commit")
def _invalidate_after_commit(session):
    if session.info.pop(_CATALOGUE_CHANGED, False):
        candidate_cache.invalidate()


@event.listens_for(Session, "after_rollback")
def _forget_after_rollback(session):
    session.info.pop(_CATALOGUE_CHANGED, None)
