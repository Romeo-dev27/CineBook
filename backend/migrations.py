"""
migrations.py — Migrations sûres et idempotentes pour CineBook

Ajoute les nouvelles colonnes utilisateur (profil, rôle, préférences) et les nouvelles
tables (viewing_history) sans jamais supprimer ni réinitialiser les données existantes.
Tous les comptes existants sans rôle reçoivent automatiquement le rôle 'USER'.
"""

from sqlalchemy import inspect, text
from sqlalchemy.engine import Connection, Engine
from database import Base, engine as default_engine, startup_lock
from search_utils import normalize_text


# SQLite n'ajoute qu'une colonne par instruction ; les instructions sont écrites en
# entier pour qu'aucun SQL ne soit assemblé à l'exécution.
_USER_COLUMN_MIGRATIONS = (
    ("display_name", "ALTER TABLE users ADD COLUMN display_name VARCHAR(100)"),
    ("avatar_url", "ALTER TABLE users ADD COLUMN avatar_url VARCHAR(500)"),
    ("role", "ALTER TABLE users ADD COLUMN role VARCHAR(20) NOT NULL DEFAULT 'USER'"),
    ("is_active", "ALTER TABLE users ADD COLUMN is_active BOOLEAN NOT NULL DEFAULT 1"),
    ("token_version", "ALTER TABLE users ADD COLUMN token_version INTEGER NOT NULL DEFAULT 0"),
    ("preferred_genres", "ALTER TABLE users ADD COLUMN preferred_genres JSON NOT NULL DEFAULT '[]'"),
    ("preferred_moods", "ALTER TABLE users ADD COLUMN preferred_moods JSON NOT NULL DEFAULT '[]'"),
    ("preferred_atmospheres", "ALTER TABLE users ADD COLUMN preferred_atmospheres JSON NOT NULL DEFAULT '[]'"),
    ("updated_at", "ALTER TABLE users ADD COLUMN updated_at DATETIME"),
)


# Nouveautés de la phase « performance API » : titre normalisé pour la recherche SQL,
# et index pour le tri / les filtres. « IF NOT EXISTS » rend chaque instruction rejouable.
_MOVIE_COLUMN_MIGRATIONS = (
    ("title_search", "ALTER TABLE movies ADD COLUMN title_search VARCHAR(255)"),
)

# Prise en charge des séries TV : uniquement des AJOUTS (colonnes, index). Aucune ligne de
# film n'est supprimée ni réécrite, hormis le remplissage des nouvelles colonnes vides.
# Retour en arrière : voir docs/SERIES_TV.md (supprimer les séries, puis les colonnes).
_SERIES_COLUMNS = (
    ("media_type", "VARCHAR(10) NOT NULL DEFAULT 'movie'"),
    ("tmdb_id", "INTEGER"),
    ("original_language", "VARCHAR(10)"),
    ("first_air_date", "VARCHAR(10)"),
    ("number_of_seasons", "INTEGER"),
    ("number_of_episodes", "INTEGER"),
    ("status", "VARCHAR(50)"),
    ("seasons", "JSON"),
)
_SERIES_INDEXES = (
    "CREATE INDEX IF NOT EXISTS ix_movies_media_type ON movies (media_type)",
    "CREATE UNIQUE INDEX IF NOT EXISTS uq_movies_media_type_tmdb_id ON movies (media_type, tmdb_id)",
)
_INDEX_MIGRATIONS = (
    "CREATE INDEX IF NOT EXISTS ix_movies_vote_average ON movies (vote_average)",
    "CREATE INDEX IF NOT EXISTS ix_movies_vote_count ON movies (vote_count)",
    "CREATE INDEX IF NOT EXISTS ix_movies_popularity ON movies (popularity)",
)


def _add_column(conn: Connection, statement: str) -> None:
    conn.execute(text(statement))


def _migrate_movies(target_engine: Engine) -> None:
    """Colonne title_search, remplissage des films qui n'en ont pas, index. Rejouable."""
    inspector = inspect(target_engine)
    if "movies" not in inspector.get_table_names():
        return
    existing_cols = {col["name"] for col in inspector.get_columns("movies")}

    with target_engine.begin() as conn:
        # Les ALTER TABLE ci-dessous ne concernent que d'anciennes bases SQLite :
        # une base PostgreSQL est toujours créée directement avec le schéma complet.
        for column, statement in _MOVIE_COLUMN_MIGRATIONS:
            if column not in existing_cols and target_engine.dialect.name == "sqlite":
                _add_column(conn, statement)
        for statement in _INDEX_MIGRATIONS:
            conn.execute(text(statement))

        # Seuls les films sans titre normalisé sont traités : au 2e démarrage, rien à faire.
        missing = conn.execute(
            text("SELECT id, title FROM movies WHERE title_search IS NULL")
        ).all()
        if missing:
            # Un seul appel « executemany » au lieu d'un aller-retour par film.
            conn.execute(
                text("UPDATE movies SET title_search = :s WHERE id = :i"),
                [{"s": normalize_text(title), "i": movie_id} for movie_id, title in missing],
            )


