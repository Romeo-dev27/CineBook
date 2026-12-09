"""
_serializers.py — Helpers de sérialisation partagés entre les routeurs.

Centralise la conversion Movie -> MovieBriefOut avec enrichissement
des plateformes de streaming (évite la duplication du même bloc dans
movies.py, recommend.py et watchlist.py).
"""

from models import Movie as MovieModel
from schemas import MovieBriefOut, WatchProviderOut
from watch_providers_service import watch_providers_service


def movie_to_brief(movie: MovieModel) -> MovieBriefOut:
    """Convertit un modèle Movie SQLAlchemy en MovieBriefOut avec les plateformes.

    Le service `watch_providers_service` est consulté pour chaque film ;
    le résultat est mis en cache côté service pour éviter les appels répétés.
    """
    providers = watch_providers_service.get_providers_for_movie(movie.id)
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
        streaming_providers=[WatchProviderOut(**p) for p in providers],
    )
