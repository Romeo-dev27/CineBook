"""
watch_providers_service.py — Plateformes de streaming des films et des séries (données TMDb Watch Providers)

Pour chaque titre, indique où le regarder (Netflix, Amazon Prime Video, Disney+, Crunchyroll...) dans un
pays donné. Les données de disponibilité fournies par TMDb viennent de JustWatch : leur source doit être
mentionnée dans l'interface (voir docs/WATCH_PROVIDERS.md).

Les données viennent UNIQUEMENT de fichiers locaux, chargés une fois au démarrage. Aucun appel à TMDb
n'est fait quand un utilisateur consulte l'API : c'est plus rapide, plus fiable (pas de dépendance à un
service externe) et cela respecte les quotas de TMDb. Les fichiers sont rafraîchis hors ligne :

  - watch_providers.json                    films, France uniquement, liste à plat (format historique, inchangé) ;
  - watch_providers_movies_by_country.json  films, autres pays (ex. DZ), même format que le fichier séries ;
  - watch_providers_tv.json                 séries, par pays (FR, DZ), clés « tv:<identifiant TMDb> ».

Format des deux derniers fichiers :
  { "_meta": {...}, "tv:1396": { "DZ": { "flatrate": [{id, name, logo_path}], "free": [], "ads": [],
                                          "rent": [], "buy": [] }, "FR": {...} } }

Les clés distinguent films et séries : un film et une série peuvent avoir le même numéro TMDb (ex. 1396),
jamais la même clé (« tv:1396 » contre « 1396 » / « movie:1396 »).
Un pays absent des données n'est PAS une preuve d'indisponibilité : c'est une absence de données.
"""

import json
from pathlib import Path
from urllib.parse import urlsplit
from typing import Any, Dict, List, Optional, Set, Tuple

from models import MEDIA_MOVIE, MEDIA_TV, TV_ID_OFFSET

# Répertoires
ROOT_DIR = Path(__file__).resolve().parent.parent
LOCAL_DATA_DIR = Path(__file__).resolve().parent / "data"
ROOT_DATA_DIR = ROOT_DIR / "data_pipeline" / "data"

SUPPORTED_COUNTRIES = ("DZ", "FR")
# Pays utilisé quand le client n'en précise pas (appels existants) : le comportement historique (France).
# L'application Flutter, elle, envoie toujours le pays choisi par l'utilisateur (Algérie par défaut).
DEFAULT_COUNTRY = "FR"

TV_FILE_NAME = "watch_providers_tv.json"
MOVIE_COUNTRY_FILE_NAME = "watch_providers_movies_by_country.json"

# Types d'offres TMDb → libellé affiché. Abonnement et gratuit sont des « badges » ; location et achat
# sont conservés séparés et ne sont montrés que sur la fiche détaillée.
KIND_ACCESS = {
    "flatrate": "abonnement",
    "free": "gratuit",
    "ads": "gratuit avec pub",
    "rent": "location",
    "buy": "achat",
}
BADGE_KINDS = ("flatrate", "free", "ads")
STORE_KINDS = ("rent", "buy")

# Boutiques de location/achat qui ne sont PAS une disponibilité en abonnement (décision du 18/12/2026) :
# « Apple TV » désigne uniquement l'abonnement Apple TV+ ; Apple TV Store (id TMDb 2)
# n'est jamais affiché comme badge ni retenu par le filtre « Apple TV ».
STORE_ONLY_PROVIDER_IDS = {2}
PROVIDER_NAME_SUFFIXES = (
    " Standard with Ads",
    " with Ads",
    " Amazon Channel",
    " Apple TV Channel",
)


def normalize_country(country: Optional[str]) -> str:
    """Code pays validé (DZ ou FR). Absent : pays par défaut. Lève ValueError si le pays n'est pas pris en charge."""
    code = (country or DEFAULT_COUNTRY).strip().upper()
    if code not in SUPPORTED_COUNTRIES:
        raise ValueError(f"Pays non pris en charge : {country}. Options : {', '.join(SUPPORTED_COUNTRIES)}.")
    return code


def title_key(media_type: str, tmdb_id: int) -> str:
    """Clé de recherche d'un titre : « tv:1396 » pour une série, « movie:603 » pour un film."""
    return f"{MEDIA_TV if media_type == MEDIA_TV else MEDIA_MOVIE}:{int(tmdb_id)}"


