"""
profile.py — Routes REST pour le Profil Utilisateur CineBook

Protégées par get_current_user (chaque utilisateur accède uniquement à ses propres données) :
  - Informations personnelles (GET/PATCH /api/profile)
  - Préférences cinématographiques & recommandations intégrées
  - Historique des fiches de films consultées (GET/POST/DELETE /api/profile/history)
  - Changement de mot de passe & suppression de compte
"""

from datetime import datetime, timezone
from typing import List

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy import func, literal, select
from sqlalchemy.orm import Session

from auth import count_other_active_admins, create_user_token, get_current_user, hash_password, verify_password
from database import get_db
from rate_limit import enforce_sensitive_limit
from models import (
    MEDIA_TV,
    AtmosphereTag,
    Genre,
    Movie,
    MovieVector,
    User,
    ViewingHistoryItem,
    WatchlistItem,
    ROLE_ADMIN,
    ROLE_USER,
    movie_atmosphere_tags,
    movie_genres,
)
from movie_utils import MOOD_TO_ATMOSPHERES, to_movie_brief_out
from .serializers import watch_country
from recommender_service import recommender_service
from schemas import (
    ChangePasswordRequest,
    CinemaProfileOut,
    MediaBreakdownOut,
    ProfileGenreOut,
    DeleteAccountRequest,
    PreferenceRecommendationsOut,
    RecommendationItem,
    UserPreferencesUpdate,
    UserProfileOut,
    UserProfileUpdate,
    ViewingHistoryItemOut,
    WatchProviderOut,
)
from watch_providers_service import watch_providers_service

router = APIRouter(prefix="/api/profile", tags=["Profil Utilisateur"])


def _matching_ids(db: Session, model, wanted_names: set) -> List[int]:
    """Identifiants des genres/tags dont le nom (en minuscules) figure dans `wanted_names`.

    Ces tables sont minuscules (quelques dizaines de lignes) : la comparaison reste faite en Python,
    avec exactement la même mise en minuscules qu'avant (accents compris), quelle que soit la base.
    """
    if not wanted_names:
        return []
    return [row.id for row in db.query(model.id, model.name).all() if row.name.lower() in wanted_names]


def _match_counts(link_table, key_column, ids: List[int]):
    """Sous-requête : nombre de genres (ou tags) correspondants par film, ou None s'il n'y a rien à compter."""
    if not ids:
        return None
    return (
        select(link_table.c.movie_id.label("movie_id"), func.count().label("n"))
        .where(key_column.in_(ids))
        .group_by(link_table.c.movie_id)
        .subquery()
    )


def select_preference_seed_ids(db: Session, pref_genres: set, pref_atmos: set, limit: int = 3) -> List[int]:
    """
    Les `limit` films qui correspondent le mieux aux préférences (2 points par genre, 1,5 par ambiance),
    à départager par note moyenne puis par identifiant. Un seul SELECT groupé : seuls les identifiants
    sortent de la base, le catalogue n'est plus chargé en objets.
    """
    genre_counts = _match_counts(movie_genres, movie_genres.c.genre_id, _matching_ids(db, Genre, pref_genres))
    atmo_counts = _match_counts(
        movie_atmosphere_tags, movie_atmosphere_tags.c.tag_id, _matching_ids(db, AtmosphereTag, pref_atmos)
    )
    if genre_counts is None and atmo_counts is None:
        return []

    score = literal(0.0)
    query = select(Movie.id).join(MovieVector, MovieVector.movie_id == Movie.id)
    if genre_counts is not None:
        query = query.outerjoin(genre_counts, genre_counts.c.movie_id == Movie.id)
        score = score + func.coalesce(genre_counts.c.n, 0) * 2.0
    if atmo_counts is not None:
        query = query.outerjoin(atmo_counts, atmo_counts.c.movie_id == Movie.id)
        score = score + func.coalesce(atmo_counts.c.n, 0) * 1.5
    query = (
        query.where(score > 0)
        .order_by(score.desc(), func.coalesce(Movie.vote_average, 0.0).desc(), Movie.id.asc())
        .limit(limit)
    )
    return list(db.execute(query).scalars().all())


