"""
tmdb_client.py — Client TMDb minimal et sûr pour la collecte hors ligne.

Sécurité de la clé :
  - elle est lue UNIQUEMENT dans la variable d'environnement TMDB_API_KEY ;
  - elle n'est jamais écrite dans un fichier, un log, un message d'erreur ou le cache ;
  - les erreurs ne contiennent que le chemin de l'API (ex. /discover/movie) et le
    code HTTP, jamais l'URL complète (qui contiendrait la clé).

Le client accepte une « session » injectable : les tests passent une fausse session
et n'appellent donc jamais le vrai TMDb.
"""

import os
import time
from typing import Any, Dict, Optional

from .settings import MAX_RETRIES, REQUEST_DELAY_SECONDS, REQUEST_TIMEOUT_SECONDS

TMDB_BASE_URL = "https://api.themoviedb.org/3"


def _default_session() -> Any:
    """`requests` n'est importé qu'ici : les tests et le CI n'en ont pas besoin."""
    import requests
    return requests.Session()


class TmdbError(Exception):
    """Erreur TMDb. Le message ne contient jamais la clé ni l'URL complète."""


class TmdbNotFound(TmdbError):
    """Film ou ressource introuvable (404) : à noter, mais pas de quoi arrêter la collecte."""


def read_api_key() -> str:
    key = os.environ.get("TMDB_API_KEY", "").strip()
    if not key:
        raise TmdbError(
            "TMDB_API_KEY absente de l'environnement. Définis-la dans ton terminal "
            "(sans l'afficher) ou dans le fichier .env local, puis relance."
        )
    return key


class TmdbClient:
    def __init__(self, api_key: str, session: Optional[Any] = None, delay: float = REQUEST_DELAY_SECONDS):
        self._session = session or _default_session()
        self._delay = delay
        self._headers = {"Accept": "application/json", "User-Agent": "cinebook-catalog-builder/1.0"}
        self._params: Dict[str, Any] = {}
        # Jeton v4 (long, commence par « eyJ ») → en-tête ; clé v3 (32 car.) → paramètre.
        if api_key.startswith("eyJ"):
            self._headers["Authorization"] = f"Bearer {api_key}"
        else:
            self._params["api_key"] = api_key
        self.request_count = 0
        self.retry_count = 0          # nouvelles tentatives (429, 5xx, réseau)
        self.status_counts: Dict[str, int] = {}   # codes non-200 rencontrés (ex. {"429": 3})

    @classmethod
    def from_environment(cls) -> "TmdbClient":
        return cls(read_api_key())

    def get(self, path: str, params: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        query = {**self._params, **(params or {})}
        for attempt in range(1, MAX_RETRIES + 1):
            time.sleep(self._delay)
            self.request_count += 1
            try:
                response = self._session.get(
                    f"{TMDB_BASE_URL}{path}", params=query, headers=self._headers,
                    timeout=REQUEST_TIMEOUT_SECONDS,
                )
            except Exception as exc:   # erreur réseau quelle qu'elle soit (requests, délai dépassé…)
                # On n'inclut PAS str(exc) : il peut contenir l'URL complète avec la clé.
                self.status_counts["réseau"] = self.status_counts.get("réseau", 0) + 1
                if attempt == MAX_RETRIES:
                    raise TmdbError(f"Réseau indisponible pour {path} ({type(exc).__name__})") from None
                self.retry_count += 1
                time.sleep(2 ** attempt)
                continue
            status = response.status_code
            if status == 200:
                return response.json()
            self.status_counts[str(status)] = self.status_counts.get(str(status), 0) + 1
            if status == 429 or status >= 500:
                if attempt == MAX_RETRIES:
                    raise TmdbError(f"TMDb a répondu {status} pour {path} après {MAX_RETRIES} essais")
                self.retry_count += 1
                time.sleep(float(response.headers.get("Retry-After", 2 ** attempt)))
                continue
            if status == 401:
                raise TmdbError("TMDb refuse la clé (401). Vérifie TMDB_API_KEY.")
            if status == 404:
                raise TmdbNotFound(f"Introuvable sur TMDb (404) : {path}")
            raise TmdbError(f"TMDb a répondu {status} pour {path}")
        raise TmdbError(f"Échec inattendu pour {path}")  # pragma: no cover
