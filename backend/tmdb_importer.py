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
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
from PIL import Image

from color_analysis import THUMBNAIL_SIZE, palette_metrics
from taxonomy import COLOR_KEYS, estimate_pacing, infer_tag_scores, normalize_tv_genres

TMDB_BASE_URL = "https://api.themoviedb.org/3"
TMDB_IMAGE_BASE_URL = "https://image.tmdb.org/t/p"
REQUEST_TIMEOUT = 10.0
# Limites TMDb : en cas de « 429 » (trop de requêtes) ou d'erreur serveur passagère (5xx),
# on réessaie un petit nombre de fois en respectant l'attente demandée, sans jamais boucler.
MAX_ATTEMPTS = 4
MAX_RETRY_WAIT = 30.0

# Seuls formats servis par TMDb : les autres décodeurs de Pillow ne sont jamais sollicités.
_IMAGE_FORMATS = ("JPEG", "PNG", "WEBP")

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


def _retry_wait(exc: urllib.error.HTTPError, attempt: int) -> float:
    """Attente avant un nouvel essai : l'en-tête Retry-After de TMDb, sinon 1 s, 2 s, 4 s..."""
    try:
        wait = float(exc.headers.get("Retry-After", "")) if exc.headers else 0.0
    except (TypeError, ValueError):
        wait = 0.0
    return min(MAX_RETRY_WAIT, wait if wait > 0 else float(2 ** attempt))


def _tmdb_get_json(
    path: str,
    params: Optional[Dict[str, Any]] = None,
    not_found: str = "Film introuvable sur TMDb.",
    *,
    timeout: Optional[float] = None,
    max_attempts: Optional[int] = None,
) -> Dict[str, Any]:
    """
    Appel GET JSON vers TMDb. Sans paramètres facultatifs, comportement inchangé (import admin) :
    REQUEST_TIMEOUT et MAX_ATTEMPTS. Les routes publiques passent des valeurs plus courtes (voir external_links_service).
    """
    timeout = REQUEST_TIMEOUT if timeout is None else timeout
    attempts = MAX_ATTEMPTS if max_attempts is None else max(1, max_attempts)
    api_key = _get_api_key()
    query_params = {"api_key": api_key}
    if params:
        query_params.update({k: v for k, v in params.items() if v is not None})
    url = f"{TMDB_BASE_URL}{path}?{urllib.parse.urlencode(query_params)}"
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "CineBook-FastAPI/1.0", "Accept": "application/json"},
    )
    for attempt in range(attempts):
        last_attempt = attempt == attempts - 1
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            if exc.code == 404:
                raise TmdbIntegrationError(not_found, status_code=404) from exc
            if exc.code == 401:
                raise TmdbIntegrationError("Clé API TMDb invalide ou expirée.", status_code=503) from exc
            if (exc.code == 429 or exc.code >= 500) and not last_attempt:
                time.sleep(_retry_wait(exc, attempt))
                continue
            if exc.code == 429:
                raise TmdbIntegrationError("Limite de requêtes TMDb atteinte, réessayez plus tard.", status_code=429) from exc
            raise TmdbIntegrationError(f"Erreur TMDb ({exc.code}).", status_code=502) from exc
        except Exception as exc:
            # Le détail brut peut contenir l'URL complète (donc la clé API) : on ne le renvoie jamais au client.
            logger.warning("Appel TMDb impossible (%s)", type(exc).__name__)
            if not last_attempt and isinstance(exc, (OSError, http.client.HTTPException)):
                time.sleep(min(MAX_RETRY_WAIT, float(2 ** attempt)))
                continue
            raise TmdbIntegrationError("Impossible de joindre TMDb.", status_code=502) from exc
    raise TmdbIntegrationError("Impossible de joindre TMDb.", status_code=502)  # pragma: no cover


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


def search_tmdb_tv(query: str, year: Optional[int] = None) -> List[Dict[str, Any]]:
    """Recherche de séries TMDb, au même format que search_tmdb_movies (year = année de première diffusion)."""
    params: Dict[str, Any] = {
        "query": query.strip(),
        "language": "en-US",
        "include_adult": "false",
    }
    if year:
        params["first_air_date_year"] = year

    data = _tmdb_get_json("/search/tv", params, not_found="Série introuvable sur TMDb.")
    results = []
    for item in data.get("results", [])[:15]:
        first_air = item.get("first_air_date") or ""
        try:
            parsed_year = int(first_air[:4]) if len(first_air) >= 4 else 0
        except ValueError:
            parsed_year = 0
        results.append(
            {
                "tmdb_id": int(item["id"]),
                "title": item.get("name") or item.get("original_name") or "Sans titre",
                "original_title": item.get("original_name"),
                "year": parsed_year,
                "overview": item.get("overview") or "",
                "poster_path": item.get("poster_path"),
                "backdrop_path": item.get("backdrop_path"),
                "vote_average": float(item.get("vote_average") or 0.0),
                "vote_count": int(item.get("vote_count") or 0),
            }
        )
    return results


