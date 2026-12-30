"""
catalog_service.py — Logique métier du catalogue de films CineBook

Importe un film depuis TMDb, modifie un film existant et garde ses vecteurs de
caractéristiques cohérents avec ses métadonnées. Ce module ne connaît pas HTTP :
il lève des exceptions métier que les routes traduisent en codes de réponse.
"""

from typing import Any, Dict, List, Optional

from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from models import MEDIA_MOVIE, MEDIA_TV, AtmosphereTag, Genre, Movie, MovieColorPalette, MovieVector, internal_id
from movie_utils import COLOR_KEYS, compute_movie_vectors
from schemas import AdminMovieUpdateRequest
from taxonomy import normalize_tv_genres
from tmdb_importer import (
    extract_movie_palette,
    fetch_tmdb_movie_details,
    fetch_tmdb_tv_details,
    infer_atmosphere_and_pacing,
)

DEFAULT_YEAR = 2000


class MovieNotFoundError(Exception):
    """Le film demandé n'existe pas dans le catalogue."""


class MovieAlreadyExistsError(Exception):
    """Le film est déjà présent dans le catalogue."""

    def __init__(self, movie: Movie):
        kind = "La série" if movie.media_type == MEDIA_TV else "Le film"
        super().__init__(f"{kind} '{movie.title}' (ID TMDb {movie.tmdb_id or movie.id}) est déjà dans le catalogue.")


def _parse_release_year(release_date: Optional[str]) -> int:
    """Année d'une date TMDb « AAAA-MM-JJ », ou l'année par défaut si elle est inexploitable."""
    if not release_date or len(release_date) < 4:
        return DEFAULT_YEAR
    try:
        return int(release_date[:4])
    except ValueError:
        return DEFAULT_YEAR


def _resolve_genres(db: Session, names: List[str]) -> List[Genre]:
    """Retourne les genres sans doublon, en créant ceux qui manquent."""
    genres: List[Genre] = []
    for name in names:
        clean_name = name.strip()
        if not clean_name:
            continue
        genre = db.query(Genre).filter(Genre.name == clean_name).first()
        if not genre:
            genre = Genre(name=clean_name)
            db.add(genre)
            db.flush()
        if genre not in genres:
            genres.append(genre)
    return genres


def _resolve_tags(db: Session, names: List[str]) -> List[AtmosphereTag]:
    """Retourne les tags sans doublon ; les tags hors du vocabulaire sont ignorés."""
    tags: List[AtmosphereTag] = []
    for name in names:
        tag = db.query(AtmosphereTag).filter(AtmosphereTag.name == name.strip().lower()).first()
        if tag and tag not in tags:
            tags.append(tag)
    return tags


def _palette_values(palette: Optional[MovieColorPalette]) -> Optional[Dict[str, float]]:
    if palette is None:
        return None
    return {key: getattr(palette, key) for key in COLOR_KEYS}


def _refresh_feature_vector(movie: Movie) -> None:
    """Recalcule les vecteurs du film à partir de ses métadonnées actuelles."""
    vectors = compute_movie_vectors(
        genres=[g.name for g in movie.genres],
        atmosphere_tags=[t.name for t in movie.atmosphere_tags],
        year=movie.year,
        pacing=movie.pacing,
        palette=_palette_values(movie.color_palette),
    )
    if movie.feature_vector:
        for name, value in vectors.items():
            setattr(movie.feature_vector, name, value)
    else:
        movie.feature_vector = MovieVector(**vectors)


def _save_new_title(db: Session, movie: Movie) -> Movie:
    """Enregistre un nouveau titre. Lève MovieAlreadyExistsError si un import concurrent l'a devancé."""
    media_type, tmdb_id = movie.media_type, movie.tmdb_id  # lus avant le rollback, qui détache l'objet
    db.add(movie)
    try:
        db.commit()
    except IntegrityError:
        # La contrainte unique (media_type, tmdb_id) a refusé un doublon.
        db.rollback()
        existing = db.query(Movie).filter(Movie.media_type == media_type, Movie.tmdb_id == tmdb_id).first()
        if existing:
            raise MovieAlreadyExistsError(existing)
        raise
    db.refresh(movie)
    return movie


