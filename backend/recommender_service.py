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
(voir tests/test_api_performance.py). Seuls les films renvoyés (top_n) sont chargés en entier.

Le CLASSEMENT tient aussi compte des titres choisis, anime ou non (voir anime_affinity.py).
"""

from typing import Any, Dict, List, Optional

import numpy as np
from sqlalchemy import select
from sqlalchemy.orm import Query, Session

import anime_affinity
import scoring
from models import MEDIA_TYPES, Genre, Movie, MovieVector, movie_genres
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


def _load_candidate_rows(
    db: Session, excluded: set, provider_ids: Optional[set], media_type: Optional[str] = None
) -> list:
    """Vecteurs de tous les films candidats, en une requête légère (pas d'objets Movie complets)."""
    statement = (
        select(
            MovieVector.movie_id,
            MovieVector.genre_vec,
            MovieVector.atmosphere_vec,
            MovieVector.visual_vec,
            MovieVector.era_scalar,
            MovieVector.pacing_scalar,
            Movie.vote_count,
            Movie.media_type,
            Movie.tmdb_id,
            Movie.original_language,
            Movie.original_title,
        )
        .join(Movie, Movie.id == MovieVector.movie_id)
        .where(~MovieVector.movie_id.in_(excluded))
        .order_by(MovieVector.movie_id)  # ordre stable : départage les égalités de score
    )
    if media_type in MEDIA_TYPES:
        statement = statement.where(Movie.media_type == media_type)
    rows = db.execute(statement).all()
    if provider_ids is not None:
        rows = [row for row in rows if row.movie_id in provider_ids]
    return rows


def _animation_ids(db: Session) -> set:
    """Identifiants des titres qui portent le genre Animation."""
    statement = (
        select(movie_genres.c.movie_id)
        .join(Genre, Genre.id == movie_genres.c.genre_id)
        .where(Genre.name == anime_affinity.ANIMATION_GENRE)
    )
    return set(db.execute(statement).scalars())


def _kind(title: Any, title_id: int, animation_ids: set) -> str:
    """Catégorie (anime, autre, incertain) d'un film complet ou d'une ligne candidate."""
    return anime_affinity.classify(
        title_id in animation_ids, title.media_type, title.tmdb_id or title_id, title.original_language, title.original_title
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

        rows = _load_candidate_rows(db, excluded, provider_ids, media_type)
        if not rows:
            return []

        # Un tableau (films x dimensions) par type de vecteur, comparé d'un coup au profil moyen.
        sims = {
            "genre": _cosine_to_reference(np.array([r.genre_vec for r in rows], dtype=float), np.array(centroid["genre"])),
            "atmosphere": _cosine_to_reference(np.array([r.atmosphere_vec for r in rows], dtype=float), np.array(centroid["atmosphere"])),
            "visual": _cosine_to_reference(np.array([r.visual_vec for r in rows], dtype=float), np.array(centroid["visual"])),
            "era": np.maximum(0.0, 1.0 - np.abs(centroid["era"] - np.array([r.era_scalar for r in rows], dtype=float))),
            "pacing": np.maximum(0.0, 1.0 - np.abs(centroid["pacing"] - np.array([r.pacing_scalar for r in rows], dtype=float))),
        }

        # Moyenne pondérée : mêmes termes, dans le même ordre que scoring.weighted_similarity.
        base = 0
        for part in ("genre", "atmosphere", "visual", "era", "pacing"):
            base = base + merged[part] * sims[part]
        base = base / total

        factors = [scoring.discovery_factor(r.vote_count, discovery_slider) for r in rows]

        # Les titres choisis sont-ils des animes ? Le classement des candidats en dépend.
        animation_ids = _animation_ids(db)
        mode, places = anime_affinity.recommendation_plan(
            [_kind(m, m.id, animation_ids) for m in references], top_n, from_watchlist
        )
        kinds = [_kind(r, r.movie_id, animation_ids) for r in rows]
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
            row = rows[i]
            profile = {"genre": row.genre_vec, "atmosphere": row.atmosphere_vec, "visual": row.visual_vec,
                       "era": row.era_scalar, "pacing": row.pacing_scalar}
            sims = scoring.similarities(centroid, profile)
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

        loaded = {m.id: m for m in db.query(Movie).filter(Movie.id.in_([rows[i].movie_id for i in chosen])).all()}

        results = []
        for i in chosen:
            sims, exact_base = exact[i]
            candidate = loaded[rows[i].movie_id]
            tags = [t.name for t in candidate.atmosphere_tags]
            explanation = _explain(scoring.labelled_scores(sims), references, tags)
            if factors[i] > 1.05 and discovery_slider > 0.2:
                explanation += " • Pépite méconnue mise en avant"
            results.append(_result(candidate, sims, exact_base, factors[i], explanation, country))
        return results


recommender_service = DatabaseRecommenderService()
