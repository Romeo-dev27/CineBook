"""
sync_watch_providers.py — Synchronise hors ligne les plateformes de streaming (TMDb Watch Providers)

Pour chaque série (ou film) du catalogue, interroge TMDb UNE fois (/tv/{id}/watch/providers ou
/movie/{id}/watch/providers), garde les pays demandés (par défaut DZ et FR) et écrit un fichier JSON lu
par le backend (voir watch_providers_service.py et docs/WATCH_PROVIDERS.md).

Usage (depuis la racine du dépôt ; DATABASE_URL désigne la base dont on lit la liste des titres) :

    python backend/sync_watch_providers.py                    # séries -> backend/data/watch_providers_tv.json
    python backend/sync_watch_providers.py --media movie      # films, pays hors FR -> ..._movies_by_country.json
    python backend/sync_watch_providers.py --limit 20         # essai sur 20 titres
    python backend/sync_watch_providers.py --refresh          # re-télécharge aussi les titres déjà synchronisés

Garanties :
  - La base n'est QUE LUE. TMDB_API_KEY n'est jamais affichée ni écrite (client sécurisé de data_pipeline).
  - Un seul appel TMDb par titre et par exécution ; les titres déjà synchronisés sont ignorés (reprise,
    idempotence), sauf avec --refresh.
  - Écriture atomique (fichier temporaire puis remplacement) ; aucune entrée existante n'est supprimée,
    même si un appel échoue : un titre en erreur garde son ancienne valeur et sera retenté à la prochaine exécution.
  - Le fichier des films français (watch_providers.json) n'est JAMAIS modifié par ce script.
  - Les offres sont normalisées avec les règles de data_pipeline/catalog_builder/platforms.py (mêmes noms de
    plateformes que pour les films : Netflix et « Netflix Standard with Ads » ne font qu'un).
  - Un pays absent de la réponse TMDb est simplement absent du fichier : « pas de données », ce qui n'est
    pas une preuve d'indisponibilité.
"""

import argparse
import json
import os
import re
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, List, Optional, Tuple

_ROOT = Path(__file__).resolve().parent.parent
for _path in (str(_ROOT), str(Path(__file__).resolve().parent)):
    if _path not in sys.path:
        sys.path.insert(0, _path)

from data_pipeline.catalog_builder.platforms import ALL_KINDS, all_offers  # noqa: E402
from data_pipeline.catalog_builder.tmdb_client import TmdbClient, TmdbError, TmdbNotFound  # noqa: E402

DATA_DIR = Path(__file__).resolve().parent / "data"
OUTPUT_FILES = {"tv": DATA_DIR / "watch_providers_tv.json", "movie": DATA_DIR / "watch_providers_movies_by_country.json"}
DEFAULT_COUNTRIES = ("DZ", "FR")
SCHEMA_VERSION = 1
MAX_CONSECUTIVE_ERRORS = 10   # TMDb semble hors service : on s'arrête proprement (les données acquises sont gardées)
CHECKPOINT_EVERY = 50


def title_key(media: str, tmdb_id: int) -> str:
    return f"{media}:{int(tmdb_id)}"


# Variantes de distribution d'un même service que la table canonique ne connaît pas (casse variable chez TMDb).
_CHANNEL_SUFFIX = re.compile(r"\s+(?:Amazon|Apple TV|Roku Premium|Roku)\s+channel$", re.IGNORECASE)


# Écritures différentes d'un même service (TMDb écrit « Paramount Plus », la table canonique « Paramount+»).
_NAME_ALIASES = {"paramount plus": "Paramount+"}