def _build_profile_out(user: User, db: Session) -> UserProfileOut:
    watchlist_count = db.query(WatchlistItem).filter(WatchlistItem.user_id == user.id).count()
    history_count = db.query(ViewingHistoryItem).filter(ViewingHistoryItem.user_id == user.id).count()
    return UserProfileOut(
        id=user.id,
        email=user.email,
        display_name=user.display_name,
        avatar_url=user.avatar_url,
        role=(user.role or ROLE_USER).upper(),
        is_active=bool(user.is_active),
        preferred_genres=list(user.preferred_genres or []),
        preferred_moods=list(user.preferred_moods or []),
        preferred_atmospheres=list(user.preferred_atmospheres or []),
        created_at=user.created_at,
        watchlist_count=watchlist_count,
        history_count=history_count,
    )


def _clean_list(items: List[str]) -> List[str]:
    seen = set()
    cleaned: List[str] = []
    for item in items:
        val = item.strip()
        key = val.lower()
        if val and key not in seen:
            seen.add(key)
            cleaned.append(val)
    return cleaned[:20]


@router.get("", response_model=UserProfileOut, summary="Récupérer le profil complet")
def get_profile(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    return _build_profile_out(current_user, db)


CINEMA_PROFILE_TOP_GENRES = 8
CINEMA_PROFILE_PREVIEW = 8
CINEMA_PROFILE_RECENT = 6


@router.get(
    "/cinema",
    response_model=CinemaProfileOut,
    summary="Profil cinématographique de l'utilisateur connecté",
    description=(
        "Statistiques exactes calculées à partir des données de l'utilisateur connecté uniquement : "
        "favoris (statut « favorite »), watchlist, historique des fiches consultées."
    ),
)
def get_cinema_profile(
    country: str = Depends(watch_country),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    uid = current_user.id

    # 1) Watchlist : un seul GROUP BY (statut, type de contenu).
    rows = (
        db.query(WatchlistItem.status, Movie.media_type, func.count(WatchlistItem.id))
        .join(Movie, Movie.id == WatchlistItem.movie_id)
        .filter(WatchlistItem.user_id == uid)
        .group_by(WatchlistItem.status, Movie.media_type)
        .all()
    )
    by_status = {"favorite": MediaBreakdownOut(), "watched": MediaBreakdownOut(), "to_watch": MediaBreakdownOut()}
    library = MediaBreakdownOut()
    for item_status, media_type, count in rows:
        target = by_status.get(item_status)
        field = "series" if media_type == MEDIA_TV else "movies"
        if target is not None:
            setattr(target, field, getattr(target, field) + count)
        setattr(library, field, getattr(library, field) + count)

    # 2) Historique : un GROUP BY par type de contenu.
    history = MediaBreakdownOut()
    for media_type, count in (
        db.query(Movie.media_type, func.count(ViewingHistoryItem.id))
        .join(Movie, Movie.id == ViewingHistoryItem.movie_id)
        .filter(ViewingHistoryItem.user_id == uid)
        .group_by(Movie.media_type)
        .all()
    ):
        field = "series" if media_type == MEDIA_TV else "movies"
        setattr(history, field, getattr(history, field) + count)

    # 3) Favoris : films et genres sont chargés par jointure (pas de requête par titre).
    favorites = (
        db.query(WatchlistItem)
        .filter(WatchlistItem.user_id == uid, WatchlistItem.status == "favorite")
        .order_by(WatchlistItem.created_at.desc(), WatchlistItem.id.desc())
        .all()
    )
    genre_counts: dict = {}
    for item in favorites:
        if item.movie is None:
            continue
        for genre in {g.name for g in item.movie.genres}:
            genre_counts[genre] = genre_counts.get(genre, 0) + 1
    total_favorites = len(favorites)
    top_genres = sorted(genre_counts.items(), key=lambda kv: (-kv[1], kv[0]))[:CINEMA_PROFILE_TOP_GENRES]

    # 4) Quelques fiches récentes de l'historique.
    recent = (
        db.query(ViewingHistoryItem)
        .filter(ViewingHistoryItem.user_id == uid)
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
        favorite_genres=[
            ProfileGenreOut(name=name, count=count, percent=round(count * 100 / total_favorites, 1))
            for name, count in top_genres
        ],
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


@router.patch("", response_model=UserProfileOut, summary="Mettre à jour les informations personnelles")
def update_profile(
    req: UserProfileUpdate,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    fields_set = req.model_fields_set
    if "display_name" in fields_set:
        current_user.display_name = req.display_name
    if "avatar_url" in fields_set:
        current_user.avatar_url = req.avatar_url

    current_user.updated_at = datetime.now(timezone.utc)
    db.commit()
    db.refresh(current_user)
    return _build_profile_out(current_user, db)


@router.put("/preferences", response_model=UserProfileOut, summary="Enregistrer les préférences cinématographiques")
def update_preferences(
    req: UserPreferencesUpdate,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    current_user.preferred_genres = _clean_list(req.preferred_genres)
    current_user.preferred_moods = _clean_list(req.preferred_moods)
    current_user.preferred_atmospheres = _clean_list(req.preferred_atmospheres)
    current_user.updated_at = datetime.now(timezone.utc)
    db.commit()
    db.refresh(current_user)
    return _build_profile_out(current_user, db)


@router.get(
    "/preferences/recommendations",
    response_model=PreferenceRecommendationsOut,
    summary="Recommandations basées sur les préférences du profil",
)
def get_preference_recommendations(
    country: str = Depends(watch_country),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    pref_genres = {g.lower() for g in (current_user.preferred_genres or [])}
    pref_moods = [m.lower() for m in (current_user.preferred_moods or [])]
    pref_atmos = {a.lower() for a in (current_user.preferred_atmospheres or [])}
    for mood in pref_moods:
        for mapped_tag in MOOD_TO_ATMOSPHERES.get(mood, []):
            pref_atmos.add(mapped_tag.lower())

    if not pref_genres and not pref_atmos:
        return PreferenceRecommendationsOut(has_preferences=False, recommendations=[])

    # Sélectionner jusqu'à 3 films du catalogue qui correspondent le mieux aux préférences
    # pour alimenter le moteur de recommandation existant sans le modifier.
    seed_ids = select_preference_seed_ids(db, pref_genres, pref_atmos)
    if not seed_ids:
        return PreferenceRecommendationsOut(has_preferences=True, recommendations=[])

    watchlist_ids = [
        row.movie_id
        for row in db.query(WatchlistItem.movie_id).filter(WatchlistItem.user_id == current_user.id).all()
    ]

    raw_recs = recommender_service.recommend(
        db=db,
        reference_ids=seed_ids,
        top_n=6,
        weights={
            "atmosphere": 2.0 if pref_atmos else 1.2,
            "visual": 1.0,
            "genre": 1.8 if pref_genres else 1.0,
            "era": 0.3,
            "pacing": 0.7,
        },
        discovery_slider=0.45,
        exclude_ids=watchlist_ids,
        country=country,
    )

    for item in raw_recs:
        if "streaming_providers" not in item:
            item["streaming_providers"] = [
                WatchProviderOut(**p)
                for p in watch_providers_service.get_providers_for_movie(item["id"], country)
            ]

    return PreferenceRecommendationsOut(
        has_preferences=True,
        recommendations=[RecommendationItem(**item) for item in raw_recs],
    )


@router.get(
    "/history",
    response_model=List[ViewingHistoryItemOut],
    summary="Films récemment consultés",
)
def get_viewing_history(
    country: str = Depends(watch_country),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    items = (
        db.query(ViewingHistoryItem)
        .filter(ViewingHistoryItem.user_id == current_user.id)
        .order_by(ViewingHistoryItem.viewed_at.desc())
        .limit(30)
        .all()
    )
    return [
        ViewingHistoryItemOut(
            id=item.id,
            movie_id=item.movie_id,
            viewed_at=item.viewed_at,
            movie=to_movie_brief_out(item.movie, country),
        )
        for item in items
        if item.movie is not None
    ]


@router.post(
    "/history/{movie_id}",
    response_model=ViewingHistoryItemOut,
    status_code=status.HTTP_201_CREATED,
    summary="Enregistrer la consultation d'une fiche de film",
)
def record_movie_view(
    movie_id: int,
    country: str = Depends(watch_country),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    movie = db.query(Movie).filter(Movie.id == movie_id).first()
    if not movie:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Film avec l'ID {movie_id} introuvable.",
        )

    now = datetime.now(timezone.utc)
    existing = (
        db.query(ViewingHistoryItem)
        .filter(
            ViewingHistoryItem.user_id == current_user.id,
            ViewingHistoryItem.movie_id == movie_id,
        )
        .first()
    )
    if existing:
        existing.viewed_at = now
        db.commit()
        db.refresh(existing)
        target = existing
    else:
        target = ViewingHistoryItem(
            user_id=current_user.id,
            movie_id=movie_id,
            viewed_at=now,
        )
        db.add(target)
        db.commit()
        db.refresh(target)

    return ViewingHistoryItemOut(
        id=target.id,
        movie_id=target.movie_id,
        viewed_at=target.viewed_at,
        movie=to_movie_brief_out(movie, country),
    )


@router.delete("/history", summary="Effacer tout l'historique des films consultés")
def clear_viewing_history(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    deleted = (
        db.query(ViewingHistoryItem)
        .filter(ViewingHistoryItem.user_id == current_user.id)
        .delete(synchronize_session=False)
    )
    db.commit()
    return {"status": "success", "deleted_count": deleted}


@router.delete("/history/{movie_id}", summary="Retirer un film de l'historique de consultation")
def remove_history_item(
    movie_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    item = (
        db.query(ViewingHistoryItem)
        .filter(
            ViewingHistoryItem.user_id == current_user.id,
            ViewingHistoryItem.movie_id == movie_id,
        )
        .first()
    )
    if not item:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Ce film ne figure pas dans votre historique récent.",
        )
    db.delete(item)
    db.commit()
    return {"status": "success"}


@router.post("/change-password", summary="Modifier le mot de passe")
def change_password(
    req: ChangePasswordRequest,
    request: Request,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    enforce_sensitive_limit(request, "change_password", current_user.id)
    if not verify_password(req.current_password, current_user.hashed_password):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Le mot de passe actuel est incorrect.",
        )

    # Révoque tous les jetons émis avant ce changement (token_version), puis renvoie
    # un nouveau jeton à la session courante pour ne pas la déconnecter.
    current_user.hashed_password = hash_password(req.new_password)
    current_user.token_version = int(current_user.token_version or 0) + 1
    current_user.updated_at = datetime.now(timezone.utc)
    db.commit()
    db.refresh(current_user)
    return {
        "status": "success",
        "message": "Mot de passe mis à jour.",
        "access_token": create_user_token(current_user),
    }


@router.delete("", summary="Supprimer définitivement son propre compte")
def delete_own_account(
    req: DeleteAccountRequest,
    request: Request,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    enforce_sensitive_limit(request, "delete_account", current_user.id)
    if not verify_password(req.password, current_user.hashed_password):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Mot de passe incorrect. Suppression annulée.",
        )

    if (current_user.role or ROLE_USER).upper() == ROLE_ADMIN:
        other_active_admins = count_other_active_admins(db, current_user.id)
        if other_active_admins == 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Impossible de supprimer le dernier compte administrateur actif.",
            )

    db.delete(current_user)
    db.commit()
    return {"status": "success", "message": "Compte supprimé définitivement."}
