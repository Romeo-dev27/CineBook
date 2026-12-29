"""
cinema_profile_service.py — Calcul du « profil cinématographique » d'un utilisateur.

Séparé de routes/profile.py : la route ne fait que lire la requête et appeler
`build_cinema_profile`, la logique de statistiques vit ici (et se teste seule).
Toutes les données sont limitées à l'utilisateur donné ; le nombre de requêtes
ne dépend pas du nombre de titres (agrégations SQL + jointures).
"""

from typing import Dict, List, Tuple

from sqlalchemy import func
from sqlalchemy.orm import Session, joinedload

from models import MEDIA_TV, Movie, ViewingHistoryItem, WatchlistItem
from movie_utils import BRIEF_LOAD, to_movie_brief_out
from schemas import (
    CinemaProfileOut,
    MediaBreakdownOut,
    ProfileGenreOut,
    ViewingHistoryItemOut,
)

CINEMA_PROFILE_RECENT = 6
CINEMA_PROFILE_TOP_GENRES = 8
CINEMA_PROFILE_PREVIEW = 8


def _add_count(breakdown: MediaBreakdownOut, media_type: str, count: int) -> None:
    """Ajoute `count` au compteur « séries » ou « films » selon le type de contenu."""
    field = "series" if media_type == MEDIA_TV else "movies"
    setattr(breakdown, field, getattr(breakdown, field) + count)


def _watchlist_breakdowns(db: Session, user_id: int) -> Tuple[Dict[str, MediaBreakdownOut], MediaBreakdownOut]:
    """Watchlist : un seul GROUP BY (statut, type de contenu). Retourne (par statut, total)."""
    rows = (
        db.query(WatchlistItem.status, Movie.media_type, func.count(WatchlistItem.id))
        .join(Movie, Movie.id == WatchlistItem.movie_id)
        .filter(WatchlistItem.user_id == user_id)
        .group_by(WatchlistItem.status, Movie.media_type)
        .all()
    )
    by_status = {"favorite": MediaBreakdownOut(), "watched": MediaBreakdownOut(), "to_watch": MediaBreakdownOut()}
    library = MediaBreakdownOut()
    for item_status, media_type, count in rows:
        target = by_status.get(item_status)
        if target is not None:
            _add_count(target, media_type, count)
        _add_count(library, media_type, count)
    return by_status, library


def _history_breakdown(db: Session, user_id: int) -> MediaBreakdownOut:
    """Historique : un GROUP BY par type de contenu."""
    history = MediaBreakdownOut()
    rows = (
        db.query(Movie.media_type, func.count(ViewingHistoryItem.id))
        .join(Movie, Movie.id == ViewingHistoryItem.movie_id)
        .filter(ViewingHistoryItem.user_id == user_id)
        .group_by(Movie.media_type)
        .all()
    )
    for media_type, count in rows:
        _add_count(history, media_type, count)
    return history


def _favorite_genres(favorites: List[WatchlistItem]) -> List[ProfileGenreOut]:
    """Genres les plus présents parmi les favoris (nombre de favoris concernés, puis ordre alphabétique)."""
    genre_counts: Dict[str, int] = {}
    for item in favorites:
        if item.movie is None:
            continue
        for genre in {g.name for g in item.movie.genres}:
            genre_counts[genre] = genre_counts.get(genre, 0) + 1
    top = sorted(genre_counts.items(), key=lambda kv: (-kv[1], kv[0]))[:CINEMA_PROFILE_TOP_GENRES]
    total = len(favorites)
    return [ProfileGenreOut(name=name, count=count, percent=round(count * 100 / total, 1)) for name, count in top]


def build_cinema_profile(db: Session, user_id: int, country: str) -> CinemaProfileOut:
    """Statistiques exactes du profil cinéma : bibliothèque, favoris, historique, genres préférés."""
    by_status, library = _watchlist_breakdowns(db, user_id)
    history = _history_breakdown(db, user_id)

    # Favoris : films et genres sont chargés par jointure (pas de requête par titre).
    favorites = (
        db.query(WatchlistItem)
        .options(joinedload(WatchlistItem.movie).options(*BRIEF_LOAD))
        .filter(WatchlistItem.user_id == user_id, WatchlistItem.status == "favorite")
        .order_by(WatchlistItem.created_at.desc(), WatchlistItem.id.desc())
        .all()
    )
    recent = (
        db.query(ViewingHistoryItem)
        .options(joinedload(ViewingHistoryItem.movie).options(*BRIEF_LOAD))
        .filter(ViewingHistoryItem.user_id == user_id)
        .order_by(ViewingHistoryItem.viewed_at.desc())
        .limit(CINEMA_PROFILE_RECENT)
        .all()
    )

    return CinemaProfileOut(
        watchlist_total=library.movies + library.series,
        library=library,
        favorites=by_status["favorite"],
        watched=by_status["watched"],
        to_watch=by_status["to_watch"],
        history=history,
        favorite_genres=_favorite_genres(favorites),
        favorites_preview=[
            to_movie_brief_out(item.movie, country)
            for item in favorites[:CINEMA_PROFILE_PREVIEW]
            if item.movie is not None
        ],
        recent_history=[
            ViewingHistoryItemOut(
                id=h.id,
                movie_id=h.movie_id,
                viewed_at=h.viewed_at,
                movie=to_movie_brief_out(h.movie, country),
            )
            for h in recent
            if h.movie is not None
        ],
    )
