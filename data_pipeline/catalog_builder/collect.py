"""
collect.py — Étapes 1 et 2 : collecte des candidats puis enrichissement.

  collect : requêtes /discover/movie découpées par décennie × genre, × langue,
            × pays, pour que chaque « case » des quotas ait des candidats.
  enrich  : un appel /movie/{id} par film retenu en présélection, avec les
            plateformes de streaming dans la MÊME réponse (append_to_response).

Les deux étapes sont reprenables : tout ce qui est déjà en cache n'est pas redemandé.
"""

import math
from typing import Any, Callable, Dict, Iterable, List, Optional

from . import settings as S
from .rules import bayesian_score, decade_label, language_bucket, passes_discover_filters, primary_genre, year_of
from .storage import read_json, write_json
from .tmdb_client import TmdbClient, TmdbNotFound

DISCOVER_CACHE = S.CACHE_DIR / "discover_raw.json"
DETAILS_CACHE = S.CACHE_DIR / "details_raw.json"
PROVIDERS_CACHE = S.CACHE_DIR / "providers_raw.json"   # offres FR par type (abonnement, location…)
PROVIDER_KINDS = ("flatrate", "free", "ads", "rent", "buy")

DECADES = [(1920, 1949), (1950, 1959), (1960, 1969), (1970, 1979), (1980, 1989),
           (1990, 1999), (2000, 2009), (2010, 2019), (2020, 2029)]
EXTRA_LANGUAGES = ["fr", "ja", "ko", "es", "it", "de", "hi", "zh", "cn", "pt", "sv",
                   "da", "ru", "pl", "th", "fa", "tr", "ar"]
EXTRA_COUNTRIES = ["FR", "GB", "JP", "KR", "IT", "DE", "ES", "IN", "CA"]
_GENRE_IDS = {name: gid for gid, name in S.GENRE_NAMES.items()}


def _min_votes(first_year: int, language: Optional[str]) -> int:
    relaxed = first_year < S.RELAXED_BEFORE_YEAR or (language not in (None, "en"))
    return S.MIN_VOTE_COUNT_RELAXED if relaxed else S.MIN_VOTE_COUNT_DEFAULT


def build_queries() -> List[Dict[str, Any]]:
    """Liste déterministe des requêtes discover (clé unique + paramètres)."""
    queries: List[Dict[str, Any]] = []

    def add(key: str, first: int, last: int, language: Optional[str] = None, **extra: Any) -> None:
        params = {
            "sort_by": "vote_count.desc",
            "include_adult": "false",
            "primary_release_date.gte": f"{first}-01-01",
            "primary_release_date.lte": f"{last}-12-31",
            "vote_average.gte": S.MIN_VOTE_AVERAGE,
            "vote_count.gte": _min_votes(first, language),
            "with_runtime.gte": S.MIN_RUNTIME,
            **extra,
        }
        if language:
            params["with_original_language"] = language
        queries.append({"key": key, "params": params})

    for first, last in DECADES:
        for genre in S.GENRE_QUOTAS:
            add(f"genre:{genre}:{first}", first, last, with_genres=_GENRE_IDS[genre])
        for lang in EXTRA_LANGUAGES:
            add(f"lang:{lang}:{first}", first, last, language=lang)
        for country in EXTRA_COUNTRIES:
            add(f"country:{country}:{first}", first, last, with_origin_country=country)
    return queries


def collect_candidates(client: TmdbClient, log: Callable[[str], None] = print,
                       queries: Optional[List[Dict[str, Any]]] = None) -> Dict[str, Any]:
    """Exécute les requêtes discover non encore en cache. Retourne le cache complet."""
    cache: Dict[str, Any] = read_json(DISCOVER_CACHE, {})
    queries = queries if queries is not None else build_queries()
    todo = [q for q in queries if q["key"] not in cache]
    log(f"Discover : {len(queries)} requêtes prévues, {len(todo)} à faire.")
    for index, query in enumerate(todo, start=1):
        results: List[Dict[str, Any]] = []
        for page in range(1, S.DISCOVER_PAGES_PER_QUERY + 1):
            data = client.get("/discover/movie", {**query["params"], "page": page, "language": "en-US"})
            results.extend(data.get("results", []))
            if page >= data.get("total_pages", 1):
                break
        cache[query["key"]] = results
        write_json(DISCOVER_CACHE, cache)           # point de reprise
        if index % 25 == 0 or index == len(todo):
            log(f"  {index}/{len(todo)} requêtes faites")
    return cache


