"""
watch_providers_service.py — Plateformes de streaming des films (données TMDb Watch Providers)

Pour chaque film, indique les plateformes SVOD où il est disponible (Netflix, Amazon Prime
Video, Disney+, Apple TV+...) pour la France ('FR').

Les données viennent UNIQUEMENT du fichier local watch_providers.json, chargé une fois au
démarrage. Aucun appel à TMDb n'est fait quand un utilisateur consulte l'API : c'est plus
rapide, plus fiable (pas de dépendance à un service externe) et cela respecte les quotas
de TMDb. Les données sont rafraîchies hors ligne, par le pipeline (data_pipeline).
"""

import json
from pathlib import Path
from typing import List, Dict, Any, Optional

# Répertoires
ROOT_DIR = Path(__file__).resolve().parent.parent
LOCAL_DATA_DIR = Path(__file__).resolve().parent / "data"
ROOT_DATA_DIR = ROOT_DIR / "data_pipeline" / "data"

DEFAULT_COUNTRY = "FR"
# Boutiques de location/achat qui ne sont PAS une disponibilité (décision du 18/12/2026) :
# « Apple TV » désigne uniquement l'abonnement Apple TV+ ; Apple TV Store (id TMDb 2)
# n'est jamais affiché comme badge ni retenu par le filtre « Apple TV ».
STORE_ONLY_PROVIDER_IDS = {2}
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
    """Service de lecture des plateformes de streaming, depuis le cache local en mémoire."""

    def __init__(self):
        self._cache: Dict[str, Dict[str, List[Dict[str, Any]]]] = {}
        self._load_local_cache()

    def _load_local_cache(self) -> None:
        """Charge le cache local depuis le premier fichier JSON lisible."""
        for cache_path in (LOCAL_DATA_DIR / "watch_providers.json", ROOT_DATA_DIR / "watch_providers.json"):
            data = _read_cache_file(cache_path)
            if data is None:
                continue
            for mid_str, providers in data.items():
                self._cache.setdefault(mid_str, {})[DEFAULT_COUNTRY] = [
                    p for p in providers if p.get("id") not in STORE_ONLY_PROVIDER_IDS
                ]
            return

    def get_providers_for_movie(self, movie_id: int, country: str = DEFAULT_COUNTRY) -> List[Dict[str, Any]]:
        """
        Retourne la liste des plateformes de streaming pour un film et un pays donnés.
        Lit uniquement le cache local : un film ou un pays inconnu donne une liste vide.
        """
        return self._cache.get(str(movie_id), {}).get(country.upper(), [])

    def get_providers_for_movies(self, movie_ids: List[int], country: str = DEFAULT_COUNTRY) -> Dict[int, List[Dict[str, Any]]]:
        """Retourne un dictionnaire {movie_id: [providers]} pour une liste de films."""
        result: Dict[int, List[Dict[str, Any]]] = {}
        for mid in movie_ids:
            result[mid] = self.get_providers_for_movie(mid, country)
        return result

    def movie_ids_for_provider(self, provider_query: Optional[str], country: str = DEFAULT_COUNTRY) -> Optional[set]:
        """
        Ensemble des identifiants de films disponibles sur la plateforme demandée.
        Retourne None si aucun filtre n'est demandé (vide, 'Tous', 'All'...).
        Même règle de correspondance que movie_matches_provider, mais calculée une seule
        fois pour tout le catalogue : la base peut alors filtrer par SQL (WHERE id IN ...).
        """
        query = (provider_query or "").strip().lower()
        if query in ("", "tous", "all", "tout"):
            return None
        country_code = country.upper()
        return {
            int(mid_str)
            for mid_str, by_country in self._cache.items()
            if any(
                _provider_matches_query(provider.get("name", "").lower(), query)
                for provider in by_country.get(country_code, [])
            )
        }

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


# Instance singleton utilisable dans les routes et services
watch_providers_service = WatchProvidersService()
