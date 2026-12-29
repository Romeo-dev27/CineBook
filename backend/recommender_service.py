"""
recommender_service.py — Service de calcul des recommandations connecté à la base de données (SQLite ou PostgreSQL)

Charge les vecteurs précalculés depuis la table movie_vectors,
exécute le calcul de Similarité Cosinus Pondérée et applique le modificateur
de découverte.

Le calcul est « vectorisé » : tous les films candidats sont comparés au profil de référence
en une seule opération numpy (un tableau par type de vecteur), au lieu d'une boucle Python
film par film. Ce calcul rapide sert à présélectionner les meilleurs candidats ; leurs scores
définitifs sont ensuite recalculés avec les fonctions d'origine de scoring.py, car numpy peut
différer d'un millionième de milliardième sur une somme, ce qui suffirait à changer un « 75 % »
affiché en « 74 % ». Résultat : strictement les mêmes scores et textes qu'avant
(voir tests/test_api_performance.py). Seuls les films renvoyés (top_n) sont chargés.

Les vecteurs du catalogue sont gardés en mémoire entre deux appels (voir candidate_index.py).

Le CLASSEMENT tient aussi compte des titres choisis, anime ou non (voir anime_affinity.py).
"""

from typing import Any, Dict, List, Optional

import numpy as np
from sqlalchemy.orm import Query, Session

import anime_affinity
import scoring
from candidate_index import CandidateIndex, candidate_cache
from models import MEDIA_TYPES, Movie
from movie_utils import BRIEF_LOAD
from scoring import InvalidRecommendationWeightsError
from watch_providers_service import DEFAULT_COUNTRY, watch_providers_service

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


def _matches_provider_legacy(movie_id: int, provider: Optional[str]) -> bool:
    """Ancien filtre film par film : conservé pour comparer, dans les tests, avec le filtre par ensemble."""
    if not provider or not provider.strip() or provider.strip().lower() in _NO_PROVIDER_FILTER:
        return True
    return watch_providers_service.movie_matches_provider(movie_id, provider)


def _cosine_to_reference(matrix: np.ndarray, reference: np.ndarray) -> np.ndarray:
    """Similarité cosinus de chaque ligne de `matrix` avec `reference` (0.0 si un vecteur est nul)."""
    reference_norm = np.linalg.norm(reference)
    norms = np.linalg.norm(matrix, axis=1)
    sims = np.zeros(len(matrix))
    if reference_norm == 0:
        return sims
    valid = norms != 0
    sims[valid] = (matrix[valid] @ reference) / (norms[valid] * reference_norm)
    return sims


def _select_candidates(
    index: CandidateIndex, excluded: set, provider_ids: Optional[set], media_type: Optional[str]
) -> List[int]:
    """Positions, dans l'index, des titres qui peuvent être recommandés (par identifiant croissant)."""
    wanted_type = media_type if media_type in MEDIA_TYPES else None
    return [
        position
        for position, movie_id in enumerate(index.ids)
        if movie_id not in excluded
        and (provider_ids is None or movie_id in provider_ids)
        and (wanted_type is None or index.media_types[position] == wanted_type)
    ]


def _reference_kind(movie: Movie) -> str:
    """Catégorie (anime, autre, incertain) d'un titre choisi par l'utilisateur."""
    is_animation = any(genre.name == anime_affinity.ANIMATION_GENRE for genre in movie.genres)
    return anime_affinity.classify(
        is_animation, movie.media_type, movie.tmdb_id or movie.id, movie.original_language, movie.original_title
    )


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


def _result(
    candidate: Movie, sims: Dict[str, float], base: float, factor: float, explanation: str, country: str = DEFAULT_COUNTRY
) -> Dict[str, Any]:
    return {
        "id": candidate.id,
        "media_type": candidate.media_type or "movie",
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
        "streaming_providers": watch_providers_service.get_providers_for_title(
            candidate.media_type or "movie", candidate.tmdb_id or candidate.id, country
        ),
        "streaming_by_country": watch_providers_service.get_providers_by_country(
            candidate.media_type or "movie", candidate.tmdb_id or candidate.id
        ),
    }


