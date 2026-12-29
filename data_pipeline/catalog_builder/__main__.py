"""
Interface en ligne de commande.

  python -m data_pipeline.catalog_builder audit-current   (hors ligne, sans clé)
  python -m data_pipeline.catalog_builder collect          (réseau, clé requise)
  python -m data_pipeline.catalog_builder enrich           (réseau, clé requise)
  python -m data_pipeline.catalog_builder refresh-providers (réseau, ≈ 1 000 requêtes : plateformes par type d'offre)
  python -m data_pipeline.catalog_builder select           (hors ligne)
  python -m data_pipeline.catalog_builder validate         (hors ligne)
  python -m data_pipeline.catalog_builder all              (collect + enrich + select + validate)

La clé TMDB_API_KEY n'est lue que dans l'environnement (ou le .env local) et n'est jamais affichée.
"""

import argparse
import os
import sys
import time
from datetime import datetime, timezone
from typing import List, Optional

from . import settings as S
from .collect import (DETAILS_CACHE, DISCOVER_CACHE, PROVIDERS_CACHE, build_shortlist, collect_candidates,
                      enrich, merge_candidates, refresh_providers)
from .platforms import all_offers
from .report import build_seed_candidate, build_watch_providers, current_catalog_audit, selection_report
from .selection import select_catalog
from .storage import read_json, write_json
from .tmdb_client import TmdbClient, TmdbError
from .validate import validate_outputs

SELECTION_FILE = S.PHASE_DIR / "selection.json"
EXCLUSIONS_FILE = S.PHASE_DIR / "exclusions.json"
PROVIDERS_FILE = S.PHASE_DIR / "watch_providers.candidate.json"
REPORT_FILE = S.PHASE_DIR / "RAPPORT_SELECTION.md"
AUDIT_FILE = S.PHASE_DIR / "AUDIT_CATALOGUE_ACTUEL.md"
RUN_LOG_FILE = S.PHASE_DIR / "run_log.json"       # une entrée par exécution réseau (requêtes, durée, erreurs)
OFFERS_FILE = S.PHASE_DIR / "watch_offers.candidate.json"   # toutes les offres FR, séparées par type
SEED_CANDIDATE_FILE = S.PHASE_DIR / "movies_seed.candidate.json"   # même format que movies_seed.json
LOCK_FILE = S.CACHE_DIR / "collect.lock"           # empêche deux collectes simultanées


