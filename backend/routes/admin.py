"""
admin.py — Routes REST d'administration : tableau de bord et comptes (rôle ADMIN uniquement)

Toutes les routes vérifient indépendamment l'authentification et le rôle ADMIN
côté serveur via Depends(require_admin). Le catalogue est géré dans admin_catalog.py.
"""

from datetime import datetime, timezone
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import func
from sqlalchemy.orm import Session

from admin_statistics import compute_admin_statistics
from auth import count_other_active_admins, require_admin
from database import get_db
from models import (
    MEDIA_MOVIE,
    MEDIA_TV,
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
from schemas import (
    AdminOverviewOut,
    AdminStatisticsOut,
    AdminUserOut,
    AdminUserRoleUpdate,
    AdminUserStatusUpdate,
    GenreCountOut,
)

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
