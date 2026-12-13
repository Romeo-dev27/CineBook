"""
recommender_service.py — Service de calcul des recommandations connecté à la base SQLite

Charge les vecteurs précalculés depuis la table movie_vectors,
exécute le calcul de Similarité Cosinus Pondérée et applique le modificateur
de découverte.
"""

from typing import Any, Dict, List, Optional

import numpy as np
from sqlalchemy.orm import Query, Session

import scoring
from models import Movie
from scoring import InvalidRecommendationWeightsError
from watch_providers_service import watch_providers_service

_NO_PROVIDER_FILTER = ("tous", "all", "tout")


def _resolve_targets(reference_ids: Optional[List[int]], reference_id: Optional[int]) -> List[int]:
    if reference_ids:
        return list(dict.fromkeys(reference_ids))
    return [] if reference_id is None else [reference_id]


def _movies_with_vectors(db: Session) -> Query:
    return db.query(Movie).join(Movie.feature_vector)


def _profile(movie: Movie) -> Dict[str, Any]:
    vector = movie.feature_vector
    return {
        "genre": vector.genre_vec,
        "atmosphere": vector.atmosphere_vec,
        "visual": vector.visual_vec,
        "era": vector.era_scalar,
        "pacing": vector.pacing_scalar,
    }


def _centroid(movies: List[Movie]) -> Dict[str, Any]:
    """Profil moyen des films de référence (le « mix »)."""
    profiles = [_profile(movie) for movie in movies]
    mean = {
        part: np.mean([np.array(p[part], dtype=float) for p in profiles], axis=0).tolist()
        for part in ("genre", "atmosphere", "visual")
    }
    mean.update({part: float(np.mean([float(p[part]) for p in profiles])) for part in ("era", "pacing")})
    return mean


def _matches_provider(movie_id: int, provider: Optional[str]) -> bool:
    if not provider or not provider.strip() or provider.strip().lower() in _NO_PROVIDER_FILTER:
        return True
    return watch_providers_service.movie_matches_provider(movie_id, provider)


def _explain(sub_scores, references: List[Movie], candidate_tags: List[str]) -> str:
    reasons, ranked = scoring.rank_reasons(sub_scores)
    if not reasons and ranked:
        name, value = ranked[0]
        reasons = [f"{name} proche ({int(value * 100)}%)"]
    reference_tags = {tag.name for movie in references for tag in movie.atmosphere_tags}
    common_tags = sorted(reference_tags & set(candidate_tags))

    prefix = f"Vibe mixte ({len(references)} films) • " if len(references) > 1 else ""
    explanation = prefix + " • ".join(reasons)
    if common_tags:
        explanation += f" • Tags partagés : {', '.join(common_tags[:3])}"
    return explanation or "Proximité calculée sur l’ambiance, le style visuel et le rythme."


def _result(candidate: Movie, sims, base: float, factor: float, explanation: str) -> Dict[str, Any]:
    return {
        "id": candidate.id,
        "title": candidate.title,
        "year": candidate.year,
        "poster_path": candidate.poster_path,
        "backdrop_path": candidate.backdrop_path,
        "vote_average": candidate.vote_average,
        "vote_count": candidate.vote_count,
        "genres": [g.name for g in candidate.genres],
        "atmosphere_tags": [t.name for t in candidate.atmosphere_tags],
        "pacing": candidate.pacing,
        "score": round(min(1.0, base * factor), 4),
        "base_similarity": round(base, 4),
        "discovery_factor": round(factor, 2),
        "sub_scores": {k: round(v, 3) for k, v in scoring.labelled_scores(sims).items()},
        "explanation": explanation,
        "streaming_providers": watch_providers_service.get_providers_for_movie(candidate.id),
    }


class DatabaseRecommenderService:
    """Service de recommandation opérant directement sur la base de données SQLite."""

    compute_discovery_factor = staticmethod(scoring.discovery_factor)

    def recommend(
        self,
        db: Session,
        reference_ids: Optional[List[int]] = None,
        reference_id: Optional[int] = None,
        top_n: int = 5,
        weights: Optional[Dict[str, float]] = None,
        discovery_slider: float = 0.3,
        provider: Optional[str] = None,
        exclude_ids: Optional[List[int]] = None,
    ) -> List[Dict[str, Any]]:
        targets = _resolve_targets(reference_ids, reference_id)
        if not targets:
            return []
        references = _movies_with_vectors(db).filter(Movie.id.in_(targets)).all()
        if not references:
            return []

        centroid = _centroid(references)
        merged, total = scoring.merged_weights(weights)
        excluded = set(targets) | set(exclude_ids or [])
        candidates = _movies_with_vectors(db).filter(~Movie.id.in_(excluded)).all()

        results = []
        for candidate in candidates:
            if not candidate.feature_vector or not _matches_provider(candidate.id, provider):
                continue
            sims = scoring.similarities(centroid, _profile(candidate))
            base = scoring.weighted_similarity(sims, merged, total)
            factor = scoring.discovery_factor(candidate.vote_count, discovery_slider)
            tags = [t.name for t in candidate.atmosphere_tags]
            explanation = _explain(scoring.labelled_scores(sims), references, tags)
            if factor > 1.05 and discovery_slider > 0.2:
                explanation += " • Pépite méconnue mise en avant"
            results.append(_result(candidate, sims, base, factor, explanation))

        results.sort(key=lambda item: item["score"], reverse=True)
        return results[:top_n]


recommender_service = DatabaseRecommenderService()
