"""
rules.py — Règles simples et testables : décennies, langues, pays, qualité.
"""

import re
import unicodedata
from datetime import date
from typing import Any, Dict, List, Optional

from . import settings as S


def year_of(release_date: Optional[str]) -> Optional[int]:
    """'1994-09-23' → 1994 ; date absente ou invalide → None."""
    if not release_date or not re.match(r"^\d{4}-\d{2}-\d{2}$", release_date):
        return None
    return int(release_date[:4])


def decade_label(year: Optional[int]) -> str:
    if year is None:
        return "unknown"
    return "<1950" if year < 1950 else str(year // 10 * 10)


def language_bucket(code: Optional[str]) -> str:
    code = (code or "").lower()
    if code == "cn":          # cantonais : TMDb le sépare du chinois « zh »
        code = "zh"
    return code if code in S.LANGUAGE_QUOTAS and code != "other" else "other"


def country_bucket(code: Optional[str]) -> str:
    code = (code or "").upper()
    return code if code in S.COUNTRY_QUOTAS and code != "other" else "other"


def primary_genre(genres: List[str]) -> Optional[str]:
    """Genre le plus rare du film (voir GENRE_RARITY_ORDER) ; None si aucun genre connu."""
    for name in S.GENRE_RARITY_ORDER:
        if name in genres:
            return name
    return None


def bayesian_score(item: Dict[str, Any]) -> float:
    """Note pondérée par le nombre de votes (formule « WR » type IMDb)."""
    votes = float(item.get("vote_count") or 0)
    rating = float(item.get("vote_average") or 0)
    m, c = S.BAYES_PRIOR_VOTES, S.BAYES_PRIOR_MEAN
    return votes / (votes + m) * rating + m / (votes + m) * c


def min_votes_for(year: Optional[int], language: Optional[str]) -> int:
    relaxed = (year is not None and year < S.RELAXED_BEFORE_YEAR) or language_bucket(language) != "en"
    return S.MIN_VOTE_COUNT_RELAXED if relaxed else S.MIN_VOTE_COUNT_DEFAULT


def normalize_title(title: str) -> str:
    """Titre sans accents, minuscules, sans ponctuation : sert à repérer les doublons."""
    base = unicodedata.normalize("NFKD", title or "").encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", " ", base.lower()).strip()


def passes_discover_filters(item: Dict[str, Any]) -> bool:
    """Filtre rapide sur un résultat /discover (avant d'appeler /movie/{id})."""
    year = year_of(item.get("release_date"))
    if year is None or year < S.MIN_YEAR or year > date.today().year:
        return False
    if item.get("adult") or item.get("video") or not item.get("poster_path"):
        return False
    if (item.get("vote_average") or 0) < S.MIN_VOTE_AVERAGE:
        return False
    return (item.get("vote_count") or 0) >= min_votes_for(year, item.get("original_language"))


def exclusion_reason(movie: Dict[str, Any], today: Optional[date] = None) -> Optional[str]:
    """Raison d'exclusion d'un film enrichi, ou None s'il est acceptable."""
    today = today or date.today()
    if movie.get("id") in S.EXCLUDED_IDS:
        return S.EXCLUDED_IDS[movie["id"]]
    year = year_of(movie.get("release_date"))
    if year is None:
        return "date de sortie absente ou invalide"
    if year < S.MIN_YEAR:
        return f"antérieur à {S.MIN_YEAR}"
    if movie.get("release_date") > today.isoformat():
        return "pas encore sorti"
    if movie.get("adult"):
        return "contenu adulte"
    if movie.get("status") != "Released":
        return "statut différent de Released"
    if not movie.get("title"):
        return "titre manquant"
    if not movie.get("poster_path"):
        return "affiche manquante"
    if not movie.get("backdrop_path"):
        return "image de fond manquante"
    if len(movie.get("overview") or "") < S.MIN_OVERVIEW_CHARS:
        return "synopsis absent ou trop court"
    if (movie.get("runtime") or 0) < S.MIN_RUNTIME:
        return f"durée inférieure à {S.MIN_RUNTIME} min (ou inconnue)"
    genres = movie.get("genres") or []
    if not genres or primary_genre(genres) is None:
        return "aucun genre exploitable"
    if S.EXCLUDED_GENRES & set(genres):
        return "téléfilm (TV Movie)"
    if not movie.get("countries"):
        return "pays de production inconnu"
    if (movie.get("vote_average") or 0) < S.MIN_VOTE_AVERAGE:
        return f"note inférieure à {S.MIN_VOTE_AVERAGE}"
    if (movie.get("vote_count") or 0) < min_votes_for(year, movie.get("original_language")):
        return "trop peu de votes (film mal documenté)"
    return None