def merge_candidates(cache: Dict[str, Any]) -> Dict[int, Dict[str, Any]]:
    """Fusionne les résultats de toutes les requêtes : un seul exemplaire par id TMDb."""
    merged: Dict[int, Dict[str, Any]] = {}
    for results in cache.values():
        for item in results:
            merged.setdefault(int(item["id"]), item)
    return merged


def _genre_of(item: Dict[str, Any]) -> str:
    names = [S.GENRE_NAMES[g] for g in item.get("genre_ids", []) if g in S.GENRE_NAMES]
    return primary_genre(names) or "unknown"


def _genre_budgets(size: int) -> Dict[str, int]:
    """Répartit la présélection entre genres proportionnellement au milieu de leur quota."""
    mids = {g: (lo + hi) / 2 for g, (lo, hi) in S.GENRE_QUOTAS.items()}
    total = sum(mids.values())
    return {g: math.ceil(size * m / total) for g, m in mids.items()}


def build_shortlist(candidates: Dict[int, Dict[str, Any]], locked_ids: Iterable[int]) -> List[int]:
    """
    Présélection avant l'appel « détails » (le plus coûteux en requêtes).

    Chaque genre reçoit un budget proportionnel à son quota, pour que les genres
    minoritaires (western, musique…) aient leurs candidats. Dans un genre, on
    alterne entre les cases décennie × langue (meilleur de chaque case d'abord),
    pour ne pas remplir le budget avec des films anglophones récents. Les places
    laissées vides par un genre pauvre sont données aux meilleurs films restants.
    """
    locked = set(locked_ids)
    by_genre: Dict[str, Dict[tuple, List[Dict[str, Any]]]] = {}
    for movie_id, item in candidates.items():
        if movie_id in locked or not passes_discover_filters(item):
            continue
        cell = (decade_label(year_of(item["release_date"])), language_bucket(item.get("original_language")))
        by_genre.setdefault(_genre_of(item), {}).setdefault(cell, []).append(item)

    budgets = _genre_budgets(S.SHORTLIST_SIZE - len(locked))
    chosen: List[Dict[str, Any]] = []
    leftovers: List[Dict[str, Any]] = []
    for genre, cells in by_genre.items():
        for items in cells.values():
            items.sort(key=lambda m: (-bayesian_score(m), m["id"]))
        ordered: List[Dict[str, Any]] = []
        for rank in range(max(len(items) for items in cells.values())):
            ordered.extend(items[rank] for _, items in sorted(cells.items()) if rank < len(items))
        budget = budgets.get(genre, 0)
        chosen.extend(ordered[:budget])
        leftovers.extend(ordered[budget:])

    room = S.SHORTLIST_SIZE - len(locked) - len(chosen)
    if room > 0:
        leftovers.sort(key=lambda m: (-bayesian_score(m), m["id"]))
        chosen.extend(leftovers[:room])
    chosen.sort(key=lambda m: (-bayesian_score(m), m["id"]))
    return sorted(locked) + [m["id"] for m in chosen]