def decode_internal_id(movie_id: int) -> Tuple[str, int]:
    """(type, identifiant TMDb) d'un identifiant interne : TV_ID_OFFSET + id TMDb pour une série, id TMDb pour un film."""
    if movie_id >= TV_ID_OFFSET:
        return MEDIA_TV, movie_id - TV_ID_OFFSET
    return MEDIA_MOVIE, movie_id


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


def _safe_https_url(value: Any) -> Optional[str]:
    """Lien fourni par les données, gardé seulement s'il est en https avec un hôte ; sinon None (jamais corrigé ni inventé)."""
    if not isinstance(value, str):
        return None
    parsed = urlsplit(value.strip())
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password:
        return None
    return value.strip()


def _provider_entry(p: Dict[str, Any], kind: str) -> Dict[str, Any]:
    entry: Dict[str, Any] = {"id": p["id"], "name": p["name"], "logo_path": p.get("logo_path"), "access": KIND_ACCESS[kind]}
    url = _safe_https_url(p.get("url"))
    if url:
        entry["url"] = url
    return entry


def _offers_to_providers(kinds: Dict[str, List[Dict[str, Any]]], include_stores: bool) -> List[Dict[str, Any]]:
    """Offres d'un pays (par type TMDb) → liste de plateformes {id, name, logo_path, access}, sans doublon de nom."""
    out: List[Dict[str, Any]] = []
    seen_badge: Set[str] = set()
    for kind in BADGE_KINDS:
        for p in kinds.get(kind) or []:
            if p.get("id") in STORE_ONLY_PROVIDER_IDS or p.get("name") in seen_badge:
                continue
            seen_badge.add(p["name"])
            out.append(_provider_entry(p, kind))
    if include_stores:
        for kind in STORE_KINDS:
            seen_store: Set[str] = set()
            for p in kinds.get(kind) or []:
                if p.get("name") in seen_store:
                    continue
                seen_store.add(p["name"])
                out.append(_provider_entry(p, kind))
    return out


