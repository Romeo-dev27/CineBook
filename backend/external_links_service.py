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

Isolation de la route publique (P2-01) : elle ne partage plus les réglages de l'import administrateur.
  - 1 seul essai et un délai court (PUBLIC_TIMEOUT), sans attente entre essais : au pire ~3 s par appel
    (l'import admin garde ses 4 essais et son délai de 10 s) ;
  - disjoncteur global : après CIRCUIT_THRESHOLD échecs de suite (tous titres confondus), plus aucun appel
    pendant CIRCUIT_OPEN_SECONDS ;
  - au plus MAX_CONCURRENT_CALLS appels TMDb simultanés : si la limite est atteinte, on répond « pas de lien »
    tout de suite au lieu d'occuper un thread de plus.
"""

import re
import threading
import time
from typing import Dict, Optional, Tuple

from models import MEDIA_TV
import tmdb_importer
from tmdb_importer import TmdbIntegrationError

IMDB_ID_PATTERN = re.compile(r"^tt\d{7,10}$")
IMDB_TITLE_URL = "https://www.imdb.com/title/{imdb_id}/"

RETRY_AFTER_FAILURE = 60.0

PUBLIC_TIMEOUT = 3.0
PUBLIC_MAX_ATTEMPTS = 1
CIRCUIT_THRESHOLD = 3
CIRCUIT_OPEN_SECONDS = 30.0
MAX_CONCURRENT_CALLS = 4

_cache: Dict[Tuple[str, int], Optional[str]] = {}
_failures: Dict[Tuple[str, int], float] = {}
_lock = threading.Lock()
_slots = threading.BoundedSemaphore(MAX_CONCURRENT_CALLS)
_consecutive_failures = 0
_circuit_open_until = 0.0


def _tmdb_get_json(path: str, params: Optional[dict] = None, not_found: str = "Titre introuvable sur TMDb."):
    """Appel TMDb avec les réglages courts de la route publique (indépendants de ceux de l'import admin)."""
    return tmdb_importer._tmdb_get_json(
        path, params, not_found, timeout=PUBLIC_TIMEOUT, max_attempts=PUBLIC_MAX_ATTEMPTS
    )


def _record_outcome(ok: bool) -> None:
    """Met à jour le disjoncteur global. À appeler avec _lock tenu."""
    global _consecutive_failures, _circuit_open_until
    if ok:
        _consecutive_failures = 0
        return
    _consecutive_failures += 1
    if _consecutive_failures >= CIRCUIT_THRESHOLD:
        _circuit_open_until = time.monotonic() + CIRCUIT_OPEN_SECONDS
        _consecutive_failures = 0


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
        if time.monotonic() < _circuit_open_until:
            return None
    if not _slots.acquire(blocking=False):
        return None
    try:
        data = _tmdb_get_json(f"/{kind}/{int(tmdb_id)}/external_ids", not_found="Titre introuvable sur TMDb.")
    except TmdbIntegrationError as exc:
        with _lock:
            if exc.status_code == 404:
                _cache[key] = None
                _record_outcome(True)  # TMDb a répondu : le service fonctionne
            else:
                _failures[key] = time.monotonic()
                _record_outcome(False)
        return None
    finally:
        _slots.release()
    imdb_id = valid_imdb_id(data.get("imdb_id") if isinstance(data, dict) else None)
    with _lock:
        _cache[key] = imdb_id
        _failures.pop(key, None)
        _record_outcome(True)
    return imdb_id


def clear_cache() -> None:
    global _consecutive_failures, _circuit_open_until
    with _lock:
        _consecutive_failures = 0
        _circuit_open_until = 0.0
        _cache.clear()
        _failures.clear()