def _flatten_details(raw: Dict[str, Any]) -> Dict[str, Any]:
    """Ne garde que les champs utiles (cache léger, fichiers lisibles)."""
    fr = (raw.get("watch/providers") or {}).get("results", {}).get(S.PROVIDERS_REGION, {})
    providers: List[Dict[str, Any]] = []
    seen = set()
    for kind in ("flatrate", "rent", "buy"):
        for p in fr.get(kind, []) or []:
            if p["provider_id"] not in seen:
                seen.add(p["provider_id"])
                providers.append({"id": p["provider_id"], "name": p["provider_name"],
                                  "logo_path": p.get("logo_path")})
    by_kind = {kind: [{"id": p["provider_id"], "name": p["provider_name"], "logo_path": p.get("logo_path")}
                      for p in fr.get(kind, []) or []] for kind in PROVIDER_KINDS}
    collection = raw.get("belongs_to_collection") or {}
    return {
        "id": raw["id"],
        "title": raw.get("title"),
        "original_title": raw.get("original_title"),
        "original_language": raw.get("original_language"),
        "release_date": raw.get("release_date"),
        "runtime": raw.get("runtime"),
        "overview": raw.get("overview"),
        "poster_path": raw.get("poster_path"),
        "backdrop_path": raw.get("backdrop_path"),
        "vote_average": raw.get("vote_average"),
        "vote_count": raw.get("vote_count"),
        "popularity": raw.get("popularity"),
        "genres": [g["name"] for g in raw.get("genres", [])],
        "countries": [c["iso_3166_1"] for c in raw.get("production_countries", [])],
        "collection_id": collection.get("id"),
        "imdb_id": raw.get("imdb_id"),
        "adult": bool(raw.get("adult")),
        "status": raw.get("status"),
        "providers": providers,              # ancien format : abonnement + location + achat mélangés
        "providers_by_kind": by_kind,        # nouveau : offres séparées par type
    }


def enrich(client: TmdbClient, movie_ids: Iterable[int], log: Callable[[str], None] = print) -> Dict[str, Any]:
    """Télécharge détails + plateformes des films demandés (reprenable)."""
    cache: Dict[str, Any] = read_json(DETAILS_CACHE, {})
    todo = [i for i in movie_ids if str(i) not in cache]
    log(f"Détails : {len(todo)} films à télécharger ({len(cache)} déjà en cache).")
    try:
        for index, movie_id in enumerate(todo, start=1):
            try:
                raw = client.get(f"/movie/{movie_id}", {"append_to_response": "watch/providers", "language": "en-US"})
                cache[str(movie_id)] = _flatten_details(raw)
            except TmdbNotFound:
                # Film supprimé ou id erroné : on le note (jamais redemandé) et on continue.
                cache[str(movie_id)] = {"id": movie_id, "not_found": True}
            if index % 25 == 0:
                write_json(DETAILS_CACHE, cache)
                log(f"  {index}/{len(todo)} films enrichis")
    finally:
        write_json(DETAILS_CACHE, cache)     # sauvegarde aussi en cas d'erreur réseau
    return cache


def refresh_providers(client: TmdbClient, movie_ids: Iterable[int], log: Callable[[str], None] = print) -> Dict[str, Any]:
    """
    Télécharge uniquement les plateformes (offres FR par type) des films demandés.
    Sert à corriger les films enrichis avant que les types d'offre ne soient conservés.
    Reprenable : les films déjà en cache ne sont pas redemandés.
    """
    cache: Dict[str, Any] = read_json(PROVIDERS_CACHE, {})
    todo = [i for i in movie_ids if str(i) not in cache]
    log(f"Plateformes : {len(todo)} films à interroger ({len(cache)} déjà en cache).")
    try:
        for index, movie_id in enumerate(todo, start=1):
            try:
                raw = client.get(f"/movie/{movie_id}/watch/providers")
                cache[str(movie_id)] = _flatten_details({"id": movie_id, "watch/providers": raw})["providers_by_kind"]
            except TmdbNotFound:
                cache[str(movie_id)] = {kind: [] for kind in PROVIDER_KINDS}
            if index % 50 == 0:
                write_json(PROVIDERS_CACHE, cache)
                log(f"  {index}/{len(todo)}")
    finally:
        write_json(PROVIDERS_CACHE, cache)
    return cache
