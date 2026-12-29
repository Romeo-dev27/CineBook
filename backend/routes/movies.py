"""
movies.py — Routes de consultation des films, des genres et des tags
"""

from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import func
from sqlalchemy.orm import Session

from database import get_db
from models import MEDIA_MOVIE, MEDIA_TV, Movie, Genre, AtmosphereTag
from schemas import (
    MovieBriefOut,
    MovieDetailOut,
    MovieCountOut,
    GenreOut,
    AtmosphereTagOut,
    WatchProviderOut,
    ExternalLinksOut,
)
import external_links_service
from movie_utils import BRIEF_LOAD, series_detail_fields
from search_utils import normalize_text
from watch_providers_service import DEFAULT_COUNTRY, watch_providers_service
from .serializers import movie_to_brief, watch_country

router = APIRouter(prefix="/api", tags=["Films & Filtres"])


@router.get("/genres", response_model=List[GenreOut], summary="Liste de tous les genres")
def get_genres(db: Session = Depends(get_db)):
    """Retourne la liste des genres disponibles pour alimenter les listes déroulantes de Flutter."""
    return db.query(Genre).order_by(Genre.name).all()


@router.get("/tags", response_model=List[AtmosphereTagOut], summary="Liste des 20 tags d'atmosphère")
def get_atmosphere_tags(db: Session = Depends(get_db)):
    """Retourne les 20 dimensions d'atmosphère de CineBook."""
    return db.query(AtmosphereTag).order_by(AtmosphereTag.name).all()


# « Départage » final par id : deux films à égalité gardent toujours le même ordre,
# donc une page de résultats ne chevauche jamais la suivante.
_SORT_COLUMNS = {
    "title": (Movie.title.asc(), Movie.id.asc()),
    "year": (Movie.year.desc(), Movie.title.asc(), Movie.id.asc()),
    "rating": (Movie.vote_average.desc(), Movie.vote_count.desc(), Movie.id.asc()),
    "popularity": (Movie.popularity.desc(), Movie.id.asc()),
    "discovery": (Movie.vote_count.asc(), Movie.vote_average.desc(), Movie.id.asc()),
}


def _check_media_type(media_type: Optional[str]) -> Optional[str]:
    """« movie », « tv » ou « all » (absent = tout) ; toute autre valeur est refusée."""
    if media_type in (None, "", "all"):
        return None
    if media_type not in (MEDIA_MOVIE, MEDIA_TV):
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Type invalide : {media_type}. Options : movie, tv, all.",
        )
    return media_type


def _escape_like(text: str) -> str:
    """Neutralise % et _ pour que la recherche de titre traite la saisie comme du texte."""
    return text.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")


def _filter_conditions(
    query: Optional[str],
    genre: Optional[str],
    tag: Optional[str],
    provider: Optional[str],
    media_type: Optional[str] = None,
    country: str = DEFAULT_COUNTRY,
) -> list:
    """Conditions SQL (WHERE) communes à la liste et au compteur : les deux restent cohérents."""
    conditions = []

    if media_type in (MEDIA_MOVIE, MEDIA_TV):
        conditions.append(Movie.media_type == media_type)

    if genre:
        conditions.append(Movie.genres.any(Genre.name.ilike(f"%{genre}%")))

    if tag:
        conditions.append(Movie.atmosphere_tags.any(AtmosphereTag.name.ilike(f"%{tag}%")))

    if query:
        normalized = normalize_text(query)
        if normalized:
            conditions.append(Movie.title_search.like(f"%{_escape_like(normalized)}%", escape="\\"))

    # Plateformes : lues dans les données locales, puis filtrées par SQL (id IN (...)).
    provider_ids = watch_providers_service.movie_ids_for_provider(provider, country)
    if provider_ids is not None:
        conditions.append(Movie.id.in_(provider_ids))

    return conditions


@router.get("/movies", response_model=List[MovieBriefOut], summary="Recherche et liste des films")
def get_movies(
    query: Optional[str] = Query(None, description="Recherche par titre (insensible aux accents et à la casse)"),
    genre: Optional[str] = Query(None, description="Filtre par nom de genre exact (ex: Drama, Sci-Fi)"),
    tag: Optional[str] = Query(None, description="Filtre par tag d'atmosphère (ex: melancholic, tense)"),
    provider: Optional[str] = Query(None, description="Filtre par plateforme de streaming (ex: Netflix, Amazon Prime Video, Apple TV)"),
    media_type: Optional[str] = Query(None, description="Type de contenu : movie (films), tv (séries) ou all (défaut : tout)"),
    sort: Optional[str] = Query(None, description="Tri optionnel : title, year, rating, popularity, discovery"),
    skip: int = Query(0, ge=0, description="Décalage pour pagination"),
    limit: int = Query(50, ge=1, le=150, description="Nombre max de résultats"),
    country: str = Depends(watch_country),
    db: Session = Depends(get_db),
):
    """
    Recherche dynamique de films avec filtres combinables :
    - Titre partiel
    - Genre spécifique
    - Tag d'atmosphère
    - Plateforme de streaming
    - Tri optionnel pour la bibliothèque

    La pagination est faite par la base (LIMIT / OFFSET) : seuls les films de la page
    demandée sont lus et envoyés, quelle que soit la taille du catalogue.
    """
    if sort is not None and sort != "" and sort not in _SORT_COLUMNS:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Tri invalide : {sort}. Options : {', '.join(_SORT_COLUMNS)}.",
        )

    media_type = _check_media_type(media_type)
    order = _SORT_COLUMNS[sort] if sort else (Movie.id,)
    movies = (
        db.query(Movie)
        .options(*BRIEF_LOAD)
        .filter(*_filter_conditions(query, genre, tag, provider, media_type, country))
        .order_by(*order)
        .offset(skip)
        .limit(limit)
        .all()
    )
    return [movie_to_brief(movie, country) for movie in movies]


