"""
migrate_data.py — Migration des données utilisateur SQLite <-> PostgreSQL (Neon)

Trois commandes (la base PostgreSQL est toujours celle de la variable DATABASE_URL ;
l'URL n'est jamais passée en argument ni affichée, pour ne pas fuiter le mot de passe) :

  import  : SQLite -> PostgreSQL. Ne copie QUE les données utilisateur (comptes, watchlists/
            favoris, historique). Le catalogue de 1 000 films est reconstruit par le seed :
            il n'est donc ni copié, ni dupliqué. Sauvegarde SQLite vérifiée avant toute écriture.
  export  : PostgreSQL -> nouveau fichier SQLite complet (retour arrière, nouvelles données
            créées depuis la migration comprises).
  verify  : compare une base SQLite et PostgreSQL (comptes de lignes, contenu, relations, séquences).

Usage (depuis la racine du dépôt) :
  DATABASE_URL=postgresql://...  python backend/migrate_data.py import --source cinebook.db --dry-run
  DATABASE_URL=postgresql://...  python backend/migrate_data.py import --source cinebook.db
  DATABASE_URL=postgresql://...  python backend/migrate_data.py export --output cinebook_retour.db
  DATABASE_URL=postgresql://...  python backend/migrate_data.py verify --source cinebook.db

« --dry-run » exécute toute la copie dans une transaction puis l'annule : rien n'est écrit.
Le script s'arrête avec un code d'erreur au moindre écart. Il n'efface jamais rien.
"""

import argparse
import hashlib
import sqlite3
import sys
from datetime import datetime
from pathlib import Path

_backend_dir = str(Path(__file__).resolve().parent)
if _backend_dir not in sys.path:
    sys.path.insert(0, _backend_dir)

from sqlalchemy import create_engine, event, func, inspect, select, text
from sqlalchemy.engine import Connection, Engine

import database
import models  # noqa: F401  (déclare toutes les tables dans Base.metadata)
from database import Base
from migrations import run_safe_migrations

BATCH_SIZE = 500
ROOT_DIR = Path(__file__).resolve().parent.parent


class MigrationError(Exception):
    """Erreur claire, affichée telle quelle à l'utilisateur."""


# ── Outils généraux ───────────────────────────────────────────────────────────

def user_table_names() -> list:
    """Tables contenant des données utilisateur, dans l'ordre de dépendance.

    Déduites du schéma (la table users et toute table qui la référence par clé étrangère),
    et non écrites en dur : une future table utilisateur serait migrée automatiquement.
    """
    names = {"users"}
    for table in Base.metadata.sorted_tables:
        if any(fk.column.table.name == "users" for fk in table.foreign_keys):
            names.add(table.name)
    return [t.name for t in Base.metadata.sorted_tables if t.name in names]


def tables_in_order(names) -> list:
    return [t for t in Base.metadata.sorted_tables if t.name in set(names)]


def make_sqlite_engine(path: Path, read_only: bool = False) -> Engine:
    if read_only:
        engine = create_engine(f"sqlite:///file:{path.resolve().as_posix()}?mode=ro&uri=true")
    else:
        engine = create_engine(f"sqlite:///{path.resolve().as_posix()}")

        @event.listens_for(engine, "connect")
        def _fk_on(dbapi_connection, _record):
            cur = dbapi_connection.cursor()
            cur.execute("PRAGMA foreign_keys=ON")
            cur.close()

    return engine


def require_postgres() -> Engine:
    if not database.IS_POSTGRES:
        raise MigrationError(
            "DATABASE_URL doit désigner une base PostgreSQL (postgresql://...). "
            "Rien n'a été fait."
        )
    return database.engine


def describe(engine: Engine) -> str:
    """Description sans mot de passe."""
    url = engine.url
    return f"{engine.dialect.name} ({url.host or url.database})"


def check_source_tables(src: Connection) -> None:
    """Refuse une base source qui contiendrait une table inconnue : rien ne doit être oublié."""
    known = set(Base.metadata.tables)
    present = {t for t in inspect(src).get_table_names() if not t.startswith("sqlite_")}
    unknown = present - known
    if unknown:
        raise MigrationError(
            f"Tables inconnues dans la base source : {sorted(unknown)}. "
            "Elles pourraient contenir des données utilisateur ; arrêt par prudence."
        )


# ── Sauvegarde SQLite vérifiée ────────────────────────────────────────────────