class DatabaseRecommenderService:
    """Service de recommandation opérant directement sur la base de données configurée (SQLite ou PostgreSQL)."""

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
        media_type: Optional[str] = None,
        country: str = DEFAULT_COUNTRY,
        from_watchlist: bool = False,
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

        provider_ids = None
        if provider and provider.strip().lower() not in _NO_PROVIDER_FILTER:
            provider_ids = watch_providers_service.movie_ids_for_provider(provider, country)

        index = candidate_cache.get(db)
        candidates = _select_candidates(index, excluded, provider_ids, media_type)
        if not candidates:
            return []

        # Un tableau (films x dimensions) par type de vecteur, comparé d'un coup au profil moyen.
        sims = {
            part: _cosine_to_reference(index.vectors[part][candidates], np.array(centroid[part]))
            for part in ("genre", "atmosphere", "visual")
        }
        sims.update({
            part: np.maximum(0.0, 1.0 - np.abs(centroid[part] - index.vectors[part][candidates]))
            for part in ("era", "pacing")
        })

        # Moyenne pondérée : mêmes termes, dans le même ordre que scoring.weighted_similarity.
        base = 0
        for part in ("genre", "atmosphere", "visual", "era", "pacing"):
            base = base + merged[part] * sims[part]
        base = base / total

        factors = [scoring.discovery_factor(index.vote_counts[c], discovery_slider) for c in candidates]

        # Les titres choisis sont-ils des animes ? Le classement des candidats en dépend.
        mode, places = anime_affinity.recommendation_plan(
            [_reference_kind(movie) for movie in references], top_n, from_watchlist
        )
        kinds = [index.kinds[c] for c in candidates]
        # « limité » : anime (ou doute) quand la part d'anime de la liste finale est encadrée.
        limited = [places is not None and kind != anime_affinity.OTHER for kind in kinds]
        approx = [anime_affinity.ranking_score(b, f, k, mode) for b, f, k in zip(base.tolist(), factors, kinds)]

        # Présélection : les films dont le score approché est proche de celui du top_n, compté
        # séparément pour les animes limités et les autres (chaque groupe a ses places).
        # La marge (0,001) est des millions de fois plus grande que l'écart d'arrondi de numpy
        # (de l'ordre de 1e-16) : aucun film du vrai top_n ne peut être écarté.
        cutoffs = {}
        for group in (False, True):
            ranked = sorted((value for value, is_limited in zip(approx, limited) if is_limited is group), reverse=True)
            cutoffs[group] = ranked[top_n - 1] - 0.001 if 0 < top_n <= len(ranked) else None
        shortlist = [i for i, value in enumerate(approx) if cutoffs[limited[i]] is None or value >= cutoffs[limited[i]]]

        # Calcul final EXACT, avec les fonctions d'origine de scoring.py, sur la présélection
        # seulement : les scores et explications rendus sont ceux de l'ancienne boucle.
        exact = {}
        for i in shortlist:
            sims = scoring.similarities(centroid, index.profile(candidates[i]))
            exact_base = scoring.weighted_similarity(sims, merged, total)
            exact[i] = (sims, exact_base)

        # Choix des top_n titres, du mieux classé au moins bien classé. À égalité, la plus forte
        # affinité passe d'abord : avec Découverte au maximum, beaucoup de titres plafonnent à
        # 100 % et leur ordre dépendait seulement de leur identifiant en base.
        def ranking_key(i: int) -> tuple:
            exact_base = exact[i][1]
            return round(anime_affinity.ranking_score(exact_base, factors[i], kinds[i], mode), 4), exact_base

        chosen = anime_affinity.pick(sorted(shortlist, key=ranking_key, reverse=True), limited, top_n, places)
        # Affichage par pourcentage décroissant : le score affiché reste l'affinité × Découverte.
        chosen.sort(key=lambda i: round(min(1.0, exact[i][1] * factors[i]), 4), reverse=True)

        chosen_ids = [index.ids[candidates[i]] for i in chosen]
        loaded = {
            movie.id: movie
            for movie in db.query(Movie).options(*BRIEF_LOAD).filter(Movie.id.in_(chosen_ids)).all()
        }
        if len(loaded) < len(chosen_ids):
            # Un titre vient d'être supprimé par un autre processus : on relit le catalogue et on
            # recommence, sans ce titre. Chaque reprise en écarte au moins un : la boucle se termine.
            candidate_cache.invalidate()
            return self.recommend(
                db, reference_ids=targets, top_n=top_n, weights=weights, discovery_slider=discovery_slider,
                provider=provider, exclude_ids=list(excluded | (set(chosen_ids) - set(loaded))),
                media_type=media_type, country=country, from_watchlist=from_watchlist,
            )

        results = []
        for i, movie_id in zip(chosen, chosen_ids):
            sims, exact_base = exact[i]
            candidate = loaded[movie_id]
            tags = [t.name for t in candidate.atmosphere_tags]
            explanation = _explain(scoring.labelled_scores(sims), references, tags)
            if factors[i] > 1.05 and discovery_slider > 0.2:
                explanation += " • Pépite méconnue mise en avant"
            results.append(_result(candidate, sims, exact_base, factors[i], explanation, country))
        return results


recommender_service = DatabaseRecommenderService()