def _migrate_series_columns(target_engine: Engine) -> None:
    """Ajoute les colonnes « séries » à une table movies existante, puis remplit les films. Rejouable.

    Contrairement aux autres migrations, celle-ci concerne aussi PostgreSQL (Neon) : la base de
    production existe déjà, create_all() n'y ajoute pas de colonne à une table existante.
    « ADD COLUMN IF NOT EXISTS » (PostgreSQL) et le test préalable (SQLite) la rendent rejouable.
    """
    inspector = inspect(target_engine)
    if "movies" not in inspector.get_table_names():
        return
    existing_cols = {col["name"] for col in inspector.get_columns("movies")}
    is_postgres = target_engine.dialect.name == "postgresql"

    with target_engine.begin() as conn:
        for column, definition in _SERIES_COLUMNS:
            if column in existing_cols:
                continue
            if is_postgres:
                conn.execute(text(f"ALTER TABLE movies ADD COLUMN IF NOT EXISTS {column} {definition}"))
            else:
                conn.execute(text(f"ALTER TABLE movies ADD COLUMN {column} {definition}"))

        # Les films existants : type « movie », identifiant TMDb = identifiant interne.
        conn.execute(text("UPDATE movies SET media_type = 'movie' WHERE media_type IS NULL OR media_type = ''"))
        conn.execute(text("UPDATE movies SET tmdb_id = id WHERE tmdb_id IS NULL AND media_type = 'movie'"))
        for statement in _SERIES_INDEXES:
            conn.execute(text(statement))


def _migrate_import_jobs(target_engine: Engine) -> None:
    """Colonne « quantity » du suivi des imports (ajout seul, NULL pour les anciens). SQLite et PostgreSQL. Rejouable."""
    inspector = inspect(target_engine)
    if "catalog_import_jobs" not in inspector.get_table_names():
        return
    if "quantity" in {col["name"] for col in inspector.get_columns("catalog_import_jobs")}:
        return
    with target_engine.begin() as conn:
        if target_engine.dialect.name == "postgresql":
            conn.execute(text("ALTER TABLE catalog_import_jobs ADD COLUMN IF NOT EXISTS quantity INTEGER"))
        else:
            conn.execute(text("ALTER TABLE catalog_import_jobs ADD COLUMN quantity INTEGER"))


def run_safe_migrations(target_engine: Engine = default_engine) -> None:
    """Exécute la création de tables manquantes et les migrations de colonnes sûres.

    Verrou de démarrage : sous PostgreSQL, deux workers ne le font jamais en même temps.
    """
    with startup_lock(target_engine):
        _run_safe_migrations(target_engine)


def _run_safe_migrations(target_engine: Engine) -> None:
    # 1. Créer d'abord toutes les tables inexistantes (ex: viewing_history)
    Base.metadata.create_all(bind=target_engine)

    _migrate_movies(target_engine)
    _migrate_series_columns(target_engine)
    _migrate_import_jobs(target_engine)

    # 2. Inspecter la table users existante et ajouter les colonnes manquantes
    inspector = inspect(target_engine)
    if "users" not in inspector.get_table_names():
        return

    existing_cols = {col["name"] for col in inspector.get_columns("users")}

    with target_engine.begin() as conn:
        for column, statement in _USER_COLUMN_MIGRATIONS:
            if column not in existing_cols and target_engine.dialect.name == "sqlite":
                _add_column(conn, statement)

        # 3. Normalisation sûre des lignes existantes (jamais d'élévation automatique vers ADMIN)
        conn.execute(
            text(
                "UPDATE users SET role = 'USER' "
                "WHERE role IS NULL OR TRIM(role) = '' OR role NOT IN ('USER', 'ADMIN')"
            )
        )
        # Valeur liée (True) et non « 1 » : PostgreSQL refuse d'écrire un entier dans un booléen.
        conn.execute(text("UPDATE users SET is_active = :active WHERE is_active IS NULL"), {"active": True})
        conn.execute(text("UPDATE users SET token_version = 0 WHERE token_version IS NULL"))
        conn.execute(text("UPDATE users SET preferred_genres = '[]' WHERE preferred_genres IS NULL"))
        conn.execute(text("UPDATE users SET preferred_moods = '[]' WHERE preferred_moods IS NULL"))
        conn.execute(
            text("UPDATE users SET preferred_atmospheres = '[]' WHERE preferred_atmospheres IS NULL")
        )
