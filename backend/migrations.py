"""
migrations.py — Migrations sûres et idempotentes pour CineBook

Ajoute les nouvelles colonnes utilisateur (profil, rôle, préférences) et les nouvelles
tables (viewing_history) sans jamais supprimer ni réinitialiser les données existantes.
Tous les comptes existants sans rôle reçoivent automatiquement le rôle 'USER'.
"""

from sqlalchemy import inspect, text
from sqlalchemy.engine import Engine
from database import Base, engine as default_engine


_USER_COLUMN_MIGRATIONS = [
    ("display_name", "VARCHAR(100)"),
    ("avatar_url", "VARCHAR(500)"),
    ("role", "VARCHAR(20) NOT NULL DEFAULT 'USER'"),
    ("is_active", "BOOLEAN NOT NULL DEFAULT 1"),
    ("token_version", "INTEGER NOT NULL DEFAULT 0"),
    ("preferred_genres", "JSON NOT NULL DEFAULT '[]'"),
    ("preferred_moods", "JSON NOT NULL DEFAULT '[]'"),
    ("preferred_atmospheres", "JSON NOT NULL DEFAULT '[]'"),
    ("updated_at", "DATETIME"),
]


def run_safe_migrations(target_engine: Engine = default_engine) -> None:
    """Exécute la création de tables manquantes et les migrations de colonnes sûres."""
    # 1. Créer d'abord toutes les tables inexistantes (ex: viewing_history)
    Base.metadata.create_all(bind=target_engine)

    # 2. Inspecter la table users existante et ajouter les colonnes manquantes
    inspector = inspect(target_engine)
    if "users" not in inspector.get_table_names():
        return

    existing_cols = {col["name"] for col in inspector.get_columns("users")}

    with target_engine.begin() as conn:
        for col_name, col_def in _USER_COLUMN_MIGRATIONS:
            if col_name not in existing_cols:
                conn.execute(text(f"ALTER TABLE users ADD COLUMN {col_name} {col_def}"))

        # 3. Normalisation sûre des lignes existantes (jamais d'élévation automatique vers ADMIN)
        conn.execute(
            text(
                "UPDATE users SET role = 'USER' "
                "WHERE role IS NULL OR TRIM(role) = '' OR role NOT IN ('USER', 'ADMIN')"
            )
        )
        conn.execute(text("UPDATE users SET is_active = 1 WHERE is_active IS NULL"))
        conn.execute(text("UPDATE users SET token_version = 0 WHERE token_version IS NULL"))
        conn.execute(text("UPDATE users SET preferred_genres = '[]' WHERE preferred_genres IS NULL"))
        conn.execute(text("UPDATE users SET preferred_moods = '[]' WHERE preferred_moods IS NULL"))
        conn.execute(
            text("UPDATE users SET preferred_atmospheres = '[]' WHERE preferred_atmospheres IS NULL")
        )
