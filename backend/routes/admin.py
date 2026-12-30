"""
admin.py — Routes REST d'administration CineBook (RBAC strict : rôle ADMIN uniquement)

Toutes les routes vérifient indépendamment l'authentification et le rôle ADMIN
côté serveur via Depends(require_admin).
"""

from datetime import datetime, timezone
from typing import List, Optional

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Query, status
from sqlalchemy import func
from sqlalchemy.orm import Session, lazyload, selectinload

from admin_statistics import compute_admin_statistics
from auth import count_other_active_admins, require_admin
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
    ROLES,
    ROLE_ADMIN,
    ROLE_USER,
    AtmosphereTag,
    Genre,
    Movie,
    User,
    ViewingHistoryItem,
    WatchlistItem,
    movie_atmosphere_tags,
    movie_genres,
)
from movie_utils import series_detail_fields, to_movie_brief_out
from schemas import (
    AdminMovieUpdateRequest,
    AdminOverviewOut,
    AdminStatisticsOut,
    AdminTmdbImportRequest,
    AdminUserOut,
    AdminUserRoleUpdate,
    AdminUserStatusUpdate,
    CatalogImportRequest,
    GenreCountOut,
    ImportJobOut,
    MovieDetailOut,
    SeriesImportRequest,
    ColorPaletteOut,
    TmdbSearchResultOut,
)
from series_service import count_series, count_titles, create_job, get_running_job, job_creation_lock, run_series_import
from tmdb_importer import TmdbIntegrationError, search_tmdb_movies, search_tmdb_tv

router = APIRouter(
    prefix="/api/admin",
    tags=["Administration"],
    dependencies=[Depends(require_admin)],
)


def _watchlist_counts(db: Session, user_ids: List[int]) -> dict:
    """Nombre d'éléments de watchlist par utilisateur, en UNE requête groupée (au lieu d'un COUNT par compte)."""
    if not user_ids:
        return {}
    rows = (
        db.query(WatchlistItem.user_id, func.count(WatchlistItem.id))
        .filter(WatchlistItem.user_id.in_(user_ids))
        .group_by(WatchlistItem.user_id)
        .all()
    )
    return {user_id: int(count) for user_id, count in rows}


