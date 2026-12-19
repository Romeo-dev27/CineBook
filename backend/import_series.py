"""
import_series.py — Importe des séries TMDb dans le catalogue CineBook (ligne de commande)

Usage (depuis la racine du dépôt, avec TMDB_API_KEY et DATABASE_URL dans le .env) :

    python backend/import_series.py --plan                 # affiche le plan de sélection, sans rien écrire
    python backend/import_series.py --target 1000          # importe jusqu'à 1 000 séries au total
    python backend/import_series.py --target 1000 --no-palette   # plus rapide (sans analyse des couleurs)

Sans danger : uniquement des AJOUTS. Les films, comptes, favoris et historiques ne sont jamais
touchés. Relancer la commande reprend là où elle s'est arrêtée (les séries déjà présentes sont
ignorées). Le même mécanisme est disponible dans l'interface ADMIN.
"""

import argparse
import sys
from pathlib import Path

_backend_dir = str(Path(__file__).resolve().parent)
if _backend_dir not in sys.path:
    sys.path.insert(0, _backend_dir)

from database import SessionLocal, engine  # noqa: E402
from migrations import run_safe_migrations  # noqa: E402
from series_service import (  # noqa: E402
    DEFAULT_TARGET,
    MAX_TARGET,
    SELECTION_PLAN,
    count_series,
    create_job,
    get_running_job,
    run_series_import,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Importe des séries TMDb dans CineBook.")
    parser.add_argument("--target", type=int, default=DEFAULT_TARGET, help="nombre total de séries visé (défaut : 1000)")
    parser.add_argument("--no-palette", action="store_true", help="n'analyse pas les couleurs des images (plus rapide)")
    parser.add_argument("--plan", action="store_true", help="affiche seulement le plan de sélection")
    args = parser.parse_args(argv)

    if not 1 <= args.target <= MAX_TARGET:
        parser.error(f"--target doit être compris entre 1 et {MAX_TARGET}")

    if args.plan:
        for bucket in SELECTION_PLAN:
            print(f"{bucket.quota:>5}  {bucket.name}")
        return 0

    run_safe_migrations(engine)  # ajoute les colonnes « séries » si la base ne les a pas encore
    db = SessionLocal()
    try:
        if get_running_job(db):
            print("Un import est déjà en cours (voir l'interface ADMIN). Rien n'a été lancé.")
            return 1
        print(f"Séries déjà présentes : {count_series(db)} ; objectif : {args.target}")
        job = create_job(db, args.target)
        job = run_series_import(
            db,
            job.id,
            target=args.target,
            with_palette=not args.no_palette,
            on_progress=lambda j: print(
                f"\r  ajoutées {j.imported} · déjà présentes {j.skipped} · erreurs {j.failed}", end="", flush=True
            ),
        )
        print(f"\n{job.status} — {job.message}")
        print(f"Séries dans le catalogue : {count_series(db)}")
        return 0 if job.status == "completed" else 2
    finally:
        db.close()


if __name__ == "__main__":
    sys.exit(main())
