"""
watchlist.py — Routes REST pour la gestion des favoris et listes de films à voir (Watchlist)
"""

from typing import List
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, joinedload

from database import get_db
from models import User, Movie, WatchlistItem
from schemas import (
    WatchlistAddRequest,
    WatchlistUpdateRequest,
    WatchlistItemOut,
)
from auth import get_current_user
from movie_utils import BRIEF_LOAD
from watch_providers_service import DEFAULT_COUNTRY
from .serializers import movie_to_brief, watch_country

router = APIRouter(prefix="/api/watchlist", tags=["Watchlist & Favoris"])


def _to_watchlist_item_out(item: WatchlistItem, country: str = DEFAULT_COUNTRY) -> WatchlistItemOut:
    return WatchlistItemOut(
        id=item.id,
        movie_id=item.movie_id,
        status=item.status,
        notes=item.notes,
        created_at=item.created_at,
        movie=movie_to_brief(item.movie, country),
    )


def _find_item(db: Session, user_id: int, movie_id: int):
    return (
        db.query(WatchlistItem)
        .filter(WatchlistItem.user_id == user_id, WatchlistItem.movie_id == movie_id)
        .first()
    )


def _get_item_or_404(db: Session, user_id: int, movie_id: int) -> WatchlistItem:
    item = _find_item(db, user_id, movie_id)
    if not item:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Ce film n'est pas dans votre watchlist."
        )
    return item


@router.get(
    "",
    response_model=List[WatchlistItemOut],
    summary="Récupérer la Watchlist de l'utilisateur connecté",
    description="Renvoie tous les films sauvegardés par l'utilisateur avec leurs métadonnées complètes."
)
def get_user_watchlist(
    country: str = Depends(watch_country),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    items = (
        db.query(WatchlistItem)
        .options(joinedload(WatchlistItem.movie).options(*BRIEF_LOAD))
        .filter(WatchlistItem.user_id == current_user.id)
        .order_by(WatchlistItem.created_at.desc())
        .all()
    )
    return [_to_watchlist_item_out(item, country) for item in items]


@router.post(
    "",
    response_model=WatchlistItemOut,
    status_code=status.HTTP_201_CREATED,
    summary="Ajouter un film à la Watchlist",
    description="Ajoute un film aux favoris ou à la liste 'à voir' de l'utilisateur."
)
def add_to_watchlist(
    req: WatchlistAddRequest,
    country: str = Depends(watch_country),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    # 1. Vérifier que le film existe dans CineBook
    movie = db.query(Movie).filter(Movie.id == req.movie_id).first()
    if not movie:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Film avec l'ID {req.movie_id} introuvable."
        )

    # 2. Vérifier s'il est déjà dans la watchlist (comportement d'upsert)
    existing = _find_item(db, current_user.id, req.movie_id)
    if existing:
        existing.status = req.status
        if req.notes is not None:
            existing.notes = req.notes
        db.commit()
        db.refresh(existing)
        return _to_watchlist_item_out(existing, country)

    # 3. Créer un nouvel élément
    item = WatchlistItem(
        user_id=current_user.id,
        movie_id=req.movie_id,
        status=req.status,
        notes=req.notes
    )
    db.add(item)
    try:
        db.commit()
    except IntegrityError:
        # Double envoi simultané : l'autre requête a créé la ligne entre-temps (contrainte
        # d'unicité utilisateur + titre). On applique alors le statut demandé à cette ligne.
        db.rollback()
        existing = _find_item(db, current_user.id, req.movie_id)
        if existing is None:
            raise
        existing.status = req.status
        if req.notes is not None:
            existing.notes = req.notes
        db.commit()
        db.refresh(existing)
        return _to_watchlist_item_out(existing, country)
    db.refresh(item)
    return _to_watchlist_item_out(item, country)


@router.delete(
    "/{movie_id}",
    summary="Retirer un film de la Watchlist",
    description="Supprime le film spécifié de la watchlist de l'utilisateur connecté."
)
def remove_from_watchlist(
    movie_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    item = _get_item_or_404(db, current_user.id, movie_id)

    db.delete(item)
    db.commit()
    return {"status": "success", "message": "Film retiré de votre watchlist."}


@router.patch(
    "/{movie_id}",
    response_model=WatchlistItemOut,
    summary="Mettre à jour le statut ou les notes d'un film dans la Watchlist"
)
def update_watchlist_item(
    movie_id: int,
    req: WatchlistUpdateRequest,
    country: str = Depends(watch_country),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    item = _get_item_or_404(db, current_user.id, movie_id)

    if req.status is not None:
        item.status = req.status
    if req.notes is not None:
        item.notes = req.notes

    db.commit()
    db.refresh(item)
    return _to_watchlist_item_out(item, country)