def _count_sql(table_name: str) -> str:
    """Requête COUNT d'une table dont le nom vient de sqlite_master (jamais d'une saisie).

    Un nom de table ne peut pas être un paramètre SQL ; on le met donc entre guillemets en
    doublant les guillemets internes, ce qui neutralise toute tentative d'injection.
    """
    return 'SELECT COUNT(*) FROM "' + table_name.replace('"', '""') + '"'


def _sqlite_counts(path: Path) -> dict:
    uri = f"file:{path.resolve().as_posix()}?mode=ro"
    con = sqlite3.connect(uri, uri=True)
    try:
        tables = [r[0] for r in con.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")]
        return {t: con.execute(_count_sql(t)).fetchone()[0] for t in sorted(tables)}
    finally:
        con.close()


def backup_sqlite(source: Path, backup_dir: Path) -> Path:
    """Copie cohérente (API de sauvegarde SQLite) puis vérification : intégrité + comptes + SHA-256."""
    backup_dir.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    target = backup_dir / f"cinebook-avant-migration-{stamp}.db"
    if target.exists():
        raise MigrationError(f"La sauvegarde existe déjà : {target}")

    src = sqlite3.connect(f"file:{source.resolve().as_posix()}?mode=ro", uri=True)
    dst = sqlite3.connect(str(target))
    try:
        src.backup(dst)
        # Fichier unique et autonome : sans WAL, le SHA-256 couvre bien toutes les données.
        dst.execute("PRAGMA journal_mode=DELETE")
    finally:
        dst.close()
        src.close()

    check = sqlite3.connect(f"file:{target.as_posix()}?mode=ro", uri=True)
    try:
        verdict = check.execute("PRAGMA integrity_check").fetchone()[0]
    finally:
        check.close()
    if verdict != "ok":
        raise MigrationError(f"Sauvegarde corrompue ({verdict}) : {target}")
    if _sqlite_counts(source) != _sqlite_counts(target):
        raise MigrationError("La sauvegarde ne contient pas les mêmes nombres de lignes que la source.")

    digest = hashlib.sha256(target.read_bytes()).hexdigest()
    (target.parent / (target.name + ".sha256")).write_text(f"{digest}  {target.name}\n", encoding="utf-8")
    print(f"💾 Sauvegarde vérifiée : {target}\n   SHA-256 : {digest}")
    return target


# ── Copie ─────────────────────────────────────────────────────────────────────

def _fill_default(column, value):
    """Remplace un NULL hérité d'une ancienne base par la valeur par défaut du modèle."""
    if value is not None or column.nullable:
        return value
    default = column.default
    if default is None:
        return value
    if default.is_scalar:
        return default.arg
    if default.is_callable:
        return default.arg(None)
    return value


def copy_tables(src: Connection, dst: Connection, tables) -> dict:
    """Copie les lignes (ids, hash de mot de passe et dates inclus, rien n'est recalculé)."""
    copied = {}
    src_inspector = inspect(src)
    for table in tables:
        if table.name not in src_inspector.get_table_names():
            copied[table.name] = 0
            continue
        src_cols = {c["name"] for c in src_inspector.get_columns(table.name)}
        model_cols = {c.name for c in table.columns}
        if src_cols - model_cols:
            raise MigrationError(
                f"Colonnes inconnues dans {table.name} : {sorted(src_cols - model_cols)}. Arrêt par prudence."
            )
        columns = [c for c in table.columns if c.name in src_cols]
        pk = [c for c in table.primary_key.columns]
        result = src.execute(select(*columns).order_by(*pk))
        total = 0
        while True:
            rows = result.fetchmany(BATCH_SIZE)
            if not rows:
                break
            payload = [
                {c.name: _fill_default(c, v) for c, v in zip(columns, row)} for row in rows
            ]
            dst.execute(table.insert(), payload)
            total += len(rows)
        copied[table.name] = total
        print(f"   • {table.name:<24} {total:>6} ligne(s) copiée(s)")
    return copied


def fix_sequences(conn: Connection) -> None:
    """Recale chaque compteur d'identifiants PostgreSQL juste après le plus grand id copié."""
    for table in Base.metadata.sorted_tables:
        pk = list(table.primary_key.columns)
        if len(pk) != 1 or pk[0].name != "id":
            continue
        conn.execute(
            text(
                f"SELECT setval(pg_get_serial_sequence('\"{table.name}\"', 'id'), "
                f"COALESCE((SELECT MAX(id) FROM \"{table.name}\"), 0) + 1, false)"
            )
        )


# ── Vérifications ─────────────────────────────────────────────────────────────

def _rows(conn: Connection, table):
    pk = list(table.primary_key.columns)
    return [tuple(r) for r in conn.execute(select(*table.columns).order_by(*pk))]


def verify_tables(src: Connection, dst: Connection, tables) -> list:
    """Compare ligne par ligne. Renvoie la liste des écarts (vide = identique)."""
    problems = []
    for table in tables:
        a, b = _rows(src, table), _rows(dst, table)
        if len(a) != len(b):
            problems.append(f"{table.name} : {len(a)} ligne(s) source contre {len(b)} cible.")
        elif a != b:
            bad = next(i for i, (x, y) in enumerate(zip(a, b)) if x != y)
            problems.append(f"{table.name} : contenu différent (première différence : ligne {bad + 1}).")
        else:
            print(f"   ✔ {table.name:<24} {len(a):>6} ligne(s) identiques")
    return problems


def verify_relations(conn: Connection) -> list:
    """Aucune watchlist/historique ne doit pointer vers un compte ou un film inexistant."""
    problems = []
    for table in tables_in_order(user_table_names()):
        for fk in table.foreign_keys:
            parent = fk.column.table
            orphans = conn.execute(
                select(func.count()).select_from(table).where(
                    table.c[fk.parent.name].is_not(None),
                    ~table.c[fk.parent.name].in_(select(fk.column)),
                )
            ).scalar()
            if orphans:
                problems.append(f"{table.name}.{fk.parent.name} : {orphans} ligne(s) orpheline(s) vers {parent.name}.")
    return problems


def verify_sequences(conn: Connection) -> list:
    """La prochaine valeur de chaque compteur doit dépasser le plus grand id existant."""
    problems = []
    for table in Base.metadata.sorted_tables:
        pk = list(table.primary_key.columns)
        if len(pk) != 1 or pk[0].name != "id":
            continue
        seq = conn.execute(text("SELECT pg_get_serial_sequence(:t, 'id')"), {"t": f'"{table.name}"'}).scalar()
        last, called = conn.execute(text(f"SELECT last_value, is_called FROM {seq}")).one()
        next_value = last + 1 if called else last
        max_id = conn.execute(select(func.coalesce(func.max(table.c.id), 0))).scalar()
        if next_value <= max_id:
            problems.append(f"Séquence de {table.name} : prochain id {next_value} <= id max {max_id}.")
    return problems


def run_checks(src: Connection, dst: Connection, tables, sequences: bool) -> list:
    problems = verify_tables(src, dst, tables)
    problems += verify_relations(dst)
    if sequences:
        problems += verify_sequences(dst)
    return problems


# ── Commandes ─────────────────────────────────────────────────────────────────

def _fail_if_problems(problems: list) -> None:
    if problems:
        raise MigrationError("ÉCARTS DÉTECTÉS :\n  - " + "\n  - ".join(problems))


def cmd_import(source: Path, dry_run: bool, backup_dir: Path) -> None:
    pg = require_postgres()
    if not source.is_file():
        raise MigrationError(f"Fichier SQLite introuvable : {source}")
    sqlite_engine = make_sqlite_engine(source, read_only=True)
    names = user_table_names()
    tables = tables_in_order(names)
    print(f"Source : {source}\nCible  : {describe(pg)}\nTables utilisateur : {', '.join(names)}")

    with sqlite_engine.connect() as src:
        check_source_tables(src)

    if not dry_run:
        backup_sqlite(source, backup_dir)

    run_safe_migrations(pg)  # crée les tables manquantes (jamais de suppression)
    with sqlite_engine.connect() as src, pg.connect() as dst:
        if dst.execute(select(func.count()).select_from(models.Movie)).scalar() == 0:
            raise MigrationError(
                "Le catalogue est vide dans PostgreSQL. Lance d'abord le seed : "
                "DATABASE_URL=... python backend/seed_db.py"
            )
        for table in tables:
            if dst.execute(select(func.count()).select_from(table)).scalar():
                raise MigrationError(
                    f"La table {table.name} n'est pas vide dans PostgreSQL : "
                    "import refusé (aucun doublon, aucun écrasement)."
                )
        missing = _missing_movies(src, dst)
        if missing:
            raise MigrationError(f"Films inconnus du catalogue PostgreSQL (ids) : {sorted(missing)[:20]}")

        print("📥 Copie (une seule transaction) :")
        try:
            copy_tables(src, dst, tables)
            if not dry_run:  # setval n'est pas annulé par un rollback : on n'y touche pas en simulation
                fix_sequences(dst)
            problems = run_checks(src, dst, tables, sequences=not dry_run)
            _fail_if_problems(problems)
        except Exception:
            dst.rollback()
            raise
        if dry_run:
            dst.rollback()
            print("\n🧪 Simulation terminée : tout est cohérent, rien n'a été écrit (transaction annulée).")
            return
        dst.commit()

    print("\n🔎 Vérification finale (nouvelle connexion) :")
    with sqlite_engine.connect() as src, pg.connect() as dst:
        _fail_if_problems(run_checks(src, dst, tables, sequences=True))
    print("\n✅ Migration terminée et vérifiée.")


def _missing_movies(src: Connection, dst: Connection) -> set:
    """Ids de films cités par les watchlists/historiques mais absents du catalogue cible."""
    wanted = set()
    for table in tables_in_order(user_table_names()):
        if "movie_id" in table.c and table.name in inspect(src).get_table_names():
            wanted |= {r[0] for r in src.execute(select(table.c.movie_id).distinct())}
    existing = {r[0] for r in dst.execute(select(models.Movie.id))}
    return wanted - existing


def cmd_export(output: Path) -> None:
    pg = require_postgres()
    if output.exists():
        raise MigrationError(f"{output} existe déjà : choisis un autre nom (jamais d'écrasement).")
    out_engine = make_sqlite_engine(output)
    run_safe_migrations(out_engine)
    tables = list(Base.metadata.sorted_tables)
    print(f"Source : {describe(pg)}\nSortie : {output}\n📤 Copie de toutes les tables :")
    try:
        with pg.connect() as src, out_engine.begin() as dst:
            copy_tables(src, dst, tables)
        print("\n🔎 Vérification :")
        with pg.connect() as src, out_engine.connect() as dst:
            _fail_if_problems(run_checks(src, dst, tables, sequences=False))
        with out_engine.connect() as con:
            verdict = con.execute(text("PRAGMA integrity_check")).scalar()
        if verdict != "ok":
            raise MigrationError(f"Fichier SQLite exporté corrompu : {verdict}")
    except Exception:
        out_engine.dispose()
        output.unlink(missing_ok=True)  # supprime uniquement le fichier incomplet créé par cette commande
        raise
    out_engine.dispose()
    print(
        f"\n✅ Export terminé : {output}\n"
        "Retour à SQLite : retire DATABASE_URL (ou mets sqlite:///./cinebook.db) et place ce fichier "
        "comme cinebook.db à la racine du dépôt."
    )


def cmd_verify(source: Path) -> None:
    pg = require_postgres()
    if not source.is_file():
        raise MigrationError(f"Fichier SQLite introuvable : {source}")
    tables = tables_in_order(user_table_names())
    with make_sqlite_engine(source, read_only=True).connect() as src, pg.connect() as dst:
        _fail_if_problems(run_checks(src, dst, tables, sequences=True))
    print("\n✅ Les données utilisateur sont identiques.")


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Migration des données CineBook SQLite <-> PostgreSQL")
    sub = parser.add_subparsers(dest="command", required=True)
    p_imp = sub.add_parser("import", help="SQLite -> PostgreSQL (données utilisateur)")
    p_imp.add_argument("--source", type=Path, required=True)
    p_imp.add_argument("--dry-run", action="store_true")
    p_imp.add_argument("--backup-dir", type=Path, default=ROOT_DIR / "backups")
    p_exp = sub.add_parser("export", help="PostgreSQL -> nouveau fichier SQLite (retour arrière)")
    p_exp.add_argument("--output", type=Path, required=True)
    p_ver = sub.add_parser("verify", help="Compare SQLite et PostgreSQL")
    p_ver.add_argument("--source", type=Path, required=True)
    args = parser.parse_args(argv)

    try:
        if args.command == "import":
            cmd_import(args.source, args.dry_run, args.backup_dir)
        elif args.command == "export":
            cmd_export(args.output)
        else:
            cmd_verify(args.source)
    except MigrationError as exc:
        print(f"\n❌ {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
