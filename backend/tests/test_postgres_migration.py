"""
test_postgres_migration.py — Compatibilité PostgreSQL et outil de migration des données.

Les tests « communs » tournent avec SQLite (suite par défaut). Ceux marqués `pg` exigent une
vraie base PostgreSQL locale de test :

  CINEBOOK_TEST_DATABASE_URL=postgresql://utilisateur@127.0.0.1:5433/cinebook_test pytest

(voir backend/tests/conftest.py : seule une base locale dont le nom contient « test » est acceptée).
"""

import sqlite3
from pathlib import Path

import pytest
from sqlalchemy import create_engine, func, select, text
from sqlalchemy.orm import sessionmaker

import database
import migrate_data as md
from database import Base, SessionLocal, normalize_database_url, startup_lock
from migrations import run_safe_migrations
from models import Movie, User, ViewingHistoryItem, WatchlistItem
from seed_db import seed_database

pg_only = pytest.mark.skipif(not database.IS_POSTGRES, reason="nécessite PostgreSQL (CINEBOOK_TEST_DATABASE_URL)")


def _insert(conn, model, rows):
    """Une ligne à la fois : les lignes de test n'ont pas toutes les mêmes colonnes."""
    for row in rows:
        conn.execute(model.__table__.insert(), row)


HASH = "$argon2id$v=19$m=65536,t=3,p=4$c2VsZWw$aGFzaC1leGFjdC1hLWNvbnNlcnZlcg"


# ── Configuration ─────────────────────────────────────────────────────────────

@pytest.mark.parametrize("given,expected", [
    ("postgres://u:p@h/db?sslmode=require", "postgresql+psycopg://u:p@h/db?sslmode=require"),
    ("postgresql://u:p@h/db", "postgresql+psycopg://u:p@h/db"),
    ("postgresql+psycopg://u:p@h/db", "postgresql+psycopg://u:p@h/db"),
    ("sqlite:///./cinebook.db", "sqlite:///./cinebook.db"),
])
def test_normalize_database_url(given, expected):
    assert normalize_database_url(given) == expected


def test_startup_lock_est_reentrant_et_inoffensif():
    with startup_lock():
        with startup_lock():  # appel imbriqué : ne doit jamais bloquer
            assert True


def test_migration_is_active_compatible_avec_la_base(tmp_path):
    """Régression : « is_active = 1 » est refusé par PostgreSQL (booléen != entier)."""
    run_safe_migrations(database.engine)
    run_safe_migrations(database.engine)  # rejouable
    with database.engine.connect() as conn:
        assert conn.execute(text("SELECT COUNT(*) FROM users WHERE is_active IS NULL")).scalar() == 0


def test_seed_repete_sans_doublon():
    before = SessionLocal().query(Movie).count()
    seed_database()
    seed_database()
    with SessionLocal() as db:
        assert db.query(Movie).count() == before == 1000
        assert db.execute(select(func.count(func.distinct(Movie.id)))).scalar() == 1000


# ── Outil de migration (SQLite -> SQLite, sans PostgreSQL) ────────────────────

def test_tables_utilisateur_detectees_depuis_le_schema():
    assert md.user_table_names() == ["users", "viewing_history", "watchlist_items"]


def test_copie_conserve_ids_hash_roles_et_relations(tmp_path):
    src_engine = create_engine(f"sqlite:///{(tmp_path / 'src.db').as_posix()}")
    dst_engine = create_engine(f"sqlite:///{(tmp_path / 'dst.db').as_posix()}")
    for eng in (src_engine, dst_engine):
        run_safe_migrations(eng)
    with src_engine.begin() as conn:
        _insert(conn, Movie, [{"id": 7, "title": "A", "year": 2000}, {"id": 8, "title": "B", "year": 2001}])
        _insert(conn, User, [
            {"id": 42, "email": "a@x.fr", "hashed_password": HASH, "role": "ADMIN", "preferred_genres": ["Drame"]},
            {"id": 77, "email": "b@x.fr", "hashed_password": HASH + "2"},
        ])
        _insert(conn, WatchlistItem, [{"id": 5, "user_id": 42, "movie_id": 7, "status": "favorite", "notes": "n"}])
        _insert(conn, ViewingHistoryItem, [{"id": 9, "user_id": 77, "movie_id": 8}])
    with dst_engine.begin() as conn:  # le catalogue existe déjà dans la cible (seed)
        _insert(conn, Movie, [{"id": 7, "title": "A", "year": 2000}, {"id": 8, "title": "B", "year": 2001}])

    tables = md.tables_in_order(md.user_table_names())
    with src_engine.connect() as src, dst_engine.begin() as dst:
        assert md._missing_movies(src, dst) == set()
        counts = md.copy_tables(src, dst, tables)
    assert counts == {"users": 2, "viewing_history": 1, "watchlist_items": 1}
    with src_engine.connect() as src, dst_engine.connect() as dst:
        assert md.run_checks(src, dst, tables, sequences=False) == []
        row = dst.execute(select(User.__table__).where(User.__table__.c.id == 42)).one()
        assert row.hashed_password == HASH and row.role == "ADMIN" and row.preferred_genres == ["Drame"]


