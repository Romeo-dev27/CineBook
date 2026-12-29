"""
recommend.py — Route POST /api/recommend pour le moteur de recommandation CineBook

Reçoit l'ID du film de référence, les pondérations des 5 vecteurs et
le curseur de découverte, puis renvoie les N films les plus similaires avec
leurs explications détaillées ("Pourquoi ce film ?").
"""

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from database import get_db
from models import Movie
from schemas import (
    RecommendRequest,
    RecommendResponse,
    RecommendationItem,
    WatchProviderOut,
)
from recommender_service import InvalidRecommendationWeightsError, recommender_service
from watch_providers_service import DEFAULT_COUNTRY, watch_providers_service
from .serializers import movie_to_brief, watch_country

router = APIRouter(prefix="/api", tags=["Recommandations"])


@router.post(
    "/recommend",
    response_model=RecommendResponse,
    summary="Calculer les recommandations cinématographiques",
    description="Prend un ou plusieurs films de référence (multi-seeds), des pondérations (Ambiance, Visuel, Genre, Époque, Rythme) et un curseur de découverte pour retourner les meilleures recommandations expliquées."
)
def recommend_movies(
    req: RecommendRequest,
    country: str = Depends(watch_country),
    db: Session = Depends(get_db)
):
    # 1. Résoudre la liste des films de référence (supporte movie_ids ou movie_id unique)
    target_ids = req.get_movie_ids()
    if not target_ids:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Au moins un film de référence doit être fourni."
        )

    # 2. Vérifier l'existence des films de référence
    ref_movies = db.query(Movie).filter(Movie.id.in_(target_ids)).all()
    if not ref_movies:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Film(s) de référence {target_ids} introuvable(s)."
        )

    # Conserver l'ordre original des IDs demandés
    id_to_movie = {m.id: m for m in ref_movies}
    ordered_ref_movies = [id_to_movie[mid] for mid in target_ids if mid in id_to_movie]

    # 3. Convertir les poids Pydantic en dictionnaire pour le service
    weights_dict = req.weights.model_dump() if req.weights else None

    # 4. Calculer les recommandations via le service basé sur la moyenne mathématique
    try:
        raw_results = recommender_service.recommend(
            db=db,
            reference_ids=target_ids,
            top_n=req.top_n,
            weights=weights_dict,
            discovery_slider=req.discovery_slider,
            provider=req.provider,
            exclude_ids=req.exclude_ids,
            media_type=req.media_type,
            country=country,
            from_watchlist=req.from_watchlist,
        )
    except InvalidRecommendationWeightsError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=str(exc),
        )

    # 5. Réutilise le sérialiseur partagé (movies.py / watchlist.py aussi)
    ref_briefs = [movie_to_brief(m, country) for m in ordered_ref_movies]

    # 6. Injecter les plateformes dans les items de recommandation bruts
    _enrich_with_providers(raw_results, country)

    items = [RecommendationItem(**item) for item in raw_results]

    return RecommendResponse(
        reference_movie=ref_briefs[0],
        reference_movies=ref_briefs,
        recommendations=items
    )


def _enrich_with_providers(raw_results, country: str = DEFAULT_COUNTRY):
    """Ajoute streaming_providers à chaque item brut qui ne les a pas déjà."""
    for item in raw_results:
        if "streaming_providers" not in item:
            item["streaming_providers"] = [
                WatchProviderOut(**p)
                for p in watch_providers_service.get_providers_for_movie(item["id"], country)
            ]


# Garde les anciens fournisseurs (watch_providers_service) accessibles pour
# la rétrocompatibilité si un autre module importe depuis ce fichier.
__all__ = ["router", "movie_to_brief", "_enrich_with_providers"]


# Petit import toléré pour éviter une dépendance circulaire
from typing import TYPE_CHECKING
if TYPE_CHECKING:  # pragma: no cover
    from schemas import MovieBriefOut  # noqa: F401