def _acquire_lock() -> None:
    """Crée le verrou ; échoue si une autre collecte tourne déjà."""
    LOCK_FILE.parent.mkdir(parents=True, exist_ok=True)
    try:
        fd = os.open(LOCK_FILE, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
    except FileExistsError:
        raise SystemExit(
            f"Une collecte semble déjà en cours (verrou {LOCK_FILE}). "
            "Si aucune n'est en cours (arrêt brutal), supprime ce fichier puis relance."
        )
    os.write(fd, str(os.getpid()).encode())
    os.close(fd)


def _record_run(command: str, client: TmdbClient, started: float, outcome: str) -> None:
    """Ajoute le bilan de l'exécution à run_log.json (aucune clé, aucune URL)."""
    log = read_json(RUN_LOG_FILE, [])
    log.append({
        "command": command,
        "started_utc": datetime.fromtimestamp(started, timezone.utc).isoformat(timespec="seconds"),
        "duration_seconds": round(time.time() - started, 1),
        "requests": client.request_count,
        "retries": client.retry_count,
        "non_200_statuses": client.status_counts,
        "outcome": outcome,
    })
    write_json(RUN_LOG_FILE, log)


def _load_env_file() -> None:
    """Charge le .env local s'il existe (sans jamais l'afficher)."""
    try:
        from dotenv import load_dotenv
        load_dotenv(S.ROOT_DIR / ".env", override=False)
    except ImportError:
        pass


def _locked_ids() -> List[int]:
    return [m["tmdb_id"] for m in read_json(S.SEED_FILE, [])]


def cmd_audit_current() -> None:
    snapshot = read_json(S.SNAPSHOT_FILE)
    AUDIT_FILE.write_text(current_catalog_audit(snapshot), encoding="utf-8")
    print(f"Audit écrit : {AUDIT_FILE}")


def cmd_collect(client: TmdbClient) -> None:
    collect_candidates(client)


def cmd_enrich(client: TmdbClient) -> None:
    candidates = merge_candidates(read_json(DISCOVER_CACHE, {}))
    if not candidates:
        raise SystemExit("Aucun candidat en cache : lance d'abord « collect ».")
    locked = _locked_ids()
    shortlist = build_shortlist(candidates, locked)
    print(f"{len(candidates)} candidats uniques → présélection de {len(shortlist)} films (142 actuels inclus).")
    enrich(client, shortlist)


def cmd_select() -> None:
    enriched = read_json(DETAILS_CACHE, {})
    if not enriched:
        raise SystemExit("Aucun détail en cache : lance d'abord « enrich ».")
    result = select_catalog(enriched, _locked_ids())
    selected = result["selected"]
    by_kind_cache = read_json(PROVIDERS_CACHE, {})
    providers = build_watch_providers([enriched[str(m["id"])] | {"id": m["id"]} for m in selected], by_kind_cache)
    typed = sum(1 for m in selected if str(m["id"]) in by_kind_cache or "providers_by_kind" in enriched[str(m["id"])])
    if typed == len(selected):
        rule = ("abonnement + gratuit (avec ou sans pub), noms canoniques sans doublon, Apple TV = Apple TV+ "
                "uniquement ; location et achat conservés dans watch_offers.candidate.json mais non affichés.")
    else:
        rule = (f"PROVISOIRE pour {len(selected) - typed} films : abonnement, location et achat sont mélangés "
                "(types d'offre non conservés lors de la collecte). Lancer « refresh-providers » avant intégration.")
    for movie in selected:                 # les plateformes vont dans leur propre fichier
        movie.pop("providers", None)
        movie.pop("providers_by_kind", None)
    write_json(SELECTION_FILE, selected)
    write_json(EXCLUSIONS_FILE, result["excluded"])
    write_json(PROVIDERS_FILE, providers)
    if by_kind_cache:
        write_json(OFFERS_FILE, {str(m["id"]): all_offers(by_kind_cache[str(m["id"])])
                                 for m in selected if str(m["id"]) in by_kind_cache})
    REPORT_FILE.write_text(selection_report(result, providers, rule), encoding="utf-8")
    write_seed_candidate(selected)
    print(f"{len(selected)} films sélectionnés, {len(result['excluded'])} exclus. Rapport : {REPORT_FILE}")


def write_seed_candidate(selected) -> None:
    """Écrit le seed candidat en gardant l'ordre des listes (pas de tri des clés)."""
    import json
    seed = build_seed_candidate(read_json(S.SEED_FILE, []), selected)
    tmp = SEED_CANDIDATE_FILE.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(seed, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, SEED_CANDIDATE_FILE)


def cmd_validate() -> bool:
    selected = read_json(SELECTION_FILE)
    providers = read_json(PROVIDERS_FILE)
    if selected is None or providers is None:
        raise SystemExit("Fichiers absents : lance d'abord « select ».")
    files = (SELECTION_FILE, PROVIDERS_FILE, OFFERS_FILE, EXCLUSIONS_FILE, REPORT_FILE, SEED_CANDIDATE_FILE, RUN_LOG_FILE)
    texts = [p.read_text(encoding="utf-8") for p in files if p.exists()]
    # La vraie clé (si présente dans l'environnement) est cherchée telle quelle, sans jamais être affichée.
    outcome = validate_outputs(selected, providers, _locked_ids(), texts,
                               real_key=os.environ.get("TMDB_API_KEY", "").strip())
    current_seed = read_json(S.SEED_FILE, [])
    seed_candidate = read_json(SEED_CANDIDATE_FILE)
    if seed_candidate is None:
        outcome["errors"].append("movies_seed.candidate.json absent : relance « select »")
    else:
        if seed_candidate[:len(current_seed)] != current_seed:
            outcome["errors"].append("seed candidat : les films actuels ne sont pas recopiés à l'identique")
        if [e["tmdb_id"] for e in seed_candidate] != list(dict.fromkeys(e["tmdb_id"] for e in seed_candidate)):
            outcome["errors"].append("seed candidat : tmdb_id en double")
        if {e["tmdb_id"] for e in seed_candidate} != {m["id"] for m in selected}:
            outcome["errors"].append("seed candidat : ne correspond pas à selection.json")
        print(f"Seed candidat : {len(seed_candidate)} films, dont les {len(current_seed)} actuels recopiés à l'identique.")
    for line in outcome["errors"]:
        print(f"ERREUR  : {line}")
    for line in outcome["warnings"]:
        print(f"Attention : {line}")
    print("Validation réussie." if not outcome["errors"] else f"{len(outcome['errors'])} erreur(s).")
    return not outcome["errors"]


def _refresh_selected_providers(client: TmdbClient) -> None:
    """Rafraîchit les plateformes des films de selection.json (qui doit exister)."""
    selected = read_json(SELECTION_FILE)
    if not selected:
        raise SystemExit("selection.json absent : lance d'abord « select ».")
    refresh_providers(client, [m["id"] for m in selected])


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(prog="catalog_builder", description=__doc__.split("\n")[1])
    parser.add_argument("command", choices=["audit-current", "collect", "enrich", "refresh-providers",
                                            "select", "validate", "all"])
    command = parser.parse_args(argv).command
    for stream in (sys.stdout, sys.stderr):   # console Windows (cp1252) : ne jamais planter sur « → » ou « é »
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")
    _load_env_file()
    try:
        if command == "audit-current":
            cmd_audit_current()
        elif command == "select":
            cmd_select()
        elif command == "validate":
            return 0 if cmd_validate() else 1
        else:
            client = TmdbClient.from_environment()
            _acquire_lock()
            started, outcome = time.time(), "interrompu"
            try:
                if command in ("collect", "all"):
                    cmd_collect(client)
                if command in ("enrich", "all"):
                    cmd_enrich(client)
                if command == "refresh-providers":
                    _refresh_selected_providers(client)
                outcome = "terminé"
            except TmdbError as exc:
                outcome = f"erreur : {exc}"
                raise
            finally:
                _record_run(command, client, started, outcome)
                LOCK_FILE.unlink(missing_ok=True)
                print(f"Requêtes TMDb : {client.request_count} (nouvelles tentatives : {client.retry_count}).")
            if command == "all":
                cmd_select()
                return 0 if cmd_validate() else 1
    except TmdbError as exc:
        print(f"Erreur TMDb : {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
