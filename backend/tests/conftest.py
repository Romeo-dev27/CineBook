"""
conftest.py — Isolation de la base de données pour toute la suite backend.

`main.py` exécute les migrations et le seed à l'import : la variable DATABASE_URL doit
donc pointer vers la base de test AVANT le premier import de l'application. Ce module
est chargé par pytest avant les fichiers de test, et :

  - crée une base SQLite temporaire dédiée à la session de tests ;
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

# Doit être défini avant tout import de database / main / routes.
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
        database_module.engine.dispose()
    shutil.rmtree(_TEST_DIR, ignore_errors=True)


atexit.register(_cleanup_test_database)

# Vérification : l'engine de l'application doit pointer vers la base de test.
import database  # noqa: E402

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
