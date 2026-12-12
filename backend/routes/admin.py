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
from database import get_db
from models import (
    AtmosphereTag,
    Genre,
    Movie,
    MovieColorPalette,
    MovieVector,
    User,
    ViewingHistoryItem,
    WatchlistItem,
    movie_atmosphere_tags,
    movie_genres,
)
from movie_utils import compute_movie_vectors, to_movie_brief_out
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
from tmdb_importer import (
    TmdbIntegrationError,
    extract_movie_palette,
    fetch_tmdb_movie_details,
    infer_atmosphere_and_pacing,
    search_tmdb_movies,
)
from watch_providers_service import watch_providers_service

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
    existing = db.query(Movie).filter(Movie.id == req.tmdb_id).first()
    if existing:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Le film '{existing.title}' (ID TMDb {req.tmdb_id}) est déjà dans le catalogue.",
        )

    try:
        tmdb_data = fetch_tmdb_movie_details(req.tmdb_id)
    except TmdbIntegrationError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message)

    rel_date = tmdb_data.get("release_date") or "2000"
    try:
        year = int(rel_date[:4]) if len(rel_date) >= 4 else 2000
    except ValueError:
        year = 2000

    genre_names = [g["name"] for g in tmdb_data.get("genres", []) if g.get("name")]
    inferred_tags, inferred_pacing = infer_atmosphere_and_pacing(tmdb_data)
    final_tags = req.atmosphere_tags if req.atmosphere_tags else inferred_tags
    final_pacing = req.pacing if req.pacing is not None else inferred_pacing

    palette_dict = extract_movie_palette(tmdb_data)
    vectors = compute_movie_vectors(
        genres=genre_names,
        atmosphere_tags=final_tags,
        year=year,
        pacing=final_pacing,
        palette=palette_dict,
    )

    genre_objs: List[Genre] = []
    for gname in genre_names:
        g_obj = db.query(Genre).filter(Genre.name == gname).first()
        if not g_obj:
            g_obj = Genre(name=gname)
            db.add(g_obj)
            db.flush()
        genre_objs.append(g_obj)

    tag_objs: List[AtmosphereTag] = []
    for tname in final_tags:
        clean_tag = tname.strip().lower()
        t_obj = db.query(AtmosphereTag).filter(AtmosphereTag.name == clean_tag).first()
        if t_obj:
            tag_objs.append(t_obj)

    new_movie = Movie(
        id=int(tmdb_data["id"]),
        title=tmdb_data.get("title") or tmdb_data.get("original_title") or "Sans titre",
        original_title=tmdb_data.get("original_title"),
        year=year,
        overview=tmdb_data.get("overview") or "",
        poster_path=tmdb_data.get("poster_path"),
        backdrop_path=tmdb_data.get("backdrop_path"),
        vote_average=float(tmdb_data.get("vote_average") or 0.0),
        vote_count=int(tmdb_data.get("vote_count") or 0),
        popularity=float(tmdb_data.get("popularity") or 0.0),
        pacing=final_pacing,
        genres=genre_objs,
        atmosphere_tags=tag_objs,
        color_palette=MovieColorPalette(**palette_dict),
        feature_vector=MovieVector(**vectors),
    )
    db.add(new_movie)
    db.commit()
    db.refresh(new_movie)

    # Précharger le cache des plateformes de streaming si disponible
    try:
        watch_providers_service.get_providers_for_movie(new_movie.id)
    except Exception:
        pass

    return _to_movie_detail_out(new_movie)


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
    movie = db.query(Movie).filter(Movie.id == movie_id).first()
    if not movie:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Film introuvable.")

    if req.title is not None:
        movie.title = req.title.strip()
    if req.original_title is not None:
        movie.original_title = req.original_title.strip() or None
    if req.year is not None:
        movie.year = req.year
    if req.overview is not None:
        movie.overview = req.overview
    if req.vote_average is not None:
        movie.vote_average = req.vote_average
    if req.pacing is not None:
        movie.pacing = req.pacing

    if req.genres is not None:
        updated_genres: List[Genre] = []
        for gname in req.genres:
            clean_g = gname.strip()
            if not clean_g:
                continue
            g_obj = db.query(Genre).filter(Genre.name == clean_g).first()
            if not g_obj:
                g_obj = Genre(name=clean_g)
                db.add(g_obj)
                db.flush()
            if g_obj not in updated_genres:
                updated_genres.append(g_obj)
        movie.genres = updated_genres

    if req.atmosphere_tags is not None:
        updated_tags: List[AtmosphereTag] = []
        for tname in req.atmosphere_tags:
            clean_t = tname.strip().lower()
            t_obj = db.query(AtmosphereTag).filter(AtmosphereTag.name == clean_t).first()
            if t_obj and t_obj not in updated_tags:
                updated_tags.append(t_obj)
        movie.atmosphere_tags = updated_tags

    # Mettre à jour le vecteur de caractéristiques pour préserver la cohérence du moteur
    palette_dict = {}
    if movie.color_palette:
        palette_dict = {
            "warmth": movie.color_palette.warmth,
            "coolness": movie.color_palette.coolness,
            "avg_brightness": movie.color_palette.avg_brightness,
            "avg_saturation": movie.color_palette.avg_saturation,
            "contrast": movie.color_palette.contrast,
            "colorfulness": movie.color_palette.colorfulness,
            "darkness_ratio": movie.color_palette.darkness_ratio,
            "vividness_ratio": movie.color_palette.vividness_ratio,
            "teal_ratio": movie.color_palette.teal_ratio,
            "orange_ratio": movie.color_palette.orange_ratio,
        }
    vectors = compute_movie_vectors(
        genres=[g.name for g in movie.genres],
        atmosphere_tags=[t.name for t in movie.atmosphere_tags],
        year=movie.year,
        pacing=movie.pacing,
        palette=palette_dict,
    )
    if movie.feature_vector:
        movie.feature_vector.genre_vec = vectors["genre_vec"]
        movie.feature_vector.atmosphere_vec = vectors["atmosphere_vec"]
        movie.feature_vector.visual_vec = vectors["visual_vec"]
        movie.feature_vector.era_scalar = vectors["era_scalar"]
        movie.feature_vector.pacing_scalar = vectors["pacing_scalar"]
    else:
        movie.feature_vector = MovieVector(**vectors)

    db.commit()
    db.refresh(movie)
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
