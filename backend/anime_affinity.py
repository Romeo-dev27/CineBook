"""
anime_affinity.py — Distinguer l'anime du reste de l'animation, et adapter les recommandations.

Deux rôles :

1. classify() range un titre dans une de ces trois catégories :
     - ANIME     : animation japonaise ;
     - OTHER     : prise de vues réelles, ou animation non japonaise (Pixar, Spider-Verse...) ;
     - UNCERTAIN : animation que les métadonnées ne permettent pas de trancher.

2. recommendation_plan(), ranking_score() et pick() adaptent le CLASSEMENT aux titres choisis par
   l'utilisateur. Le pourcentage d'affinité affiché n'est jamais modifié : il garde exactement son sens.

Aucune requête SQL ici : fonctions pures, faciles à tester.
"""

import json
import re
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Tuple

ANIMATION_GENRE = "Animation"

ANIME = "anime"
OTHER = "other"
UNCERTAIN = "uncertain"

# Mode de recommandation, déduit des titres choisis.
MODE_NEUTRAL = "neutral"  # mélange anime + non-anime, ou titre incertain : classement d'origine
MODE_ANIME = "anime"
MODE_NON_ANIME = "non_anime"

# Titre choisi non-anime : un anime doit être nettement meilleur que ses concurrents (5 % de
# handicap) et il ne peut pas dépasser une recommandation sur cinq.
ANIME_PENALTY = 0.95
ONE_ANIME_EVERY = 5
# Titre choisi anime : avantage donné aux autres animes.
ANIME_BONUS = 1.05

# Langue originale TMDb des films d'animation du catalogue (identifiant TMDb -> langue). Les films
# importés avant ce module n'ont pas de langue en base (seules les séries en avaient une).
_LANGUAGES_FILE = Path(__file__).resolve().parent / "data" / "animation_languages.json"

# Séries de studios japonais que TMDb déclare en anglais (coproductions) : la langue seule se trompe.
_ANIME_DESPITE_LANGUAGE = {
    ("tv", 105248),  # Cyberpunk: Edgerunners (studio Trigger)
    ("tv", 231003),  # Lazarus (studio MAPPA)
}

# Animation chinoise ou coréenne : souvent proche du style anime, sans être japonaise. Rien dans
# les métadonnées ne permet de trancher.
_AMBIGUOUS_LANGUAGES = {"zh", "cn", "ko"}

_KANA = re.compile(r"[\u3041-\u3096\u30a1-\u30fa]")  # hiragana et katakana : propres au japonais


def _load_languages() -> Dict[int, str]:
    try:
        return {int(key): value for key, value in json.loads(_LANGUAGES_FILE.read_text(encoding="utf-8")).items()}
    except (OSError, ValueError):
        return {}  # fichier absent ou illisible : on se rabat sur le titre original


_LANGUAGES = _load_languages()


def classify(
    is_animation: bool,
    media_type: Optional[str],
    tmdb_id: Optional[int],
    original_language: Optional[str],
    original_title: Optional[str],
) -> str:
    """ANIME, OTHER ou UNCERTAIN, du signal le plus fiable au moins fiable."""
    if not is_animation:
        return OTHER
    kind = media_type or "movie"
    if (kind, tmdb_id) in _ANIME_DESPITE_LANGUAGE:
        return ANIME
    language = original_language or (_LANGUAGES.get(tmdb_id) if kind == "movie" else None)
    if language:
        if language == "ja":
            return ANIME
        return UNCERTAIN if language in _AMBIGUOUS_LANGUAGES else OTHER
    # Langue inconnue : des kanas dans le titre original prouvent le japonais ; sinon on ne sait pas.
    return ANIME if _KANA.search(original_title or "") else UNCERTAIN


def reference_mode(kinds: Iterable[str]) -> str:
    """Mode à appliquer selon la catégorie des titres choisis (tous d'accord, sinon neutre)."""
    distinct = set(kinds)
    if distinct == {ANIME}:
        return MODE_ANIME
    if distinct == {OTHER}:
        return MODE_NON_ANIME
    return MODE_NEUTRAL


def recommendation_plan(
    kinds: Iterable[str], top_n: int, from_watchlist: bool = False
) -> Tuple[str, Optional[Tuple[int, int]]]:
    """
    Mode de classement, et places (anime, non-anime) si la part d'anime est encadrée, sinon None.

    Une liste « À regarder » (from_watchlist) suit sa composition, et non la règle « tous
    d'accord, sinon neutre » des titres choisis à la main. Les titres incertains n'y comptent pas.
    """
    kinds = list(kinds)
    one_in_five = (max(1, top_n // ONE_ANIME_EVERY), top_n)
    if from_watchlist:
        anime, others = kinds.count(ANIME), kinds.count(OTHER)
        if anime and others:
            if anime < others:  # anime minoritaire : au plus un sur cinq, jamais forcé
                return MODE_NEUTRAL, one_in_five
            places = int(top_n * anime / (anime + others) + 0.5)  # à proportion de la liste
            return MODE_NEUTRAL, (places, top_n - places)
        if anime or others:
            kinds = [ANIME if anime else OTHER]
    mode = reference_mode(kinds)
    return mode, one_in_five if mode == MODE_NON_ANIME else None


def is_limited(kind: str, mode: str) -> bool:
    """Vrai si ce candidat est un anime (ou un doute) face à des titres choisis non-anime."""
    return mode == MODE_NON_ANIME and kind != OTHER


def ranking_score(base: float, factor: float, kind: str, mode: str) -> float:
    """
    Score utilisé pour CLASSER (jamais affiché), à partir de l'affinité et du facteur Découverte.

    Titre choisi non-anime : l'anime perd le bonus Découverte (monter le curseur ne le favorise
    donc pas) et subit ANIME_PENALTY. Titre choisi anime : l'anime reçoit ANIME_BONUS.
    """
    if is_limited(kind, mode):
        return min(1.0, base * min(1.0, factor)) * ANIME_PENALTY
    score = min(1.0, base * factor)
    if mode == MODE_ANIME and kind == ANIME:
        return score * ANIME_BONUS
    return score


def pick(ranked: List[int], limited: List[bool], top_n: int, places: Optional[Tuple[int, int]] = None) -> List[int]:
    """
    Garde les `top_n` premiers de `ranked` sans dépasser les places (anime, non-anime).

    `limited[i]` est vrai pour un anime. Par défaut : au plus un anime sur cinq.
    Limite souple : s'il manque des titres d'un côté (ex. plateforme qui ne propose que des
    animes), les meilleurs titres écartés complètent la liste. Aucun titre n'est jamais inventé.
    """
    anime_left, others_left = places or (max(1, top_n // ONE_ANIME_EVERY), top_n)
    left = {True: anime_left, False: others_left}
    kept, overflow = [], []
    for index in ranked:
        if len(kept) >= top_n:
            break
        if left[limited[index]] > 0:
            left[limited[index]] -= 1
            kept.append(index)
        else:
            overflow.append(index)
    return kept + overflow[: max(0, top_n - len(kept))]