@router.get("/movies/count", response_model=MovieCountOut, summary="Nombre de films du catalogue")
def get_movie_count(
    query: Optional[str] = Query(None, description="Recherche par titre"),
    genre: Optional[str] = Query(None, description="Filtre par genre"),
    tag: Optional[str] = Query(None, description="Filtre par tag d'atmosphère"),
    provider: Optional[str] = Query(None, description="Filtre par plateforme de streaming"),
    media_type: Optional[str] = Query(None, description="Type de contenu : movie, tv ou all (défaut : tout)"),
    country: str = Depends(watch_country),
    db: Session = Depends(get_db),
):
    """Compte par SQL (COUNT(*)) : aucun film n'est chargé en mémoire.

    « total » : titres du type demandé, sans les autres filtres ; « filtered » : avec tous les filtres.
    """
    media_type = _check_media_type(media_type)
    total = db.query(func.count(Movie.id)).filter(*_filter_conditions(None, None, None, None, media_type)).scalar()
    filtered = (
        db.query(func.count(Movie.id))
        .filter(*_filter_conditions(query, genre, tag, provider, media_type, country))
        .scalar()
    )
    return MovieCountOut(total=total, filtered=filtered)


@router.get("/movies/{movie_id}", response_model=MovieDetailOut, summary="Détails complets d'un film")
def get_movie_detail(movie_id: int, country: str = Depends(watch_country), db: Session = Depends(get_db)):
    """Retourne toutes les métadonnées d'un film, y compris sa palette de couleurs (Vector 3)."""
    movie = db.query(Movie).filter(Movie.id == movie_id).first()
    if not movie:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Film avec l'ID {movie_id} introuvable."
        )

    palette_out = None
    if movie.color_palette:
        p = movie.color_palette
        palette_out = {
            "warmth": p.warmth,
            "coolness": p.coolness,
            "avg_brightness": p.avg_brightness,
            "avg_saturation": p.avg_saturation,
            "contrast": p.contrast,
            "colorfulness": p.colorfulness,
            "darkness_ratio": p.darkness_ratio,
            "vividness_ratio": p.vividness_ratio,
            "teal_ratio": p.teal_ratio,
            "orange_ratio": p.orange_ratio,
        }

    # Fiche détaillée : abonnement et gratuit, plus location et achat (séparés par le champ « access »).
    detail_providers = [
        WatchProviderOut(**p)
        for p in watch_providers_service.get_providers_for_title(
            movie.media_type or MEDIA_MOVIE, movie.tmdb_id or movie.id, country, include_stores=True
        )
    ]

    return MovieDetailOut(
        id=movie.id,
        media_type=movie.media_type or MEDIA_MOVIE,
        tmdb_id=movie.tmdb_id,
        title=movie.title,
        original_title=movie.original_title,
        year=movie.year,
        overview=movie.overview,
        poster_path=movie.poster_path,
        backdrop_path=movie.backdrop_path,
        vote_average=movie.vote_average,
        vote_count=movie.vote_count,
        popularity=movie.popularity,
        pacing=movie.pacing,
        genres=[g.name for g in movie.genres],
        atmosphere_tags=[t.name for t in movie.atmosphere_tags],
        color_palette=palette_out,
        streaming_providers=detail_providers,
        streaming_by_country={
            code: [WatchProviderOut(**p) for p in providers]
            for code, providers in watch_providers_service.get_providers_by_country(
                movie.media_type or MEDIA_MOVIE, movie.tmdb_id or movie.id, include_stores=True
            ).items()
        },
        **series_detail_fields(movie),
    )


@router.get("/movies/{movie_id}/providers", response_model=List[WatchProviderOut], summary="Plateformes de streaming d'un film")
def get_movie_streaming_providers(
    movie_id: int,
    country: str = Depends(watch_country),
    db: Session = Depends(get_db)
):
    """Retourne la liste des plateformes de streaming (SVOD) où le film est disponible."""
    movie = db.query(Movie).filter(Movie.id == movie_id).first()
    if not movie:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Film avec l'ID {movie_id} introuvable."
        )

    providers = watch_providers_service.get_providers_for_title(
        movie.media_type or MEDIA_MOVIE, movie.tmdb_id or movie.id, country, include_stores=True
    )
    return [WatchProviderOut(**p) for p in providers]


@router.get(
    "/movies/{movie_id}/external-links",
    response_model=ExternalLinksOut,
    summary="Lien IMDb exact d'un film ou d'une série",
)
def get_movie_external_links(movie_id: int, db: Session = Depends(get_db)):
    """
    Identifiant et lien IMDb du titre, obtenus auprès de TMDb puis gardés en mémoire.
    Sans identifiant fiable (TMDb injoignable, titre sans fiche IMDb), la réponse est « aucun lien » :
    jamais une erreur, jamais un lien approximatif.
    """
    movie = db.query(Movie).filter(Movie.id == movie_id).first()
    if not movie:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=f"Film avec l'ID {movie_id} introuvable.")
    imdb_id = external_links_service.get_imdb_id(movie.media_type or MEDIA_MOVIE, movie.tmdb_id or movie.id)
    return ExternalLinksOut(imdb_id=imdb_id, imdb_url=external_links_service.imdb_url(imdb_id))
