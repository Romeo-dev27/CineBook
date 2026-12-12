"""
tmdb_importer.py — Intégration TMDb pour la recherche et l'importation de films côté Admin

Réutilise la logique de data_pipeline (recherche TMDb, enrichissement sémantique
des tags d'atmosphère, analyse HSV de la palette de couleurs et vectorisation)
sans dépendre d'effets de bord à l'importation.
"""

import http.client
import io
import json
import logging
import os
import re
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
from PIL import Image

from movie_utils import ATMOSPHERE_TAGS, COLOR_KEYS

TMDB_BASE_URL = "https://api.themoviedb.org/3"
TMDB_IMAGE_BASE_URL = "https://image.tmdb.org/t/p"
REQUEST_TIMEOUT = 10.0

# Seuls formats servis par TMDb : les autres décodeurs de Pillow ne sont jamais sollicités.
_IMAGE_FORMATS = ("JPEG", "PNG", "WEBP")

_KEYWORD_RULES: Dict[str, List[str]] = {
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


logger = logging.getLogger("cinebook.tmdb")


class TmdbIntegrationError(Exception):
    def __init__(self, message: str, status_code: int = 502):
        super().__init__(message)
        self.message = message
        self.status_code = status_code


def _get_api_key() -> str:
    api_key = os.getenv("TMDB_API_KEY", "").strip()
    if not api_key:
        raise TmdbIntegrationError(
            "Clé TMDB_API_KEY non configurée sur le serveur.", status_code=503
        )
    return api_key


def _tmdb_get_json(path: str, params: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    api_key = _get_api_key()
    query_params = {"api_key": api_key}
    if params:
        query_params.update({k: v for k, v in params.items() if v is not None})
    url = f"{TMDB_BASE_URL}{path}?{urllib.parse.urlencode(query_params)}"
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "CineBook-FastAPI/1.0", "Accept": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            raise TmdbIntegrationError("Film introuvable sur TMDb.", status_code=404) from exc
        if exc.code == 401:
            raise TmdbIntegrationError("Clé API TMDb invalide ou expirée.", status_code=503) from exc
        raise TmdbIntegrationError(f"Erreur TMDb ({exc.code}).", status_code=502) from exc
    except Exception as exc:
        # Le détail brut peut contenir l'URL complète (donc la clé API) : on ne le renvoie jamais au client.
        logger.warning("Appel TMDb impossible (%s)", type(exc).__name__)
        raise TmdbIntegrationError("Impossible de joindre TMDb.", status_code=502) from exc


def search_tmdb_movies(query: str, year: Optional[int] = None) -> List[Dict[str, Any]]:
    params: Dict[str, Any] = {
        "query": query.strip(),
        "language": "en-US",
        "include_adult": "false",
    }
    if year:
        params["year"] = year

    data = _tmdb_get_json("/search/movie", params)
    results = []
    for item in data.get("results", [])[:15]:
        rel = item.get("release_date") or ""
        try:
            parsed_year = int(rel[:4]) if len(rel) >= 4 else 0
        except ValueError:
            parsed_year = 0
        results.append(
            {
                "tmdb_id": int(item["id"]),
                "title": item.get("title") or item.get("original_title") or "Sans titre",
                "original_title": item.get("original_title"),
                "year": parsed_year,
                "overview": item.get("overview") or "",
                "poster_path": item.get("poster_path"),
                "backdrop_path": item.get("backdrop_path"),
                "vote_average": float(item.get("vote_average") or 0.0),
                "vote_count": int(item.get("vote_count") or 0),
            }
        )
    return results


def fetch_tmdb_movie_details(tmdb_id: int) -> Dict[str, Any]:
    return _tmdb_get_json(
        f"/movie/{tmdb_id}",
        {
            "language": "en-US",
            "append_to_response": "keywords,credits,images",
            "include_image_language": "en,null",
        },
    )


def _rgb_to_hsv(rgb: np.ndarray) -> np.ndarray:
    r, g, b = rgb[..., 0] / 255.0, rgb[..., 1] / 255.0, rgb[..., 2] / 255.0
    cmax = np.maximum(np.maximum(r, g), b)
    cmin = np.minimum(np.minimum(r, g), b)
    delta = cmax - cmin

    v = cmax
    s = np.where(cmax == 0, 0.0, delta / cmax)
    h = np.zeros_like(r)
    mask_r = (cmax == r) & (delta != 0)
    mask_g = (cmax == g) & (delta != 0)
    mask_b = (cmax == b) & (delta != 0)

    h[mask_r] = ((g[mask_r] - b[mask_r]) / delta[mask_r]) % 6
    h[mask_g] = (b[mask_g] - r[mask_g]) / delta[mask_g] + 2
    h[mask_b] = (r[mask_b] - g[mask_b]) / delta[mask_b] + 4
    h = h / 6.0
    return np.stack([h, s, v], axis=-1)


def extract_palette_from_backdrop_bytes(img_bytes: bytes) -> Optional[Dict[str, float]]:
    """Calcule les 10 mesures de couleur d'une image, ou None si elle est illisible."""
    try:
        with Image.open(io.BytesIO(img_bytes), formats=_IMAGE_FORMATS) as img:
            pixels = np.array(img.convert("RGB").resize((200, 112), Image.LANCZOS))
    except (OSError, ValueError, SyntaxError, Image.DecompressionBombError) as exc:
        logger.warning("Image TMDb illisible (%s)", type(exc).__name__)
        return None

    hsv = _rgb_to_hsv(pixels)
    h = hsv[..., 0].flatten()
    s = hsv[..., 1].flatten()
    v = hsv[..., 2].flatten()

    saturated = s > 0.15
    warm_mask = saturated & ((h < 0.19) | (h > 0.92))
    cool_mask = saturated & (h > 0.40) & (h < 0.75)
    teal_mask = saturated & (h > 0.46) & (h < 0.58)
    orange_mask = (s > 0.40) & (h > 0.04) & (h < 0.12)

    return {
        "warmth": round(float(warm_mask.mean()), 4),
        "coolness": round(float(cool_mask.mean()), 4),
        "avg_brightness": round(float(v.mean()), 4),
        "avg_saturation": round(float(s.mean()), 4),
        "contrast": round(float(v.std()), 4),
        "colorfulness": round(float(s.std()), 4),
        "darkness_ratio": round(float((v < 0.35).mean()), 4),
        "vividness_ratio": round(float((s > 0.65).mean()), 4),
        "teal_ratio": round(float(teal_mask.mean()), 4),
        "orange_ratio": round(float(orange_mask.mean()), 4),
    }


def extract_movie_palette(movie_data: Dict[str, Any]) -> Optional[Dict[str, float]]:
    """
    Palette moyenne des deux meilleures images du film.

    Retourne None si aucune image n'est exploitable : le film est alors enregistré
    sans palette, plutôt qu'avec des couleurs neutres inventées.
    """
    backdrops = movie_data.get("images", {}).get("backdrops", [])
    paths: List[str] = []
    if backdrops:
        sorted_b = sorted(backdrops, key=lambda b: b.get("vote_count", 0), reverse=True)
        paths = [b["file_path"] for b in sorted_b[:2] if b.get("file_path")]
    if not paths and movie_data.get("backdrop_path"):
        paths = [movie_data["backdrop_path"]]

    extracted: List[Dict[str, float]] = []
    for file_path in paths:
        url = f"{TMDB_IMAGE_BASE_URL}/w780{file_path}"
        req = urllib.request.Request(url, headers={"User-Agent": "CineBook-FastAPI/1.0"})
        try:
            with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
                palette = extract_palette_from_backdrop_bytes(resp.read())
                if palette:
                    extracted.append(palette)
        except (OSError, http.client.HTTPException) as exc:
            logger.warning("Image TMDb inaccessible (%s)", type(exc).__name__)

    if not extracted:
        logger.warning("Film TMDb %s : aucune palette extraite", movie_data.get("id"))
        return None

    return {
        k: round(sum(p[k] for p in extracted) / len(extracted), 4)
        for k in COLOR_KEYS
    }


def infer_atmosphere_and_pacing(movie_data: Dict[str, Any]) -> Tuple[List[str], float]:
    genres = [g["name"].lower() for g in movie_data.get("genres", []) if g.get("name")]
    keywords = [
        k["name"].lower()
        for k in movie_data.get("keywords", {}).get("keywords", [])
        if k.get("name")
    ]
    overview = (movie_data.get("overview") or "").lower()
    runtime = movie_data.get("runtime") or 110
    full_text = " ".join(genres + keywords + [overview])

    scores = {tag: 0 for tag in ATMOSPHERE_TAGS}
    for tag, patterns in _KEYWORD_RULES.items():
        for pat in patterns:
            if re.search(r"\b" + re.escape(pat) + r"\b", full_text):
                scores[tag] = 1
                break

    if "horror" in genres:
        scores["dark"] = 1
        scores["tense"] = 1
    if "thriller" in genres:
        scores["tense"] = 1
    if "action" in genres:
        scores["kinetic"] = 1
    if "romance" in genres:
        scores["tender"] = 1
    if "science fiction" in genres:
        scores["cold"] = 1
    if "comedy" in genres:
        scores["joyful"] = 1
    if "war" in genres:
        scores["epic"] = 1
        scores["raw"] = 1

    if sum(scores.values()) < 3:
        scores["intimate"] = 1
        scores["raw"] = 1

    pacing = 0.50
    if "action" in genres or "adventure" in genres:
        pacing += 0.25
    if "thriller" in genres or "crime" in genres:
        pacing += 0.15
    if "animation" in genres:
        pacing += 0.10
    if "drama" in genres:
        pacing -= 0.15
    if "mystery" in genres:
        pacing -= 0.05
    if scores.get("meditative") == 1:
        pacing -= 0.15
    if scores.get("kinetic") == 1:
        pacing += 0.15

    if runtime < 95:
        pacing += 0.05
    elif runtime > 150:
        pacing -= 0.10

    pacing = max(0.10, min(0.95, round(pacing, 2)))
    tags = [tag for tag, val in scores.items() if val == 1]
    return tags, pacing
