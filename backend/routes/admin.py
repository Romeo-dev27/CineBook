"""
admin.py — Routes REST d'administration CineBook (RBAC strict : rôle ADMIN uniquement)

Toutes les routes vérifient indépendamment l'authentification et le rôle ADMIN
côté serveur via Depends(require_admin).
"""

from datetime import datetime, timezone
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import func
from sqlalchemy.orm import Session

from auth import require_admin
from catalog_service import (
    MovieAlreadyExistsError,
    MovieNotFoundError,
    import_movie_from_tmdb,
    update_movie,
)
from database import get_db
from models import (
    AtmosphereTag,
    Genre,
    Movie,
    User,
    ViewingHistoryItem,
    WatchlistItem,
    movie_atmosphere_tags,
    movie_genres,
)
from movie_utils import to_movie_brief_out
from schemas import (
    AdminMovieUpdateRequest,
    AdminOverviewOut,
    AdminTmdbImportRequest,
    AdminUserOut,
    AdminUserRoleUpdate,
    AdminUserStatusUpdate,
    GenreCountOut,
    MovieDetailOut,
    ColorPaletteOut,
    TmdbSearchResultOut,
)
from tmdb_importer import TmdbIntegrationError, search_tmdb_movies

router = APIRouter(
    prefix="/api/admin",
    tags=["Administration"],
    dependencies=[Depends(require_admin)],
)


def _to_admin_user_out(user: User, db: Session) -> AdminUserOut:
    wl_count = db.query(WatchlistItem).filter(WatchlistItem.user_id == user.id).count()
    return AdminUserOut(
        id=user.id,
        email=user.email,
        display_name=user.display_name,
        avatar_url=user.avatar_url,
        role=(user.role or "USER").upper(),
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
    )


# ── 1. Vue d'ensemble / Statistiques réelles ──────────────────────────────────

@router.get("/overview", response_model=AdminOverviewOut, summary="Statistiques réelles du tableau de bord")
def get_admin_overview(db: Session = Depends(get_db)):
    total_users = db.query(User).count()
    active_users = db.query(User).filter(User.is_active == True).count()
    admin_count = db.query(User).filter(User.role == "ADMIN", User.is_active == True).count()
    total_movies = db.query(Movie).count()
    total_watchlist_items = db.query(WatchlistItem).count()
    total_history_items = db.query(ViewingHistoryItem).count()
    avg_rating = db.query(func.avg(Movie.vote_average)).scalar() or 0.0

    recent_users_rows = (
        db.query(User)
        .order_by(User.created_at.desc(), User.id.desc())
        .limit(8)
        .all()
    )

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
        total_watchlist_items=total_watchlist_items,
        total_history_items=total_history_items,
        avg_movie_rating=round(float(avg_rating), 2),
        recent_users=[_to_admin_user_out(u, db) for u in recent_users_rows],
        top_genres=[GenreCountOut(name=name, count=int(cnt)) for name, cnt in top_genres_rows],
        top_atmosphere_tags=[GenreCountOut(name=name, count=int(cnt)) for name, cnt in top_tags_rows],
    )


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
    q = db.query(User)
    if role and role.strip().upper() in ("USER", "ADMIN"):
        q = q.filter(User.role == role.strip().upper())
    if is_active is not None:
        q = q.filter(User.is_active == is_active)

    users = q.order_by(User.created_at.desc(), User.id.desc()).all()

    if query and query.strip():
        needle = query.strip().lower()
        users = [
            u
            for u in users
            if needle in (u.email or "").lower()
            or needle in (u.display_name or "").lower()
        ]

    paginated = users[skip : skip + limit]
    return [_to_admin_user_out(u, db) for u in paginated]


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

    if (target.role or "USER").upper() == "ADMIN" and not req.is_active:
        other_active_admins = (
            db.query(User)
            .filter(User.role == "ADMIN", User.is_active == True, User.id != target.id)
            .count()
        )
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
    current_target_role = (target.role or "USER").upper()

    if target.id == current_admin.id and new_role != "ADMIN":
        active_admins = (
            db.query(User)
            .filter(User.role == "ADMIN", User.is_active == True)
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

    if current_target_role == "ADMIN" and new_role != "ADMIN":
        other_active_admins = (
            db.query(User)
            .filter(User.role == "ADMIN", User.is_active == True, User.id != target.id)
            .count()
        )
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
    limit: int = Query(100, ge=1, le=300),
    skip: int = Query(0, ge=0),
    db: Session = Depends(get_db),
):
    movies = db.query(Movie).order_by(Movie.title.asc(), Movie.id.asc()).all()
    if query and query.strip():
        needle = query.strip().lower()
        movies = [
            m
            for m in movies
            if needle in (m.title or "").lower()
            or needle in (m.original_title or "").lower()
        ]
    return [_to_movie_detail_out(m) for m in movies[skip : skip + limit]]


@router.get("/tmdb/search", response_model=List[TmdbSearchResultOut], summary="Rechercher des films sur TMDb")
def admin_search_tmdb(
    query: str = Query(..., min_length=1, description="Titre du film à rechercher sur TMDb"),
    year: Optional[int] = Query(None, ge=1888, le=2100),
    db: Session = Depends(get_db),
):
    try:
        results = search_tmdb_movies(query=query, year=year)
    except TmdbIntegrationError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message)

    existing_ids = {row[0] for row in db.query(Movie.id).all()}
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
    try:
        movie = import_movie_from_tmdb(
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
