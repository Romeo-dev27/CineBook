"""
admin_catalog.py — Routes REST d'administration : catalogue, TMDb et imports en masse (rôle ADMIN uniquement)

Même protection que admin.py : Depends(require_admin) est posé sur le routeur entier,
donc aucune route de ce fichier ne peut être appelée sans être administrateur.
"""

from typing import List, Optional

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Query, status
from sqlalchemy.orm import Session, lazyload, selectinload

from auth import require_admin
from catalog_import_service import create_quantity_job, run_quantity_import
from catalog_service import (
    MovieAlreadyExistsError,
    MovieNotFoundError,
    import_movie_from_tmdb,
    import_series_from_tmdb,
    update_movie,
)
from database import SessionLocal, get_db
from models import (
    MEDIA_MOVIE,
    MEDIA_TV,
    CatalogImportJob,
    Movie,
    ViewingHistoryItem,
    WatchlistItem,
)
from movie_utils import series_detail_fields, to_movie_brief_out
from schemas import (
    AdminMovieUpdateRequest,
    AdminTmdbImportRequest,
    CatalogImportRequest,
    ImportJobOut,
    MovieDetailOut,
    SeriesImportRequest,
    ColorPaletteOut,
    TmdbSearchResultOut,
)
from series_service import (
    count_series,
    count_titles,
    create_job,
    get_running_job,
    job_creation_lock,
    run_series_import,
)
from tmdb_importer import TmdbIntegrationError, search_tmdb_movies, search_tmdb_tv

router = APIRouter(
    prefix="/api/admin",
    tags=["Administration"],
    dependencies=[Depends(require_admin)],
)


def _to_movie_detail_out(movie: Movie) -> MovieDetailOut:
    brief = to_movie_brief_out(movie)
    palette_out = None
    if movie.color_palette:
        palette_out = ColorPaletteOut.model_validate(movie.color_palette)
    return MovieDetailOut(
        **brief.model_dump(),
        original_title=movie.original_title,
        overview=movie.overview,
        popularity=movie.popularity,
        color_palette=palette_out,
        **series_detail_fields(movie),
    )


# ── 1. Fiches du catalogue & TMDb ─────────────────────────────────────────────

@router.get("/movies", response_model=List[MovieDetailOut], summary="Lister et rechercher le catalogue admin")
def admin_list_movies(
    query: Optional[str] = Query(None),
    media_type: Optional[str] = Query(None, description="movie, tv ou all (défaut : tout)"),
    limit: int = Query(100, ge=1, le=300),
    skip: int = Query(0, ge=0),
    db: Session = Depends(get_db),
):
    # 1. Identifiants de la page seulement. La recherche reste faite en Python (mêmes règles de
    #    minuscules et d'accents sur SQLite et PostgreSQL), mais sur trois colonnes légères.
    light = db.query(Movie.id, Movie.title, Movie.original_title).order_by(Movie.title.asc(), Movie.id.asc())
    if media_type in (MEDIA_MOVIE, MEDIA_TV):
        light = light.filter(Movie.media_type == media_type)
    if query and query.strip():
        needle = query.strip().lower()
        matching = [
            row.id
            for row in light.all()
            if needle in (row.title or "").lower()
            or needle in (row.original_title or "").lower()
        ]
        page_ids = matching[skip : skip + limit]
    else:
        page_ids = [row.id for row in light.offset(skip).limit(limit).all()]

    # 2. Fiches complètes de ces titres uniquement (au plus `limit`), remises dans l'ordre de la page.
    movies = (
        db.query(Movie)
        .options(selectinload(Movie.genres), selectinload(Movie.atmosphere_tags), lazyload(Movie.feature_vector))
        .filter(Movie.id.in_(page_ids))
        .all()
    )
    by_id = {movie.id: movie for movie in movies}
    return [_to_movie_detail_out(by_id[movie_id]) for movie_id in page_ids if movie_id in by_id]


@router.get("/tmdb/search", response_model=List[TmdbSearchResultOut], summary="Rechercher des films ou des séries sur TMDb")
def admin_search_tmdb(
    query: str = Query(..., min_length=1, description="Titre à rechercher sur TMDb"),
    year: Optional[int] = Query(None, ge=1888, le=2100),
    media_type: str = Query(MEDIA_MOVIE, pattern="^(movie|tv)$", description="movie (défaut) ou tv"),
    db: Session = Depends(get_db),
):
    search = search_tmdb_tv if media_type == MEDIA_TV else search_tmdb_movies
    try:
        results = search(query=query, year=year)
    except TmdbIntegrationError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message)

    # Identifiants TMDb déjà présents POUR CE TYPE (un film et une série peuvent partager un numéro).
    # Seuls les titres trouvés sont cherchés en base, pas tout le catalogue.
    found_ids = [item["tmdb_id"] for item in results]
    existing_ids = {
        row[0]
        for row in db.query(Movie.tmdb_id).filter(Movie.media_type == media_type, Movie.tmdb_id.in_(found_ids)).all()
    }
    return [
        TmdbSearchResultOut(**item, already_in_catalog=item["tmdb_id"] in existing_ids)
        for item in results
    ]


