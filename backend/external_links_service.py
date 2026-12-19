"""
external_links_service.py — Identifiant IMDb d'un film ou d'une série (lien « Critiques sur IMDb »)

CineBook ne stocke pas l'identifiant IMDb : la base n'est pas modifiée. Il est demandé à TMDb
(« external_ids ») la première fois qu'une fiche le réclame, puis gardé en mémoire.

Règles de fiabilité :
  - l'identifiant doit avoir la forme IMDb exacte (« tt » suivi de 7 à 10 chiffres), sinon il est ignoré ;
  - l'URL est construite uniquement à partir d'un identifiant validé : https://www.imdb.com/title/<id>/ ;
  - TMDb injoignable, clé absente, titre inconnu : on répond « pas de lien » (jamais d'erreur, jamais de lien inventé) ;
  - seuls les résultats définitifs (identifiant trouvé, ou TMDb confirme qu'il n'y en a pas) sont mémorisés :
    une panne passagère ne bloque donc pas le lien ;
  - après une panne, le titre n'est pas redemandé à TMDb pendant RETRY_AFTER_FAILURE secondes :
    des visites répétées ne multiplient pas les appels vers un service en difficulté.
"""

import re
import threading
import time
from typing import Dict, Optional, Tuple

from models import MEDIA_TV
from tmdb_importer import TmdbIntegrationError, _tmdb_get_json

IMDB_ID_PATTERN = re.compile(r"^tt\d{7,10}$")
IMDB_TITLE_URL = "https://www.imdb.com/title/{imdb_id}/"

RETRY_AFTER_FAILURE = 60.0

_cache: Dict[Tuple[str, int], Optional[str]] = {}
_failures: Dict[Tuple[str, int], float] = {}
_lock = threading.Lock()


def valid_imdb_id(value: object) -> Optional[str]:
    """L'identifiant IMDb s'il a la forme exacte attendue, sinon None."""
    if isinstance(value, str) and IMDB_ID_PATTERN.match(value.strip()):
        return value.strip()
    return None


def imdb_url(imdb_id: Optional[str]) -> Optional[str]:
    """URL de la fiche exacte du titre, ou None sans identifiant valide."""
    valid = valid_imdb_id(imdb_id)
    return IMDB_TITLE_URL.format(imdb_id=valid) if valid else None


def get_imdb_id(media_type: str, tmdb_id: int) -> Optional[str]:
    """Identifiant IMDb d'un titre (film ou série), ou None s'il est absent ou introuvable pour l'instant."""
    kind = "tv" if media_type == MEDIA_TV else "movie"
    key = (kind, int(tmdb_id))
    with _lock:
        if key in _cache:
            return _cache[key]
        failed_at = _failures.get(key)
        if failed_at is not None and time.monotonic() - failed_at < RETRY_AFTER_FAILURE:
            return None
    try:
        data = _tmdb_get_json(f"/{kind}/{int(tmdb_id)}/external_ids", not_found="Titre introuvable sur TMDb.")
    except TmdbIntegrationError as exc:
        with _lock:
            if exc.status_code == 404:
                _cache[key] = None
            else:
                _failures[key] = time.monotonic()
        return None
    imdb_id = valid_imdb_id(data.get("imdb_id") if isinstance(data, dict) else None)
    with _lock:
        _cache[key] = imdb_id
        _failures.pop(key, None)
    return imdb_id


def clear_cache() -> None:
    with _lock:
        _cache.clear()
        _failures.clear()
