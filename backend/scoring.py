"""
scoring.py — Calcul de similarité partagé par l'API et le pipeline hors ligne.

Fonctions pures, sans accès à la base : le moteur de l'API (recommender_service) et
celui de la ligne de commande (data_pipeline.recommender) donnent les mêmes scores.
"""

import math
from typing import Any, Dict, List, Optional, Tuple

import numpy as np

DEFAULT_WEIGHTS = {"atmosphere": 1.5, "visual": 1.2, "genre": 1.0, "era": 0.5, "pacing": 0.8}
_VECTOR_PARTS = ("genre", "atmosphere", "visual")
_SCALAR_PARTS = ("era", "pacing")
# Ordre d'affichage des explications « Pourquoi ce film ? ».
_SUB_SCORE_LABELS = (
    ("Ambiance", "atmosphere"),
    ("Esthétique Visuelle", "visual"),
    ("Rythme", "pacing"),
    ("Genres", "genre"),
    ("Époque", "era"),
)


class InvalidRecommendationWeightsError(ValueError):
    """Somme des pondérations nulle ou négative : la moyenne pondérée est indéfinie."""


def cosine_sim(v1: List[float], v2: List[float]) -> float:
    a = np.array(v1)
    b = np.array(v2)
    norm_a = np.linalg.norm(a)
    norm_b = np.linalg.norm(b)
    if norm_a == 0 or norm_b == 0:
        return 0.0
    return float(np.dot(a, b) / (norm_a * norm_b))


def scalar_sim(s1: float, s2: float) -> float:
    """Proximité de deux valeurs de [0, 1]."""
    return max(0.0, 1.0 - abs(s1 - s2))


def discovery_factor(vote_count: int, discovery_weight: float) -> float:
    """Bonus aux films peu connus, malus aux plus votés ; 1.0 si le curseur est à zéro."""
    if discovery_weight <= 0.0:
        return 1.0
    log_votes = math.log10(max(1, vote_count) + 10)
    multiplier = 1.0 + (4.0 / log_votes - 1.0) * (discovery_weight * 0.35)
    return max(0.65, min(1.45, multiplier))


def merged_weights(weights: Optional[Dict[str, float]]) -> Tuple[Dict[str, float], float]:
    """Complète les pondérations par défaut et renvoie leur somme, strictement positive."""
    merged = dict(DEFAULT_WEIGHTS)
    merged.update(weights or {})
    total = sum(merged.values())
    if total <= 0:
        raise InvalidRecommendationWeightsError(
            "La somme des pondérations doit être strictement positive : active au moins un critère."
        )
    return merged, total


def similarities(reference: Dict[str, Any], candidate: Dict[str, Any]) -> Dict[str, float]:
    """Similarité critère par critère entre deux profils de même forme."""
    sims = {part: cosine_sim(reference[part], candidate[part]) for part in _VECTOR_PARTS}
    sims.update({part: scalar_sim(reference[part], candidate[part]) for part in _SCALAR_PARTS})
    return sims


def weighted_similarity(sims: Dict[str, float], weights: Dict[str, float], total: float) -> float:
    ordered = ("genre", "atmosphere", "visual", "era", "pacing")
    return sum(weights[part] * sims[part] for part in ordered) / total


def labelled_scores(sims: Dict[str, float]) -> Dict[str, float]:
    return {label: sims[part] for label, part in _SUB_SCORE_LABELS}


def rank_reasons(sub_scores: Dict[str, float]) -> Tuple[List[str], List[Tuple[str, float]]]:
    """Les deux critères les plus forts (s'ils dépassent 50 %) et le classement complet."""
    ranked = sorted(sub_scores.items(), key=lambda item: item[1], reverse=True)
    reasons = [f"{name} très proche ({int(value * 100)}%)" for name, value in ranked[:2] if value >= 0.50]
    return reasons, ranked