@router.post(
    "/movies/import-tmdb",
    response_model=MovieDetailOut,
    status_code=status.HTTP_201_CREATED,
    summary="Importer un film depuis TMDb dans le catalogue CineBook",
)
def admin_import_movie_from_tmdb(
    req: AdminTmdbImportRequest,
    db: Session = Depends(get_db),
):
    importer = import_series_from_tmdb if req.media_type == MEDIA_TV else import_movie_from_tmdb
    try:
        movie = importer(
            db, req.tmdb_id, atmosphere_tags=req.atmosphere_tags, pacing=req.pacing
        )
    except MovieAlreadyExistsError as exc:
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(exc))
    except TmdbIntegrationError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message)
    return _to_movie_detail_out(movie)


@router.patch(
    "/movies/{movie_id}",
    response_model=MovieDetailOut,
    summary="Modifier les métadonnées d'un film du catalogue",
)
def admin_update_movie(
    movie_id: int,
    req: AdminMovieUpdateRequest,
    db: Session = Depends(get_db),
):
    try:
        movie = update_movie(db, movie_id, req)
    except MovieNotFoundError:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Film introuvable.")
    return _to_movie_detail_out(movie)


@router.delete(
    "/movies/{movie_id}",
    summary="Retirer un film du catalogue CineBook (sans affecter TMDb)",
)
def admin_delete_movie(
    movie_id: int,
    db: Session = Depends(get_db),
):
    movie = db.query(Movie).filter(Movie.id == movie_id).first()
    if not movie:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Film introuvable.")

    title = movie.title
    # Supprimer explicitement les dépendances éventuelles pour garantir l'intégrité
    db.query(WatchlistItem).filter(WatchlistItem.movie_id == movie_id).delete(synchronize_session=False)
    db.query(ViewingHistoryItem).filter(ViewingHistoryItem.movie_id == movie_id).delete(synchronize_session=False)
    db.delete(movie)
    db.commit()
    return {
        "status": "success",
        "message": f"Film '{title}' retiré du catalogue CineBook (TMDb inchangé).",
    }


# ── 2. Importation en masse (films et séries) ─────────────────────────────────

def _to_job_out(job: CatalogImportJob, db: Session) -> ImportJobOut:
    out = ImportJobOut.model_validate(job)
    out.in_catalog = count_titles(db, job.media_type)
    out.series_in_catalog = count_series(db)
    return out


def _run_import_in_background(job_id: int, target: int, with_palette: bool) -> None:
    """Exécutée après la réponse HTTP, avec sa propre session (celle de la requête est fermée)."""
    db = SessionLocal()
    try:
        run_series_import(db, job_id, target=target, with_palette=with_palette)
    finally:
        db.close()


@router.post(
    "/series/import",
    response_model=ImportJobOut,
    status_code=status.HTTP_202_ACCEPTED,
    summary="Lancer (ou reprendre) l'importation de séries TMDb",
)
def start_series_import(
    req: SeriesImportRequest,
    background_tasks: BackgroundTasks,
    db: Session = Depends(get_db),
):
    """Ajoute des séries jusqu'à `target` au total. Les séries déjà présentes sont ignorées :
    relancer après une interruption reprend simplement là où l'import s'était arrêté."""
    with job_creation_lock(db):
        if get_running_job(db):
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Un import est déjà en cours.")
        job = create_job(db, req.target)
    background_tasks.add_task(_run_import_in_background, job.id, req.target, req.with_palette)
    return _to_job_out(job, db)


@router.get(
    "/series/import/latest",
    response_model=Optional[ImportJobOut],
    summary="État du dernier import de séries (null s'il n'y en a jamais eu)",
)
def latest_series_import(db: Session = Depends(get_db)):
    get_running_job(db)  # marque « interrompu » un import dont le serveur s'est arrêté
    job = (
        db.query(CatalogImportJob)
        .filter(CatalogImportJob.media_type == MEDIA_TV)
        .order_by(CatalogImportJob.id.desc())
        .first()
    )
    return _to_job_out(job, db) if job else None


def _run_quantity_import_in_background(job_id: int, with_palette: bool) -> None:
    """Exécutée après la réponse HTTP, avec sa propre session."""
    db = SessionLocal()
    try:
        run_quantity_import(db, job_id, with_palette=with_palette)
    finally:
        db.close()


@router.post(
    "/catalog/import",
    response_model=ImportJobOut,
    status_code=status.HTTP_202_ACCEPTED,
    summary="Ajouter N nouveaux films ou séries depuis TMDb",
)
def start_catalog_import(
    req: CatalogImportRequest,
    background_tasks: BackgroundTasks,
    db: Session = Depends(get_db),
):
    """Ajoute `quantity` titres absents du catalogue, quelle que soit sa taille actuelle.
    Un seul import (films ou séries) tourne à la fois : 409 sinon."""
    with job_creation_lock(db):
        if get_running_job(db):
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Un import est déjà en cours.")
        job = create_quantity_job(db, req.media_type, req.quantity)
    background_tasks.add_task(_run_quantity_import_in_background, job.id, req.with_palette)
    return _to_job_out(job, db)


@router.get(
    "/catalog/import/latest",
    response_model=Optional[ImportJobOut],
    summary="État du dernier import en masse, films ou séries (null s'il n'y en a jamais eu)",
)
def latest_catalog_import(db: Session = Depends(get_db)):
    get_running_job(db)  # marque « interrompu » un import dont le serveur s'est arrêté
    job = db.query(CatalogImportJob).order_by(CatalogImportJob.id.desc()).first()
    return _to_job_out(job, db) if job else None