def import_movie_from_tmdb(
    db: Session,
    tmdb_id: int,
    atmosphere_tags: Optional[List[str]] = None,
    pacing: Optional[float] = None,
    with_palette: bool = True,
) -> Movie:
    """
    Ajoute un film TMDb au catalogue avec sa palette et ses vecteurs.

    Les tags et le rythme fournis par l'admin priment sur ceux déduits de TMDb.
    Si aucune image n'est exploitable, le film est importé sans palette.

    Lève MovieAlreadyExistsError ou TmdbIntegrationError.
    """
    existing = db.query(Movie).filter(Movie.media_type == MEDIA_MOVIE, Movie.tmdb_id == tmdb_id).first()
    if existing:
        raise MovieAlreadyExistsError(existing)

    data: Dict[str, Any] = fetch_tmdb_movie_details(tmdb_id)
    inferred_tags, inferred_pacing = infer_atmosphere_and_pacing(data)
    palette = extract_movie_palette(data) if with_palette else None

    movie = Movie(
        id=int(data["id"]),
        title=data.get("title") or data.get("original_title") or "Sans titre",
        original_title=data.get("original_title"),
        year=_parse_release_year(data.get("release_date")),
        overview=data.get("overview") or "",
        poster_path=data.get("poster_path"),
        backdrop_path=data.get("backdrop_path"),
        vote_average=float(data.get("vote_average") or 0.0),
        vote_count=int(data.get("vote_count") or 0),
        popularity=float(data.get("popularity") or 0.0),
        original_language=data.get("original_language"),  # distingue l'anime du reste de l'animation
        pacing=pacing if pacing is not None else inferred_pacing,
        genres=_resolve_genres(db, [g["name"] for g in data.get("genres", []) if g.get("name")]),
        atmosphere_tags=_resolve_tags(db, atmosphere_tags or inferred_tags),
        color_palette=MovieColorPalette(**palette) if palette else None,
    )
    _refresh_feature_vector(movie)

    return _save_new_title(db, movie)


def find_series(db: Session, tmdb_id: int) -> Optional[Movie]:
    """La série de ce numéro TMDb, si elle est déjà dans le catalogue."""
    return db.query(Movie).filter(Movie.media_type == MEDIA_TV, Movie.tmdb_id == tmdb_id).first()


def _season_summaries(data: Dict[str, Any]) -> List[Dict[str, Any]]:
    """Résumé de chaque saison (numéro, nom, nombre d'épisodes, date), tel que donné par TMDb."""
    return [
        {
            "season_number": int(season.get("season_number") or 0),
            "name": season.get("name") or f"Saison {season.get('season_number')}",
            "episode_count": int(season.get("episode_count") or 0),
            "air_date": season.get("air_date"),
        }
        for season in data.get("seasons") or []
    ]


def import_series_from_tmdb(
    db: Session,
    tmdb_id: int,
    atmosphere_tags: Optional[List[str]] = None,
    pacing: Optional[float] = None,
    with_palette: bool = True,
) -> Movie:
    """
    Ajoute une série TMDb au catalogue (même table que les films, media_type « tv »).

    L'identifiant interne est TV_ID_OFFSET + identifiant TMDb : il ne peut pas entrer en
    collision avec un film, et rejouer l'import ne crée jamais de doublon.

    Lève MovieAlreadyExistsError ou TmdbIntegrationError.
    """
    existing = find_series(db, tmdb_id)
    if existing:
        raise MovieAlreadyExistsError(existing)

    data: Dict[str, Any] = fetch_tmdb_tv_details(tmdb_id)
    inferred_tags, inferred_pacing = infer_atmosphere_and_pacing(data)
    palette = extract_movie_palette(data) if with_palette else None
    first_air_date = data.get("first_air_date") or None

    movie = Movie(
        id=internal_id(MEDIA_TV, int(data["id"])),
        media_type=MEDIA_TV,
        tmdb_id=int(data["id"]),
        title=data.get("name") or data.get("original_name") or "Sans titre",
        original_title=data.get("original_name"),
        year=_parse_release_year(first_air_date),
        first_air_date=first_air_date,
        overview=data.get("overview") or "",
        poster_path=data.get("poster_path"),
        backdrop_path=data.get("backdrop_path"),
        vote_average=float(data.get("vote_average") or 0.0),
        vote_count=int(data.get("vote_count") or 0),
        popularity=float(data.get("popularity") or 0.0),
        original_language=data.get("original_language"),
        number_of_seasons=data.get("number_of_seasons"),
        number_of_episodes=data.get("number_of_episodes"),
        status=data.get("status"),
        seasons=_season_summaries(data),
        pacing=pacing if pacing is not None else inferred_pacing,
        genres=_resolve_genres(db, normalize_tv_genres(g["name"] for g in data.get("genres", []) if g.get("name"))),
        atmosphere_tags=_resolve_tags(db, atmosphere_tags or inferred_tags),
        color_palette=MovieColorPalette(**palette) if palette else None,
    )
    _refresh_feature_vector(movie)

    return _save_new_title(db, movie)


def update_movie(db: Session, movie_id: int, changes: AdminMovieUpdateRequest) -> Movie:
    """
    Applique les champs renseignés, puis recalcule les vecteurs du film.

    Lève MovieNotFoundError.
    """
    movie = db.query(Movie).filter(Movie.id == movie_id).first()
    if not movie:
        raise MovieNotFoundError(movie_id)

    if changes.title is not None:
        movie.title = changes.title.strip()
    if changes.original_title is not None:
        movie.original_title = changes.original_title.strip() or None
    if changes.year is not None:
        movie.year = changes.year
    if changes.overview is not None:
        movie.overview = changes.overview
    if changes.vote_average is not None:
        movie.vote_average = changes.vote_average
    if changes.pacing is not None:
        movie.pacing = changes.pacing
    if changes.genres is not None:
        movie.genres = _resolve_genres(db, changes.genres)
    if changes.atmosphere_tags is not None:
        movie.atmosphere_tags = _resolve_tags(db, changes.atmosphere_tags)

    _refresh_feature_vector(movie)
    db.commit()
    db.refresh(movie)
    return movie