class WatchProvidersService:
    """Service de lecture des plateformes de streaming, depuis les caches locaux en mémoire."""

    def __init__(self):
        # Films, France : format historique (clé = identifiant TMDb du film, valeur = liste à plat).
        self._cache: Dict[str, Dict[str, List[Dict[str, Any]]]] = {}
        # Séries (et films hors France) : clé « tv:<id> » / « movie:<id> » → pays → type d'offre → plateformes.
        self._by_country: Dict[str, Dict[str, Dict[str, List[Dict[str, Any]]]]] = {}
        self._load_local_cache()
        self._load_country_files()

    def _load_local_cache(self) -> None:
        """Charge le cache local des films depuis le premier fichier JSON lisible."""
        for cache_path in (LOCAL_DATA_DIR / "watch_providers.json", ROOT_DATA_DIR / "watch_providers.json"):
            data = _read_cache_file(cache_path)
            if data is None:
                continue
            for mid_str, providers in data.items():
                self._cache.setdefault(mid_str, {})[DEFAULT_COUNTRY] = [
                    p for p in providers if p.get("id") not in STORE_ONLY_PROVIDER_IDS
                ]
            return

    def _load_country_files(self) -> None:
        """Charge les fichiers par pays (séries, films hors France). Un fichier absent ou illisible est ignoré."""
        for file_name in (TV_FILE_NAME, MOVIE_COUNTRY_FILE_NAME):
            data = _read_cache_file(LOCAL_DATA_DIR / file_name)
            if not isinstance(data, dict):
                continue
            for key, by_country in data.items():
                if key.startswith("_") or not isinstance(by_country, dict):
                    continue  # « _meta » : informations sur le fichier, pas un titre
                self._by_country[key] = {
                    country.upper(): kinds for country, kinds in by_country.items() if isinstance(kinds, dict)
                }

    # ── Lecture ───────────────────────────────────────────────────────────────

    def get_providers_for_title(
        self,
        media_type: str,
        tmdb_id: int,
        country: str = DEFAULT_COUNTRY,
        include_stores: bool = False,
    ) -> List[Dict[str, Any]]:
        """
        Plateformes d'un titre dans un pays. Lit uniquement les caches locaux : un titre, un pays ou un type
        d'offre inconnu donne une liste vide (absence de données, jamais une disponibilité inventée).

        include_stores : ajoute la location et l'achat (fiche détaillée) ; sinon abonnement et gratuit (badges).
        """
        country_code = (country or DEFAULT_COUNTRY).upper()
        key = title_key(media_type, tmdb_id)
        kinds = self._by_country.get(key, {}).get(country_code)
        if media_type != MEDIA_TV and country_code == DEFAULT_COUNTRY:
            legacy = self._cache.get(str(int(tmdb_id)), {}).get(DEFAULT_COUNTRY)
            if legacy is not None:
                # Film, France : fichier historique, strictement inchangé.
                return list(legacy)
            # Film absent du fichier historique (ex. importé après coup) : fichier par pays, s'il en a un.
        if kinds is None:
            return []
        return _offers_to_providers(kinds, include_stores)

    def get_providers_by_country(
        self, media_type: str, tmdb_id: int, include_stores: bool = False
    ) -> Dict[str, List[Dict[str, Any]]]:
        """Plateformes d'un titre pour chacun des pays pris en charge : {"DZ": [...], "FR": [...]} (listes vides comprises)."""
        return {
            country: self.get_providers_for_title(media_type, tmdb_id, country, include_stores)
            for country in SUPPORTED_COUNTRIES
        }

    def get_providers_for_movie(
        self, movie_id: int, country: str = DEFAULT_COUNTRY, include_stores: bool = False
    ) -> List[Dict[str, Any]]:
        """
        Plateformes d'un titre désigné par son identifiant INTERNE (celui de la base, des favoris, de l'API).
        Une série (identifiant ≥ TV_ID_OFFSET) est ramenée à son vrai numéro TMDb : aucune collision avec un film.
        """
        media_type, tmdb_id = decode_internal_id(movie_id)
        return self.get_providers_for_title(media_type, tmdb_id, country, include_stores)

    def get_providers_for_movies(self, movie_ids: List[int], country: str = DEFAULT_COUNTRY) -> Dict[int, List[Dict[str, Any]]]:
        """Retourne un dictionnaire {id interne: [plateformes]} pour une liste de titres."""
        result: Dict[int, List[Dict[str, Any]]] = {}
        for mid in movie_ids:
            result[mid] = self.get_providers_for_movie(mid, country)
        return result

    def movie_ids_for_provider(self, provider_query: Optional[str], country: str = DEFAULT_COUNTRY) -> Optional[set]:
        """
        Ensemble des identifiants INTERNES de titres (films et séries) disponibles sur la plateforme demandée,
        dans le pays demandé. Retourne None si aucun filtre n'est demandé (vide, 'Tous', 'All'...).
        Même règle de correspondance que movie_matches_provider, mais calculée une seule
        fois pour tout le catalogue : la base peut alors filtrer par SQL (WHERE id IN ...).
        """
        query = (provider_query or "").strip().lower()
        if query in ("", "tous", "all", "tout"):
            return None
        country_code = (country or DEFAULT_COUNTRY).upper()

        def matches(providers: List[Dict[str, Any]]) -> bool:
            return any(_provider_matches_query(p.get("name", "").lower(), query) for p in providers)

        ids: Set[int] = set()
        # Films, France : fichier historique.
        if country_code == DEFAULT_COUNTRY:
            ids.update(
                int(mid_str)
                for mid_str, by_country in self._cache.items()
                if matches(by_country.get(country_code, []))
            )
        # Séries, et films des autres pays.
        for key, by_country in self._by_country.items():
            kinds = by_country.get(country_code)
            if kinds is None:
                continue
            media_prefix, _, tmdb_str = key.partition(":")
            if not tmdb_str.isdigit():
                continue
            if (
                media_prefix == MEDIA_MOVIE
                and country_code == DEFAULT_COUNTRY
                and str(int(tmdb_str)) in self._cache
            ):
                continue  # France : un film du fichier historique reste régi par ce fichier
            if matches(_offers_to_providers(kinds, include_stores=False)):
                ids.add(TV_ID_OFFSET + int(tmdb_str) if media_prefix == MEDIA_TV else int(tmdb_str))
        return ids

    def movie_matches_provider(self, movie_id: int, provider_query: Optional[str], country: str = DEFAULT_COUNTRY) -> bool:
        """
        Vérifie si un titre est disponible sur la plateforme demandée.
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
