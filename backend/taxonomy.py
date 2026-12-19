"""
taxonomy.py — Vocabulaire du catalogue et déduction des ambiances d'un film.

Source unique des genres, des 20 tags d'atmosphère et des 10 mesures de couleur,
utilisée par l'API (import TMDb, vectorisation) et par le pipeline hors ligne.
"""

import re
from typing import Dict, Iterable, List

TMDB_GENRES: List[str] = [
    "Action", "Adventure", "Animation", "Comedy", "Crime",
    "Documentary", "Drama", "Family", "Fantasy", "History",
    "Horror", "Music", "Mystery", "Romance", "Science Fiction",
    "TV Movie", "Thriller", "War", "Western",
]

# TMDb nomme autrement certains genres de séries (« Sci-Fi & Fantasy »...). On les ramène au
# vocabulaire des films pour que genres, filtres et vecteurs de recommandation restent
# communs. Les genres propres aux séries (Reality, Talk, News) sont conservés tels quels.
TV_GENRE_MAP: Dict[str, List[str]] = {
    "Action & Adventure": ["Action", "Adventure"],
    "Sci-Fi & Fantasy": ["Science Fiction", "Fantasy"],
    "War & Politics": ["War"],
    "Kids": ["Family"],
    "Soap": ["Drama"],
}


def normalize_tv_genres(names: Iterable[str]) -> List[str]:
    """Noms de genres de série ramenés au vocabulaire des films, sans doublon, ordre conservé."""
    result: List[str] = []
    for name in names:
        for mapped in TV_GENRE_MAP.get(name, [name]):
            if mapped and mapped not in result:
                result.append(mapped)
    return result


ATMOSPHERE_TAGS: List[str] = [
    "melancholic", "joyful", "tense", "dreamlike", "raw",
    "tender", "nostalgic", "dark", "epic", "intimate",
    "poetic", "surreal", "chaotic", "meditative", "elegant",
    "bleak", "warm", "cold", "kinetic", "disturbing",
]

COLOR_KEYS: List[str] = [
    "warmth", "coolness", "avg_brightness", "avg_saturation",
    "contrast", "colorfulness", "darkness_ratio", "vividness_ratio",
    "teal_ratio", "orange_ratio",
]

# Mots-clés TMDb (ou du synopsis) qui activent chaque tag.
KEYWORD_RULES: Dict[str, List[str]] = {
    "melancholic": ["melancholy", "grief", "sadness", "loss", "death", "depression", "tragedy", "loneliness", "tearjerker"],
    "joyful": ["comedy", "humor", "friendship", "party", "adventure", "celebration", "fun", "uplifting", "satire"],
    "tense": ["thriller", "suspense", "hostage", "kidnapping", "murder", "investigation", "detective", "danger", "paranoia"],
    "dreamlike": ["dream", "surreal", "fantasy", "illusion", "vision", "hallucination", "subconscious", "wonderland"],
    "raw": ["violence", "brutality", "prison", "gritty", "drugs", "blood", "crime", "slum", "harsh", "poverty"],
    "tender": ["love", "romance", "kiss", "affection", "family", "heartwarming", "father daughter", "mother son"],
    "nostalgic": ["nostalgia", "childhood", "retro", "memories", "past", "vintage", "coming of age", "1970s", "1980s", "1960s"],
    "dark": ["noir", "neo-noir", "dark", "night", "underworld", "evil", "gothic", "sinister", "macabre", "dystopia"],
    "epic": ["epic", "space", "war", "galaxy", "journey", "rebellion", "quest", "historical", "monumental", "empire"],
    "intimate": ["dialogue", "chamber drama", "marriage", "couple", "two people", "apartment", "isolation", "confession"],
    "poetic": ["poetic", "nature", "art", "metaphor", "meditation", "philosophy", "cinema", "symbolism"],
    "surreal": ["bizarre", "absurd", "dimension", "time travel", "multiverse", "weird", "reality", "unreal"],
    "chaotic": ["chaos", "frenzy", "madness", "chase", "riot", "panic", "heist gone wrong", "insanity", "mayhem"],
    "meditative": ["slow", "contemplation", "silence", "walking", "solitude", "thinking", "quiet", "minimalist"],
    "elegant": ["aristocracy", "ballet", "classical music", "haute couture", "high society", "refined", "theatre", "art"],
    "bleak": ["bleak", "hopeless", "nihilism", "barren", "grim", "apocalypse", "despair", "ruins", "bleakness"],
    "warm": ["sun", "summer", "cozy", "village", "mediterranean", "countryside", "warmth", "kindness"],
    "cold": ["snow", "winter", "ice", "cyberpunk", "sterile", "laboratory", "spaceship", "frost", "cold war"],
    "kinetic": ["martial arts", "gunfight", "car chase", "speed", "explosion", "superhero", "combat", "action packed"],
    "disturbing": ["nightmare", "psychological", "torment", "serial killer", "obsession", "cannibalism", "cult", "shocking"],
}

# Genre (anglais ou français) -> tags toujours activés.
_GENRE_TAGS = (
    (("horror", "horreur"), ("dark", "tense")),
    (("thriller",), ("tense",)),
    (("action",), ("kinetic",)),
    (("romance",), ("tender",)),
    (("science fiction", "science-fiction"), ("cold",)),
    (("comedy", "comédie"), ("joyful",)),
    (("war", "guerre"), ("epic", "raw")),
)
# Genre -> effet sur le rythme, appliqué dans cet ordre.
_GENRE_PACING = (
    (("action", "adventure"), 0.25),
    (("thriller", "crime"), 0.15),
    (("animation",), 0.10),
    (("drama", "drame"), -0.15),
    (("mystery",), -0.05),
)


def _matches_any(text: str, patterns: Iterable[str]) -> bool:
    return any(re.search(r"\b" + re.escape(pattern) + r"\b", text) for pattern in patterns)


def infer_tag_scores(genres: List[str], text: str, seeds: Iterable[str] = ()) -> Dict[str, int]:
    """Tags actifs (1) ou non (0) à partir des genres, du texte et de tags curés."""
    scores = {tag: 0 for tag in ATMOSPHERE_TAGS}
    for seed in seeds:
        tag = seed.lower().strip()
        if tag in scores:
            scores[tag] = 1
    for tag, patterns in KEYWORD_RULES.items():
        if _matches_any(text, patterns):
            scores[tag] = 1
    for names, tags in _GENRE_TAGS:
        if any(name in genres for name in names):
            scores.update({tag: 1 for tag in tags})
    if sum(scores.values()) < 3:  # au moins trois tags actifs
        scores.update(intimate=1, raw=1)
    return scores


def estimate_pacing(genres: List[str], scores: Dict[str, int], runtime: int) -> float:
    """Rythme de 0.10 (contemplatif) à 0.95 (effréné)."""
    pacing = 0.50
    for names, delta in _GENRE_PACING:
        if any(name in genres for name in names):
            pacing += delta
    if scores.get("meditative") == 1:
        pacing -= 0.15
    if scores.get("kinetic") == 1:
        pacing += 0.15
    if runtime < 95:
        pacing += 0.05
    elif runtime > 150:
        pacing -= 0.10
    return max(0.10, min(0.95, round(pacing, 2)))