def fetch_tmdb_tv_details(tmdb_id: int) -> Dict[str, Any]:
    return _tmdb_get_json(
        f"/tv/{tmdb_id}",
        {
            "language": "en-US",
            "append_to_response": "keywords,images",
            "include_image_language": "en,null",
        },
        not_found="Série introuvable sur TMDb.",
    )


def discover_tmdb_tv(params: Dict[str, Any], page: int) -> Dict[str, Any]:
    """Une page (20 séries) de /discover/tv ; TMDb n'en sert jamais plus de 500 par requête."""
    query = {"language": "en-US", "include_adult": "false", "page": page}
    query.update(params)
    return _tmdb_get_json("/discover/tv", query, not_found="Page TMDb introuvable.")


def discover_tmdb_movies(params: Dict[str, Any], page: int) -> Dict[str, Any]:
    """Une page (20 films) de /discover/movie ; mêmes limites que discover_tmdb_tv."""
    query = {"language": "en-US", "include_adult": "false", "include_video": "false", "page": page}
    query.update(params)
    return _tmdb_get_json("/discover/movie", query, not_found="Page TMDb introuvable.")


def extract_palette_from_backdrop_bytes(img_bytes: bytes) -> Optional[Dict[str, float]]:
    """Calcule les 10 mesures de couleur d'une image, ou None si elle est illisible."""
    try:
        with Image.open(io.BytesIO(img_bytes), formats=_IMAGE_FORMATS) as img:
            pixels = np.array(img.convert("RGB").resize(THUMBNAIL_SIZE, Image.LANCZOS))
    except (OSError, ValueError, SyntaxError, Image.DecompressionBombError) as exc:
        logger.warning("Image TMDb illisible (%s)", type(exc).__name__)
        return None

    return palette_metrics(pixels)


def _download_palette(file_path: str) -> Optional[Dict[str, float]]:
    """Télécharge une image TMDb et la mesure ; None si elle est inaccessible ou illisible."""
    url = f"{TMDB_IMAGE_BASE_URL}/w780{file_path}"
    req = urllib.request.Request(url, headers={"User-Agent": "CineBook-FastAPI/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
            return extract_palette_from_backdrop_bytes(resp.read())
    except (OSError, http.client.HTTPException) as exc:
        logger.warning("Image TMDb inaccessible (%s)", type(exc).__name__)
        return None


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

    palettes = (_download_palette(file_path) for file_path in paths)
    extracted: List[Dict[str, float]] = [palette for palette in palettes if palette]

    if not extracted:
        logger.warning("Film TMDb %s : aucune palette extraite", movie_data.get("id"))
        return None

    return {
        k: round(sum(p[k] for p in extracted) / len(extracted), 4)
        for k in COLOR_KEYS
    }


def infer_atmosphere_and_pacing(movie_data: Dict[str, Any]) -> Tuple[List[str], float]:
    """Tags d'ambiance et rythme déduits des genres, mots-clés et synopsis TMDb."""
    genre_names = [g["name"] for g in movie_data.get("genres", []) if g.get("name")]
    if "number_of_seasons" in movie_data:  # réponse /tv : genres de séries -> vocabulaire des films
        genre_names = normalize_tv_genres(genre_names)
    genres = [name.lower() for name in genre_names]
    keywords = [
        k["name"].lower()
        for k in (movie_data.get("keywords") or {}).get("keywords", (movie_data.get("keywords") or {}).get("results", []))
        if k.get("name")
    ]
    overview = (movie_data.get("overview") or "").lower()

    scores = infer_tag_scores(genres, " ".join(genres + keywords + [overview]))
    # Film : durée du film. Série : durée typique d'un épisode (45 min par défaut).
    episode_runtimes = movie_data.get("episode_run_time") or []
    runtime = movie_data.get("runtime") or (episode_runtimes[0] if episode_runtimes else 0)
    if not runtime:
        runtime = 45 if "number_of_seasons" in movie_data else 110
    pacing = estimate_pacing(genres, scores, runtime)
    return [tag for tag, active in scores.items() if active], pacing
