"""
watch_providers_service.py — Service de récupération et mise en cache des plateformes de streaming (TMDb Watch Providers)

Permet d'obtenir pour chaque film les plateformes SVOD sur lesquelles il est disponible (ex: Netflix, Amazon Prime Video, Disney+, Apple TV+, etc.) pour un pays donné (défaut : France 'FR').
"""

import os
import json
import urllib.request
from pathlib import Path
from typing import List, Dict, Any, Optional

# Répertoires
ROOT_DIR = Path(__file__).resolve().parent.parent
LOCAL_DATA_DIR = Path(__file__).resolve().parent / "data"
ROOT_DATA_DIR = ROOT_DIR / "data_pipeline" / "data"

TMDB_API_KEY = os.getenv("TMDB_API_KEY", "")
DEFAULT_COUNTRY = "FR"
PROVIDER_NAME_SUFFIXES = (
    " Standard with Ads",
    " with Ads",
    " Amazon Channel",
    " Apple TV Channel",
)


def _normalize_provider_name(name: str) -> str:
    """Retire les variantes de suffixes des noms de plateformes."""
    for suffix in PROVIDER_NAME_SUFFIXES:
        name = name.replace(suffix, "")
    return name


def _provider_matches_query(provider_name: str, query: str) -> bool:
    """Applique les correspondances usuelles entre un nom de plateforme et une requête."""
    if query in provider_name or provider_name in query:
        return True
    aliases = {
        "prime": ("prime", "amazon"),
        "apple": ("apple",),
        "disney": ("disney",),
    }
    return any(
        alias in query and any(candidate in provider_name for candidate in candidates)
        for alias, candidates in aliases.items()
    )


def _read_cache_file(path: Path) -> Optional[Dict[str, Any]]:
    """Contenu d'un cache de plateformes, ou None s'il est absent ou illisible."""
    if not path.exists():
        return None
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


class WatchProvidersService:
    """Service gérant la détection et la mise en cache des plateformes de streaming TMDb."""

    def __init__(self):
        self._cache: Dict[str, Dict[str, List[Dict[str, Any]]]] = {}
        self._load_local_cache()

    def _load_local_cache(self) -> None:
        """Charge le cache local des 142 films depuis le premier fichier JSON lisible."""
        for cache_path in (LOCAL_DATA_DIR / "watch_providers.json", ROOT_DATA_DIR / "watch_providers.json"):
            data = _read_cache_file(cache_path)
            if data is None:
                continue
            for mid_str, providers in data.items():
                self._cache.setdefault(mid_str, {})[DEFAULT_COUNTRY] = providers
            return

    def get_providers_for_movie(self, movie_id: int, country: str = DEFAULT_COUNTRY) -> List[Dict[str, Any]]:
        """
        Retourne la liste des plateformes de streaming pour un film et un pays donnés.
        Consulte le cache mémoire -> cache disque -> appel live TMDb.
        """
        mid_str = str(movie_id)
        country_code = country.upper()

        if mid_str in self._cache and country_code in self._cache[mid_str]:
            return self._cache[mid_str][country_code]

        # Appel live à l'API TMDb Watch Providers
        live_providers = self._fetch_from_tmdb(movie_id, country_code)

        if mid_str not in self._cache:
            self._cache[mid_str] = {}
        self._cache[mid_str][country_code] = live_providers

        return live_providers

    def get_providers_for_movies(self, movie_ids: List[int], country: str = DEFAULT_COUNTRY) -> Dict[int, List[Dict[str, Any]]]:
        """Retourne un dictionnaire {movie_id: [providers]} pour une liste de films."""
        result: Dict[int, List[Dict[str, Any]]] = {}
        for mid in movie_ids:
            result[mid] = self.get_providers_for_movie(mid, country)
        return result

    def movie_matches_provider(self, movie_id: int, provider_query: Optional[str], country: str = DEFAULT_COUNTRY) -> bool:
        """
        Vérifie si un film est disponible sur la plateforme demandée.
        Si provider_query est vide, None ou 'Tous'/'All', retourne True.
        """
        if not provider_query:
            return True
        query = provider_query.strip().lower()
        if query in ("", "tous", "all", "tout"):
            return True

        providers = self.get_providers_for_movie(movie_id, country)
        return any(
            _provider_matches_query(provider.get("name", "").lower(), query)
            for provider in providers
        )

    @staticmethod
    def _clean_providers(raw_providers: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
        """Normalise les fournisseurs et supprime les doublons."""
        clean_providers: List[Dict[str, Any]] = []
        seen_names = set()
        for provider in raw_providers:
            clean_name = _normalize_provider_name(provider.get("provider_name", ""))
            if not clean_name or clean_name in seen_names:
                continue
            seen_names.add(clean_name)
            clean_providers.append({
                "id": provider.get("provider_id", 0),
                "name": clean_name,
                "logo_path": provider.get("logo_path"),
            })
        return clean_providers

    @staticmethod
    def _append_apple_tv_if_missing(
        providers: List[Dict[str, Any]],
        country_data: Dict[str, Any],
    ) -> None:
        """Ajoute Apple TV si TMDb ne le propose que dans buy/rent."""
        if any("apple" in provider["name"].lower() for provider in providers):
            return
        buy_rent = country_data.get("buy", []) + country_data.get("rent", [])
        apple_provider = next(
            (provider for provider in buy_rent if "Apple TV" in provider.get("provider_name", "")),
            None,
        )
        if apple_provider is not None:
            providers.append({
                "id": apple_provider.get("provider_id", 2),
                "name": "Apple TV",
                "logo_path": apple_provider.get(
                    "logo_path",
                    "/qdEGArH3lKfFnAtYXMkSYk5wxuG.png",
                ),
            })

    def _fetch_from_tmdb(self, movie_id: int, country: str) -> List[Dict[str, Any]]:
        """Effectue une requête HTTP sécurisée vers l'endpoint TMDb Watch Providers."""
        if not TMDB_API_KEY:
            return []

        url = f"https://api.themoviedb.org/3/movie/{movie_id}/watch/providers?api_key={TMDB_API_KEY}"
        req = urllib.request.Request(
            url,
            headers={
                "User-Agent": "CineBook-FastAPI/1.0",
                "Accept": "application/json"
            }
        )

        try:
            with urllib.request.urlopen(req, timeout=3.0) as resp:
                data = json.loads(resp.read().decode("utf-8"))

            results = data.get("results", {})
            country_data = results.get(country, {})

            # 1. Priorité au streaming sur abonnement (flatrate)
            raw_providers = list(country_data.get("flatrate", []))
            # 2. Si aucun abonnement, vérifier gratuit (free) ou avec pub (ads)
            if not raw_providers:
                raw_providers = list(country_data.get("free", []) or country_data.get("ads", []))

            clean_providers = self._clean_providers(raw_providers)
            self._append_apple_tv_if_missing(clean_providers, country_data)
            return clean_providers
        except Exception:
            return []


# Instance singleton utilisable dans les routes et services
watch_providers_service = WatchProvidersService()
