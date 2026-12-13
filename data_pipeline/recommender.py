"""
recommender.py — Moteur mathématique pur de recommandation CineBook

Ce module calcule la Similarité Cosinus Pondérée (Weighted Cosine Similarity)
sur les 5 sous-vecteurs de caractéristiques et applique un modificateur
de découverte pour favoriser les pépites méconnues.

Aucun framework de Machine Learning lourd n'est utilisé : uniquement du calcul
matriciel vectoriel pur avec NumPy.
"""

import json
from pathlib import Path
from typing import List, Dict, Any, Optional
from backend import scoring
from data_pipeline.config import DATA_DIR

import unicodedata

def _strip_accents(text: str) -> str:
    """Retire les accents pour une recherche insensible aux diacritiques (ex: Amelie -> Amélie)."""
    return "".join(
        c for c in unicodedata.normalize("NFD", text)
        if unicodedata.category(c) != "Mn"
    ).lower().strip()


class CineRecommender:
    """Moteur de recommandation basé sur la Similarité Cosinus Pondérée."""

    def __init__(self, matrix_path: Optional[Path] = None):
        path = matrix_path or (DATA_DIR / "feature_matrix.json")
        if not path.exists():
            raise FileNotFoundError(f"Matrice introuvable : {path}. Exécute d'abord build_vectors.py.")
        
        self.movies: Dict[str, Any] = json.loads(path.read_text(encoding="utf-8"))
        self._title_lookup = {
            _strip_accents(m["title"]): mid for mid, m in self.movies.items()
        }

    def find_movie_by_title(self, query: str) -> Optional[Dict[str, Any]]:
        """Recherche insensible à la casse et aux accents."""
        q = _strip_accents(query)
        # 1. Correspondance exacte
        if q in self._title_lookup:
            return self.movies[self._title_lookup[q]]
        # 2. Correspondance partielle
        for title, mid in self._title_lookup.items():
            if q in title:
                return self.movies[mid]
        return None

    _cosine_sim = staticmethod(scoring.cosine_sim)
    _scalar_sim = staticmethod(scoring.scalar_sim)

    def compute_discovery_factor(self, vote_count: int, discovery_weight: float) -> float:
        """Même modificateur de découverte que l'API (voir backend/scoring.py)."""
        return scoring.discovery_factor(vote_count, discovery_weight)

    @staticmethod
    def _profile(movie: Dict[str, Any]) -> Dict[str, Any]:
        vectors = movie["vectors"]
        profile = {part: vectors[part] for part in ("genre", "atmosphere", "visual")}
        profile.update({part: vectors[part][0] for part in ("era", "pacing")})
        return profile

    def _score(self, ref, candidate, weights, total: float, discovery_slider: float) -> Dict[str, Any]:
        """Score d'un candidat et explication « Pourquoi ce film ? »."""
        sims = scoring.similarities(self._profile(ref), self._profile(candidate))
        base = scoring.weighted_similarity(sims, weights, total)
        factor = self.compute_discovery_factor(candidate.get("vote_count", 5000), discovery_slider)
        sub_scores = scoring.labelled_scores(sims)
        reasons, _ = scoring.rank_reasons(sub_scores)
        explanation = " • ".join(reasons)
        common_tags = list(set(ref["atmosphere_tags"]) & set(candidate["atmosphere_tags"]))
        if common_tags:
            explanation += f" • Tags partagés : {', '.join(common_tags[:3])}"
        if factor > 1.05 and discovery_slider > 0.2:
            explanation += " • 💎 Pépite méconnue mise en avant"

        result = {key: candidate[key] for key in (
            "id", "title", "year", "vote_average", "vote_count", "genres", "atmosphere_tags", "pacing")}
        result.update(
            score=round(min(1.0, base * factor), 4),
            base_similarity=round(base, 4),
            discovery_factor=round(factor, 2),
            sub_scores={k: round(v, 3) for k, v in sub_scores.items()},
            explanation=explanation,
        )
        return result

    def recommend(
        self,
        reference_id: int,
        top_n: int = 5,
        weights: Optional[Dict[str, float]] = None,
        discovery_slider: float = 0.3,
    ) -> List[Dict[str, Any]]:
        """
        Génère les recommandations pour un film de référence.

        Args:
            reference_id: ID TMDb du film
            top_n: Nombre de recommandations souhaitées
            weights: Dictionnaire des pondérations (genre, atmosphere, visual, era, pacing)
            discovery_slider: 0.0 (neutre) à 1.0 (forte prime à la découverte)

        Returns:
            Liste ordonnée de dictionnaires avec le score et l'explication.
        """
        ref_key = str(reference_id)
        if ref_key not in self.movies:
            raise KeyError(f"Film ID {reference_id} non trouvé dans la base.")

        merged, total = scoring.merged_weights(weights)
        results = [
            self._score(self.movies[ref_key], candidate, merged, total, discovery_slider)
            for mid, candidate in self.movies.items()
            if mid != ref_key  # on ne se recommande pas soi-même
        ]
        results.sort(key=lambda item: item["score"], reverse=True)
        return results[:top_n]
