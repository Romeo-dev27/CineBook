"""
conftest.py — Isolation de la base de données pour toute la suite backend.

`main.py` exécute les migrations et le seed à l'import : la variable DATABASE_URL doit
donc pointer vers la base de test AVANT le premier import de l'application. Ce module
est chargé par pytest avant les fichiers de test, et :

  - crée une base SQLite temporaire dédiée à la session de tests ;
  - OU, si CINEBOOK_TEST_DATABASE_URL est défini, utilise cette base PostgreSQL de test
    (uniquement locale et dont le nom contient « test » : jamais Neon ni la production) ;
  - vérifie que l'engine de l'application (database.engine) utilise bien cette base ;
  - supprime le répertoire temporaire à la fin de la session, même si des tests échouent
    (fixture teardown + filet atexit).

Le fichier cinebook.db réel n'est jamais ouvert par la suite de tests. La configuration
de production (backend/database.py, fichier .env) n'est pas modifiée : la surcharge ne
vaut que pour le processus pytest.
"""

import atexit
import os
import shutil
import sys
import tempfile
from pathlib import Path

import pytest

_TEST_DIR = Path(tempfile.mkdtemp(prefix="cinebook_tests_"))
_TEST_DB_FILE = _TEST_DIR / "cinebook_test.db"

_PG_TEST_URL = os.environ.get("CINEBOOK_TEST_DATABASE_URL", "").strip()


def _check_pg_test_url(url: str) -> None:
    """Garde-fou : les tests vident les tables, ils ne doivent viser qu'une base locale de test."""
    from sqlalchemy.engine import make_url

    parsed = make_url(url)
    if parsed.host not in ("localhost", "127.0.0.1", "::1") or "test" not in (parsed.database or ""):
        raise RuntimeError(
            "CINEBOOK_TEST_DATABASE_URL doit viser une base PostgreSQL LOCALE dont le nom contient « test »."
        )


# Doit être défini avant tout import de database / main / routes.
if _PG_TEST_URL:
    _check_pg_test_url(_PG_TEST_URL)
    os.environ["DATABASE_URL"] = _PG_TEST_URL
else:
    os.environ["DATABASE_URL"] = f"sqlite:///{_TEST_DB_FILE.as_posix()}"

# Même isolation pour les compteurs d'échecs de connexion (rate_limit.py).
os.environ["RATE_LIMIT_DB_PATH"] = str(_TEST_DIR / "rate_limit_test.sqlite3")

_cleaned_up = False


def _cleanup_test_database():
    """Libère l'engine puis supprime la base temporaire. Idempotent."""
    global _cleaned_up
    if _cleaned_up:
        return
    _cleaned_up = True
    database_module = sys.modules.get("database")
    if database_module is not None:
        if _PG_TEST_URL:
            try:
                database_module.Base.metadata.drop_all(database_module.engine)
            except Exception:
                pass
        database_module.engine.dispose()
    shutil.rmtree(_TEST_DIR, ignore_errors=True)


atexit.register(_cleanup_test_database)

# Vérification : l'engine de l'application doit pointer vers la base de test.
import database  # noqa: E402

if _PG_TEST_URL:
    if database.engine.dialect.name != "postgresql":
        raise RuntimeError("Isolation des tests échouée : l'engine n'est pas PostgreSQL.")
    import models  # noqa: E402,F401  (déclare toutes les tables)

    database.Base.metadata.drop_all(database.engine)  # base de test toujours repartie de zéro
else:
    _engine_path = Path(str(database.engine.url.database)).resolve()
    if _engine_path != _TEST_DB_FILE.resolve():
        _cleanup_test_database()
        raise RuntimeError(
            f"Isolation des tests échouée : engine vers {_engine_path} au lieu de {_TEST_DB_FILE}."
        )

# L'import de main crée le schéma et exécute le seed sur la base de test, quel que soit
# le fichier de test lancé seul (test_database.py n'importe pas l'application).
import main  # noqa: E402,F401


@pytest.fixture(scope="session", autouse=True)
def test_database():
    """Base SQLite temporaire partagée par la session. Nettoyée au teardown, même après échec."""
    try:
        yield _TEST_DB_FILE
    finally:
        _cleanup_test_database()


@pytest.fixture(autouse=True)
def _fresh_rate_limits():
    """Compteurs de limitation vides avant chaque test : les tests qui créent beaucoup de comptes
    depuis la même IP factice (« testclient ») ne se bloquent pas entre eux."""
    import rate_limit

    rate_limit.clear_all()
    yield
