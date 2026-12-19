"""
test_promote_admin.py — Garde-fou PostgreSQL et comportement de promote_admin.py.

- Refus sans DATABASE_URL, et refus de SQLite (vérifiés sans jamais écrire en base).
- Compte inexistant : erreur explicite, aucune modification.
- Compte existant : seul son rôle (et is_active) change ; les autres comptes sont intacts.
- Les tests « PostgreSQL » ne tournent que si CINEBOOK_TEST_DATABASE_URL est défini
  (base locale de test, voir conftest.py) ; jamais Neon.
"""

import os
import subprocess
import sys
import uuid
from pathlib import Path

import pytest

from auth import hash_password
from database import SessionLocal, engine
from models import ROLE_ADMIN, ROLE_USER, User
from promote_admin import ensure_postgres_target, promote_or_create_admin

BACKEND_DIR = Path(__file__).resolve().parent.parent
IS_PG = engine.dialect.name == "postgresql"
# En PostgreSQL de test, le garde-fou est actif ; en SQLite on le désactive explicitement.
GUARD = {"require_postgres": IS_PG}


def _make_user(db, role=ROLE_USER):
    user = User(
        email=f"promo_{uuid.uuid4().hex[:10]}@example.com",
        hashed_password=hash_password("motdepasse-test-1"),
        display_name="Nom d'origine",
        role=role,
        is_active=True,
        preferred_genres=[],
        preferred_moods=[],
        preferred_atmospheres=[],
    )
    db.add(user)
    db.commit()
    db.refresh(user)
    return user


# --- Garde-fou (fonction pure : aucune base touchée) -----------------------------------

@pytest.mark.parametrize("missing", [None, "", "   "])
def test_refuses_when_database_url_is_missing(missing):
    with pytest.raises(PermissionError, match="DATABASE_URL"):
        ensure_postgres_target(missing, "postgresql")


def test_refuses_sqlite_even_if_url_is_set():
    with pytest.raises(PermissionError, match="sqlite"):
        ensure_postgres_target("sqlite:///./cinebook.db", "sqlite")


def test_accepts_postgresql_and_never_leaks_the_url():
    # URL fabriquée à l'exécution : aucun couple identifiant:mot de passe écrit en clair dans le dépôt.
    secret_url = "postgresql://" + "utilisateur" + ":" + "SECRET123" + "@hote-prive.example/db"
    label = ensure_postgres_target(secret_url, "postgresql")
    assert label == "PostgreSQL"
    for text in (secret_url, "SECRET123", "hote-prive"):
        assert text not in label


def test_error_messages_never_contain_the_url():
    secret_url = "sqlite:///C:/chemin/secret/SECRET456.db"
    with pytest.raises(PermissionError) as exc:
        ensure_postgres_target(secret_url, "sqlite")
    assert "SECRET456" not in str(exc.value)


# --- Script lancé pour de vrai, sur un fichier SQLite jetable --------------------------

def test_cli_refuses_sqlite_and_leaves_the_file_untouched(tmp_path):
    db_file = tmp_path / "jetable.db"
    env = {**os.environ, "DATABASE_URL": f"sqlite:///{db_file.as_posix()}"}
    result = subprocess.run(
        [sys.executable, str(BACKEND_DIR / "promote_admin.py"), "--email", "a@example.com", "--create"],
        env=env,
        capture_output=True,
        text=True,
        cwd=tmp_path,
        input="x\n",
    )
    assert result.returncode == 1
    assert "refus" in result.stderr.lower()
    assert "sqlite" in result.stderr.lower()
    assert str(db_file) not in result.stdout + result.stderr
    assert not db_file.exists() or db_file.stat().st_size == 0  # aucune table créée


# --- Comportement de la promotion ------------------------------------------------------

def test_unknown_email_gives_explicit_error_and_changes_nothing():
    db = SessionLocal()
    try:
        other = _make_user(db)
        other_id, count = other.id, db.query(User).count()
    finally:
        db.close()

    with pytest.raises(LookupError, match="Aucun compte trouvé"):
        promote_or_create_admin("inconnu_" + uuid.uuid4().hex[:8] + "@example.com", **GUARD)

    db = SessionLocal()
    try:
        assert db.query(User).count() == count
        assert db.get(User, other_id).role == ROLE_USER
    finally:
        db.close()


def test_promotion_changes_only_the_target_account():
    db = SessionLocal()
    try:
        target = _make_user(db)
        bystander = _make_user(db)
        admin_before = _make_user(db, role=ROLE_ADMIN)
        ids = (target.id, bystander.id, admin_before.id)
        snapshot = {
            u.id: (u.email, u.role, u.is_active, u.display_name, u.hashed_password, u.token_version)
            for u in db.query(User).all()
        }
        target_email = target.email
    finally:
        db.close()

    result = promote_or_create_admin(target_email.upper(), **GUARD)
    assert result.role == ROLE_ADMIN

    db = SessionLocal()
    try:
        after = {
            u.id: (u.email, u.role, u.is_active, u.display_name, u.hashed_password, u.token_version)
            for u in db.query(User).all()
        }
    finally:
        db.close()

    assert set(after) == set(snapshot)  # personne créé, personne supprimé
    changed = [uid for uid in snapshot if after[uid] != snapshot[uid]]
    assert changed == [ids[0]]
    # Pour la cible : seul le rôle diffère (mot de passe, nom, token_version inchangés).
    before_t, after_t = snapshot[ids[0]], after[ids[0]]
    assert [i for i in range(6) if before_t[i] != after_t[i]] == [1]
    assert after_t[1] == ROLE_ADMIN


def test_startup_corrections_never_create_an_admin():
    """Un rôle invalide devient USER (jamais ADMIN) pendant les corrections automatiques."""
    from sqlalchemy import text

    db = SessionLocal()
    try:
        target = _make_user(db)
        broken = _make_user(db)
        target_email, broken_id = target.email, broken.id
        db.execute(text("UPDATE users SET role = 'SUPERUSER' WHERE id = :i"), {"i": broken_id})
        db.commit()
    finally:
        db.close()

    promote_or_create_admin(target_email, **GUARD)

    db = SessionLocal()
    try:
        assert db.get(User, broken_id).role == ROLE_USER
    finally:
        db.close()


@pytest.mark.skipif(not IS_PG, reason="nécessite CINEBOOK_TEST_DATABASE_URL (PostgreSQL local de test)")
def test_guard_accepts_the_real_postgres_engine():
    assert ensure_postgres_target(os.getenv("DATABASE_URL"), engine.dialect.name) == "PostgreSQL"