def _clean_offer_names(offers: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Retire un suffixe « … Channel » restant et fusionne les doublons de nom (le premier est gardé)."""
    seen = set()
    out = []
    for offer in offers:
        name = " ".join(_CHANNEL_SUFFIX.sub("", offer["name"]).split())
        name = _NAME_ALIASES.get(name.lower(), name)
        if name in seen:
            continue
        seen.add(name)
        out.append({**offer, "name": name})
    return out


def normalize_country_offers(raw_country: Dict[str, Any]) -> Dict[str, List[Dict[str, Any]]]:
    """Réponse TMDb d'un pays → {type d'offre: [{id, name, logo_path}]} normalisé (tous les types TMDb conservés)."""
    by_kind: Dict[str, List[Dict[str, Any]]] = {
        kind: [
            {"id": p["provider_id"], "name": p["provider_name"], "logo_path": p.get("logo_path")}
            for p in raw_country.get(kind) or []
            if "provider_id" in p and "provider_name" in p
        ]
        for kind in ALL_KINDS
    }
    offers = all_offers(by_kind)
    return {
        kind: _clean_offer_names(
            [{"id": o["id"], "name": o["name"], "logo_path": o.get("logo_path")} for o in offers.get(kind, [])]
        )
        for kind in ALL_KINDS
    }


def normalize_response(raw: Dict[str, Any], countries: Iterable[str]) -> Dict[str, Dict[str, List[Dict[str, Any]]]]:
    """Réponse TMDb complète → {pays: offres} pour les seuls pays demandés présents dans la réponse."""
    results = (raw or {}).get("results") or {}
    return {
        country: normalize_country_offers(results[country])
        for country in countries
        if isinstance(results.get(country), dict)
    }


def read_existing(path: Path) -> Dict[str, Any]:
    """Fichier précédent (titres déjà synchronisés), ou {} s'il est absent ou illisible."""
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def write_atomic(path: Path, data: Dict[str, Any]) -> None:
    """Écrit le JSON dans un fichier temporaire du même dossier, puis le substitue d'un coup (jamais à moitié écrit)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(dir=str(path.parent), prefix=path.name + ".", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as handle:
            json.dump(data, handle, ensure_ascii=False, indent=1, sort_keys=True)
            handle.write("\n")
        os.replace(tmp_name, path)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def load_titles(media: str) -> List[Tuple[int, str]]:
    """(identifiant TMDb, titre) des titres du catalogue du type demandé, lus dans la base (lecture seule)."""
    from database import SessionLocal
    from models import Movie

    db = SessionLocal()
    try:
        rows = (
            db.query(Movie.tmdb_id, Movie.title)
            .filter(Movie.media_type == media, Movie.tmdb_id.isnot(None))
            .order_by(Movie.tmdb_id)
            .all()
        )
        return [(int(tmdb_id), title) for tmdb_id, title in rows]
    finally:
        db.close()


def load_titles_from_api(base_url: str, media: str, opener: Optional[Callable[[str], Any]] = None) -> List[Tuple[int, str]]:
    """
    (identifiant TMDb, titre) des titres du type demandé, lus dans l'API publique du backend (GET /api/movies,
    pagination par 150) : même liste que la base, sans identifiant de connexion à la base. Lecture seule.
    """
    import urllib.request

    def default_opener(url: str) -> Any:
        with urllib.request.urlopen(url, timeout=60) as response:
            return json.load(response)

    fetch = opener or default_opener
    titles: Dict[int, str] = {}
    skip = 0
    while True:
        page = fetch(f"{base_url.rstrip('/')}/movies?media_type={media}&limit=150&skip={skip}&sort=title")
        for item in page:
            if item.get("media_type") == media and item.get("tmdb_id") is not None:
                titles[int(item["tmdb_id"])] = item.get("title") or ""
        if len(page) < 150:
            break
        skip += 150
    return sorted(titles.items())


def build_meta(media: str, countries: Iterable[str], data: Dict[str, Any]) -> Dict[str, Any]:
    entries = [v for k, v in data.items() if not k.startswith("_")]
    return {
        "schema": SCHEMA_VERSION,
        "source": "TMDb /{}/{{id}}/watch/providers (données JustWatch)".format("tv" if media == "tv" else "movie"),
        "countries": sorted(set(countries)),
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "titles": len(entries),
        "kinds": list(ALL_KINDS),
    }


def sync(
    titles: List[Tuple[int, str]],
    client: Any,
    media: str,
    countries: Tuple[str, ...],
    existing: Dict[str, Any],
    refresh: bool = False,
    on_checkpoint: Optional[Callable[[Dict[str, Any]], None]] = None,
    log: Callable[[str], None] = print,
) -> Tuple[Dict[str, Any], Dict[str, Any]]:
    """
    Synchronise les titres donnés. Retourne (données fusionnées, rapport). Ne supprime jamais une entrée.
    Un titre déjà présent dans `existing` est ignoré, sauf `refresh`.
    """
    data: Dict[str, Any] = {k: v for k, v in existing.items()}
    report = {
        "titles_in_catalog": len(titles), "fetched": 0, "skipped_already_synced": 0, "not_found": 0, "errors": 0,
        "with_offers": {c: 0 for c in countries}, "with_badge_offers": {c: 0 for c in countries}, "without_any_offer": 0, "kept_orphans": 0, "stopped_early": False,
        "error_titles": [],
    }
    consecutive_errors = 0
    seen_keys = set()
    for index, (tmdb_id, title) in enumerate(titles, start=1):
        key = title_key(media, tmdb_id)
        seen_keys.add(key)
        if key in data and not refresh:
            report["skipped_already_synced"] += 1
            continue
        try:
            raw = client.get(f"/{'tv' if media == 'tv' else 'movie'}/{tmdb_id}/watch/providers")
            entry = normalize_response(raw, countries)
            consecutive_errors = 0
        except TmdbNotFound:
            entry = {}                 # titre inconnu de TMDb : on le note pour ne pas le redemander, sans offre
            report["not_found"] += 1
            consecutive_errors = 0
        except TmdbError as exc:
            report["errors"] += 1
            report["error_titles"].append(f"{key} ({exc})")
            consecutive_errors += 1
            log(f"  ! {key} non synchronisé : {exc}")
            if consecutive_errors >= MAX_CONSECUTIVE_ERRORS:
                report["stopped_early"] = True
                log("TMDb ne répond plus correctement : arrêt. Les données déjà acquises sont conservées ; relance plus tard.")
                break
            continue                   # l'ancienne valeur (s'il y en a une) est gardée, le titre sera retenté
        data[key] = entry
        report["fetched"] += 1
        if on_checkpoint and report["fetched"] % CHECKPOINT_EVERY == 0:
            on_checkpoint(data)
            log(f"  {report['fetched']} titres synchronisés ({index}/{len(titles)})")

    # Rapport : lu sur les données finales des titres du catalogue
    for tmdb_id, _title in titles:
        entry = data.get(title_key(media, tmdb_id))
        if entry is None:
            continue
        has_any = False
        for country in countries:
            kinds = entry.get(country) or {}
            if any(kinds.get(k) for k in ("flatrate", "free", "ads", "rent", "buy")):
                report["with_offers"][country] += 1
                has_any = True
            if any(kinds.get(k) for k in ("flatrate", "free", "ads")):
                report["with_badge_offers"][country] += 1
        if not has_any:
            report["without_any_offer"] += 1
    report["kept_orphans"] = sum(1 for k in data if not k.startswith("_") and k not in seen_keys)
    return data, report


def print_report(report: Dict[str, Any], media: str, countries: Tuple[str, ...], log: Callable[[str], None] = print) -> None:
    log("\n=== Rapport de synchronisation ===")
    log(f"Titres du catalogue ({media})         : {report['titles_in_catalog']}")
    log(f"Interrogés cette fois (appels TMDb)   : {report['fetched']}  (dont introuvables : {report['not_found']})")
    log(f"Déjà synchronisés, ignorés            : {report['skipped_already_synced']}")
    log(f"Erreurs TMDb (à retenter)             : {report['errors']}")
    for country in countries:
        log(
            f"Offres en {country} : {report['with_offers'][country]} titres (tous types), "
            f"dont {report['with_badge_offers'][country]} en abonnement ou gratuit (= avec badge)"
        )
    log(f"Sans aucune offre (pays demandés)     : {report['without_any_offer']}")
    log(f"Entrées conservées hors catalogue     : {report['kept_orphans']}")
    if report["stopped_early"]:
        log("ARRÊT ANTICIPÉ : TMDb ne répondait plus correctement.")


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Synchronise les plateformes de streaming (TMDb) des titres du catalogue.")
    parser.add_argument("--media", choices=("tv", "movie"), default="tv", help="type de titres (défaut : tv)")
    parser.add_argument("--countries", default=",".join(DEFAULT_COUNTRIES), help="pays ISO, séparés par des virgules (défaut : DZ,FR)")
    parser.add_argument("--limit", type=int, default=0, help="n'interroge que les N premiers titres (essai)")
    parser.add_argument("--refresh", action="store_true", help="re-télécharge aussi les titres déjà synchronisés")
    parser.add_argument("--from-api", default=None, metavar="URL",
                        help="lit la liste des titres dans l'API publique (ex. https://.../api) au lieu de la base")
    parser.add_argument("--output", default=None, help="fichier de sortie (défaut : backend/data/watch_providers_*.json)")
    parser.add_argument("--report-json", default=None, help="écrit aussi le rapport dans ce fichier JSON")
    args = parser.parse_args(argv)

    countries = tuple(dict.fromkeys(c.strip().upper() for c in args.countries.split(",") if c.strip()))
    if not countries:
        parser.error("--countries est vide")
    output = Path(args.output) if args.output else OUTPUT_FILES[args.media]
    if output.name == "watch_providers.json":
        parser.error("watch_providers.json (films, France) n'est jamais modifié par ce script")

    media_name = "tv" if args.media == "tv" else "movie"
    titles = load_titles_from_api(args.from_api, media_name) if args.from_api else load_titles(media_name)
    if args.limit > 0:
        titles = titles[: args.limit]
    if not titles:
        print("Aucun titre dans la base : rien à synchroniser.")
        return 1

    existing = {k: v for k, v in read_existing(output).items() if not k.startswith("_")}
    print(f"{len(titles)} titres ({args.media}) ; pays : {', '.join(countries)} ; déjà synchronisés : {len(existing)}")

    client = TmdbClient.from_environment()

    def checkpoint(current: Dict[str, Any]) -> None:
        payload = {"_meta": build_meta(args.media, countries, current), **current}
        write_atomic(output, payload)

    try:
        data, report = sync(titles, client, args.media, countries, existing, args.refresh, checkpoint)
    except KeyboardInterrupt:
        print("\nInterrompu : les données déjà enregistrées sont conservées. Relance pour reprendre.")
        return 130

    payload = {"_meta": build_meta(args.media, countries, data), **data}
    write_atomic(output, payload)
    report["requests"] = client.request_count
    report["retries"] = client.retry_count
    report["http_status_counts"] = client.status_counts
    print_report(report, args.media, countries)
    print(f"Requêtes TMDb : {client.request_count} (nouvelles tentatives : {client.retry_count}) ; fichier : {output}")
    if args.report_json:
        Path(args.report_json).write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    return 0 if not report["stopped_early"] else 2


if __name__ == "__main__":
    sys.exit(main())