def _to_admin_user_out(user, db: Session, wl_count: Optional[int] = None) -> AdminUserOut:
    """`user` : un User ou une ligne avec les mêmes champs. `wl_count` évite une requête quand il est déjà connu."""
    if wl_count is None:
        wl_count = db.query(WatchlistItem).filter(WatchlistItem.user_id == user.id).count()
    return AdminUserOut(
        id=user.id,
        email=user.email,
        display_name=user.display_name,
        avatar_url=user.avatar_url,
        role=(user.role or ROLE_USER).upper(),
        is_active=bool(user.is_active),
        created_at=user.created_at,
        watchlist_count=wl_count,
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


# ── 1. Vue d'ensemble / Statistiques réelles ──────────────────────────────────

@router.get("/overview", response_model=AdminOverviewOut, summary="Statistiques réelles du tableau de bord")
def get_admin_overview(db: Session = Depends(get_db)):
    total_users = db.query(User).count()
    active_users = db.query(User).filter(User.is_active == True).count()
    admin_count = db.query(User).filter(User.role == ROLE_ADMIN, User.is_active == True).count()
    total_movies = db.query(Movie).filter(Movie.media_type == MEDIA_MOVIE).count()
    total_series = db.query(Movie).filter(Movie.media_type == MEDIA_TV).count()
    total_watchlist_items = db.query(WatchlistItem).count()
    total_history_items = db.query(ViewingHistoryItem).count()
    avg_rating = db.query(func.avg(Movie.vote_average)).scalar() or 0.0

    recent_users_rows = (
        db.query(User)
        .order_by(User.created_at.desc(), User.id.desc())
        .limit(8)
        .all()
    )

    recent_counts = _watchlist_counts(db, [u.id for u in recent_users_rows])

    top_genres_rows = (
        db.query(Genre.name, func.count(movie_genres.c.movie_id).label("cnt"))
        .join(movie_genres, Genre.id == movie_genres.c.genre_id)
        .group_by(Genre.id)
        .order_by(func.count(movie_genres.c.movie_id).desc(), Genre.name.asc())
        .limit(6)
        .all()
    )

    top_tags_rows = (
        db.query(AtmosphereTag.name, func.count(movie_atmosphere_tags.c.movie_id).label("cnt"))
        .join(movie_atmosphere_tags, AtmosphereTag.id == movie_atmosphere_tags.c.tag_id)
        .group_by(AtmosphereTag.id)
        .order_by(func.count(movie_atmosphere_tags.c.movie_id).desc(), AtmosphereTag.name.asc())
        .limit(6)
        .all()
    )

    return AdminOverviewOut(
        total_users=total_users,
        active_users=active_users,
        admin_count=admin_count,
        total_movies=total_movies,
        total_series=total_series,
        total_watchlist_items=total_watchlist_items,
        total_history_items=total_history_items,
        avg_movie_rating=round(float(avg_rating), 2),
        recent_users=[_to_admin_user_out(u, db, recent_counts.get(u.id, 0)) for u in recent_users_rows],
        top_genres=[GenreCountOut(name=name, count=int(cnt)) for name, cnt in top_genres_rows],
        top_atmosphere_tags=[GenreCountOut(name=name, count=int(cnt)) for name, cnt in top_tags_rows],
    )


@router.get(
    "/statistics",
    response_model=AdminStatisticsOut,
    summary="Statistiques détaillées du tableau de bord (agrégations SQL)",
)
def get_admin_statistics(db: Session = Depends(get_db)):
    return compute_admin_statistics(db)


# ── 2. Gestion des Utilisateurs & Rôles ───────────────────────────────────────

@router.get("/users", response_model=List[AdminUserOut], summary="Lister et rechercher les utilisateurs")
def list_users(
    query: Optional[str] = Query(None, description="Recherche par nom d'affichage ou email"),
    role: Optional[str] = Query(None, description="Filtre optionnel par rôle (USER ou ADMIN)"),
    is_active: Optional[bool] = Query(None, description="Filtre optionnel par statut actif"),
    limit: int = Query(100, ge=1, le=500),
    skip: int = Query(0, ge=0),
    db: Session = Depends(get_db),
):
    # Seules les colonnes affichées sont lues (ni mot de passe haché, ni préférences JSON).
    q = db.query(
        User.id, User.email, User.display_name, User.avatar_url, User.role, User.is_active, User.created_at
    )
    if role and role.strip().upper() in ROLES:
        q = q.filter(User.role == role.strip().upper())
    if is_active is not None:
        q = q.filter(User.is_active == is_active)

    users = q.order_by(User.created_at.desc(), User.id.desc()).all()

    # Recherche faite en Python, comme avant : la mise en minuscules reste identique pour les accents
    # sur SQLite et PostgreSQL. La table des comptes est petite ; le coût qui comptait était les COUNT.
    if query and query.strip():
        needle = query.strip().lower()
        users = [
            u
            for u in users
            if needle in (u.email or "").lower()
            or needle in (u.display_name or "").lower()
        ]

    paginated = users[skip : skip + limit]
    counts = _watchlist_counts(db, [u.id for u in paginated])
    return [_to_admin_user_out(u, db, counts.get(u.id, 0)) for u in paginated]


@router.patch(
    "/users/{user_id}/status",
    response_model=AdminUserOut,
    summary="Activer ou désactiver un compte utilisateur",
)
def update_user_status(
    user_id: int,
    req: AdminUserStatusUpdate,
    current_admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    target = db.query(User).filter(User.id == user_id).first()
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Utilisateur introuvable.")

    if target.id == current_admin.id and not req.is_active:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Un administrateur ne peut pas désactiver son propre compte.",
        )

    if (target.role or ROLE_USER).upper() == ROLE_ADMIN and not req.is_active:
        other_active_admins = count_other_active_admins(db, target.id)
        if other_active_admins == 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Impossible de désactiver le dernier administrateur actif.",
            )

    target.is_active = req.is_active
    target.updated_at = datetime.now(timezone.utc)
    db.commit()
    db.refresh(target)
    return _to_admin_user_out(target, db)


@router.patch(
    "/users/{user_id}/role",
    response_model=AdminUserOut,
    summary="Attribuer ou révoquer le rôle ADMIN",
)
def update_user_role(
    user_id: int,
    req: AdminUserRoleUpdate,
    current_admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    target = db.query(User).filter(User.id == user_id).first()
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Utilisateur introuvable.")

    new_role = req.role.upper()
    current_target_role = (target.role or ROLE_USER).upper()

    if target.id == current_admin.id and new_role != ROLE_ADMIN:
        active_admins = (
            db.query(User)
            .filter(User.role == ROLE_ADMIN, User.is_active == True)
            .count()
        )
        if active_admins <= 1:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Impossible de retirer votre propre accès : vous êtes le dernier administrateur actif.",
            )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Un administrateur ne peut pas révoquer ses propres privilèges administrateur.",
        )

    if current_target_role == ROLE_ADMIN and new_role != ROLE_ADMIN:
        other_active_admins = count_other_active_admins(db, target.id)
        if other_active_admins == 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Impossible de révoquer le dernier administrateur actif.",
            )

    target.role = new_role
    target.updated_at = datetime.now(timezone.utc)
    db.commit()
    db.refresh(target)
    return _to_admin_user_out(target, db)


# ── 3. Gestion du Catalogue & Intégration TMDb ────────────────────────────────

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
    existing_ids = {row[0] for row in db.query(Movie.tmdb_id).filter(Movie.media_type == media_type).all()}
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


# ── 4. Importation en masse (films et séries) ─────────────────────────────────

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