def test_verification_detecte_une_difference(tmp_path):
    a = create_engine(f"sqlite:///{(tmp_path / 'a.db').as_posix()}")
    b = create_engine(f"sqlite:///{(tmp_path / 'b.db').as_posix()}")
    for eng in (a, b):
        run_safe_migrations(eng)
        with eng.begin() as conn:
            _insert(conn, User, [{"id": 1, "email": "a@x.fr", "hashed_password": HASH}])
    with b.begin() as conn:
        conn.execute(text("UPDATE users SET hashed_password = 'autre'"))
    tables = md.tables_in_order(["users"])
    with a.connect() as ca, b.connect() as cb:
        assert md.verify_tables(ca, cb, tables)


def test_table_inconnue_dans_la_source_est_refusee(tmp_path):
    path = tmp_path / "src.db"
    engine = create_engine(f"sqlite:///{path.as_posix()}")
    run_safe_migrations(engine)
    with engine.begin() as conn:
        conn.execute(text("CREATE TABLE favoris_secrets (id INTEGER PRIMARY KEY)"))
    with engine.connect() as conn, pytest.raises(md.MigrationError):
        md.check_source_tables(conn)


def test_sauvegarde_sqlite_verifiee(tmp_path):
    path = tmp_path / "src.db"
    engine = create_engine(f"sqlite:///{path.as_posix()}")
    run_safe_migrations(engine)
    with engine.begin() as conn:
        _insert(conn, User, [{"id": 3, "email": "a@x.fr", "hashed_password": HASH}])
    engine.dispose()
    backup = md.backup_sqlite(path, tmp_path / "bk")
    assert backup.is_file() and (backup.parent / (backup.name + ".sha256")).is_file()
    assert not list((tmp_path / "bk").glob("*-wal"))
    assert sqlite3.connect(str(backup)).execute("SELECT email FROM users").fetchall() == [("a@x.fr",)]


def test_import_refuse_sans_postgresql():
    if database.IS_POSTGRES:
        pytest.skip("test pour SQLite uniquement")
    with pytest.raises(md.MigrationError):
        md.require_postgres()


# ── Avec une vraie base PostgreSQL ────────────────────────────────────────────

@pg_only
def test_pg_dialecte_et_types():
    with database.engine.connect() as conn:
        assert conn.execute(text("SELECT data_type FROM information_schema.columns "
                                 "WHERE table_name='users' AND column_name='is_active'")).scalar() == "boolean"
        assert conn.execute(text("SELECT data_type FROM information_schema.columns "
                                 "WHERE table_name='users' AND column_name='preferred_genres'")).scalar() == "json"


@pg_only
def test_pg_import_sequences_export_aller_retour(tmp_path):
    """SQLite -> PostgreSQL (ids conservés, séquences recalées, nouvel inscrit possible) -> SQLite."""
    pg = database.engine
    path = tmp_path / "src.db"
    src_engine = create_engine(f"sqlite:///{path.as_posix()}")
    run_safe_migrations(src_engine)
    with src_engine.begin() as conn:
        _insert(conn, User, [
            {"id": 100, "email": "mig1@x.fr", "hashed_password": HASH, "role": "ADMIN"},
            {"id": 205, "email": "mig2@x.fr", "hashed_password": HASH},
        ])
        _insert(conn, WatchlistItem, [{"id": 50, "user_id": 100, "movie_id": 335984, "status": "favorite"}])
        _insert(conn, ViewingHistoryItem, [{"id": 60, "user_id": 205, "movie_id": 335984}])
    src_engine.dispose()
    with SessionLocal() as db:  # comptes laissés par d'autres tests : l'import exige des tables vides
        db.query(User).delete()
        db.commit()
    try:
        md.cmd_import(path, dry_run=True, backup_dir=tmp_path / "bk")
        with pg.connect() as conn:
            assert conn.execute(select(func.count()).select_from(User.__table__).where(User.__table__.c.id.in_([100, 205]))).scalar() == 0
        md.cmd_import(path, dry_run=False, backup_dir=tmp_path / "bk")
        with pytest.raises(md.MigrationError):
            md.cmd_import(path, dry_run=False, backup_dir=tmp_path / "bk")  # table non vide : refusé

        with SessionLocal() as db:  # un nouvel inscrit reçoit un id libre (séquence recalée)
            fresh = User(email="apres@x.fr", hashed_password=HASH)
            db.add(fresh)
            db.commit()
            assert fresh.id > 205
            db.add(WatchlistItem(user_id=fresh.id, movie_id=335984))
            db.commit()

        out = tmp_path / "retour.db"
        md.cmd_export(out)
        rows = sqlite3.connect(str(out)).execute("SELECT id, email FROM users ORDER BY id").fetchall()
        assert (100, "mig1@x.fr") in rows and any(e == "apres@x.fr" for _, e in rows)
        assert sqlite3.connect(str(out)).execute("SELECT COUNT(*) FROM movies").fetchone()[0] == 1000
    finally:
        with SessionLocal() as db:
            db.query(User).delete()
            db.commit()


def test_count_sql_neutralise_les_guillemets_dans_un_nom_de_table():
    """Régression audit : le nom de table est entre guillemets, ses guillemets internes doublés."""
    from migrate_data import _count_sql

    assert _count_sql("movies") == 'SELECT COUNT(*) FROM "movies"'
    assert _count_sql('x"; DROP TABLE users; --') == 'SELECT COUNT(*) FROM "x""; DROP TABLE users; --"'
