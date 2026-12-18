"""
Interface en ligne de commande.

  python -m data_pipeline.catalog_builder audit-current   (hors ligne, sans clé)
  python -m data_pipeline.catalog_builder collect          (réseau, clé requise)
  python -m data_pipeline.catalog_builder enrich           (réseau, clé requise)
  python -m data_pipeline.catalog_builder select           (hors ligne)
  python -m data_pipeline.catalog_builder validate         (hors ligne)
  python -m data_pipeline.catalog_builder all              (collect + enrich + select + validate)

La clé TMDB_API_KEY n'est lue que dans l'environnement (ou le .env local) et n'est jamais affichée.
"""

import argparse
import sys
from typing import List, Optional

from . import settings as S
from .collect import (DETAILS_CACHE, DISCOVER_CACHE, build_shortlist, collect_candidates,
                      enrich, merge_candidates)
from .report import build_watch_providers, current_catalog_audit, selection_report
from .selection import select_catalog
from .storage import read_json, write_json
from .tmdb_client import TmdbClient, TmdbError
from .validate import validate_outputs

SELECTION_FILE = S.PHASE_DIR / "selection.json"
EXCLUSIONS_FILE = S.PHASE_DIR / "exclusions.json"
PROVIDERS_FILE = S.PHASE_DIR / "watch_providers.candidate.json"
REPORT_FILE = S.PHASE_DIR / "RAPPORT_SELECTION.md"
AUDIT_FILE = S.PHASE_DIR / "AUDIT_CATALOGUE_ACTUEL.md"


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
    for movie in selected:                 # les plateformes vont dans leur propre fichier
        movie.pop("providers", None)
    write_json(SELECTION_FILE, selected)
    write_json(EXCLUSIONS_FILE, result["excluded"])
    write_json(PROVIDERS_FILE, build_watch_providers([enriched[str(m["id"])] | {"id": m["id"]} for m in selected]))
    REPORT_FILE.write_text(selection_report(result), encoding="utf-8")
    print(f"{len(selected)} films sélectionnés, {len(result['excluded'])} exclus. Rapport : {REPORT_FILE}")


def cmd_validate() -> bool:
    selected = read_json(SELECTION_FILE)
    providers = read_json(PROVIDERS_FILE)
    if selected is None or providers is None:
        raise SystemExit("Fichiers absents : lance d'abord « select ».")
    texts = [p.read_text(encoding="utf-8") for p in (SELECTION_FILE, PROVIDERS_FILE, EXCLUSIONS_FILE, REPORT_FILE) if p.exists()]
    outcome = validate_outputs(selected, providers, _locked_ids(), texts)
    for line in outcome["errors"]:
        print(f"ERREUR  : {line}")
    for line in outcome["warnings"]:
        print(f"Attention : {line}")
    print("Validation réussie." if not outcome["errors"] else f"{len(outcome['errors'])} erreur(s).")
    return not outcome["errors"]


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(prog="catalog_builder", description=__doc__.split("\n")[1])
    parser.add_argument("command", choices=["audit-current", "collect", "enrich", "select", "validate", "all"])
    command = parser.parse_args(argv).command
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
            if command in ("collect", "all"):
                cmd_collect(client)
            if command in ("enrich", "all"):
                cmd_enrich(client)
            if command == "all":
                cmd_select()
                return 0 if cmd_validate() else 1
    except TmdbError as exc:
        print(f"Erreur TMDb : {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
