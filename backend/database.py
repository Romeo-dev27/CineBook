"""
database.py — Configuration de la base de données avec SQLAlchemy 2.0

Deux bases sont prises en charge, choisies par la variable DATABASE_URL :
  - SQLite (défaut, développement et tests) : activation des clés étrangères (PRAGMA foreign_keys=ON) ;
  - PostgreSQL (production, ex. Neon) : pilote psycopg v3, SSL, pool de connexions prudent.

Fournit aussi la fabrique de sessions (SessionLocal), la classe de base déclarative (Base)
et un verrou de démarrage (startup_lock) qui évite que deux workers préparent la base en même temps.
"""

import os
import threading
from contextlib import contextmanager
from pathlib import Path
from dotenv import load_dotenv
from sqlalchemy import create_engine, event, text
from sqlalchemy.orm import declarative_base, sessionmaker

# Charge les variables d'environnement depuis le .env à la racine ou dans backend
ROOT_DIR = Path(__file__).resolve().parent.parent
load_dotenv(ROOT_DIR / ".env")
load_dotenv(Path(__file__).resolve().parent / ".env")

def normalize_database_url(url: str) -> str:
    """Rend une URL PostgreSQL utilisable avec le pilote psycopg v3.

    Les hébergeurs fournissent souvent « postgres:// » ou « postgresql:// » : SQLAlchemy
    chercherait alors l'ancien pilote psycopg2, qui n'est pas installé. Les autres URL
    (SQLite, ou pilote déjà précisé) sont renvoyées inchangées.
    """
    url = url.strip()
    for prefix in ("postgres://", "postgresql://"):
        if url.startswith(prefix):
            return "postgresql+psycopg://" + url[len(prefix):]
    return url


_env_db_url = os.getenv("DATABASE_URL")
if _env_db_url:
    _env_db_url = normalize_database_url(_env_db_url)
if not _env_db_url or _env_db_url == "sqlite:///./cinebook.db":
    # Assure un chemin absolu vers cinebook.db pour éviter la création d'une DB vide
    # selon le répertoire d'exécution (root vs backend)
    db_path = ROOT_DIR / "cinebook.db"
    if not db_path.exists() and (Path(__file__).resolve().parent / "cinebook.db").exists():
        db_path = Path(__file__).resolve().parent / "cinebook.db"
    DATABASE_URL = f"sqlite:///{db_path}"
elif _env_db_url.startswith("sqlite:///./"):
    rel_path = _env_db_url.replace("sqlite:///./", "")
    db_path = ROOT_DIR / rel_path
    if not db_path.exists() and (Path(__file__).resolve().parent / rel_path).exists():
        db_path = Path(__file__).resolve().parent / rel_path
    DATABASE_URL = f"sqlite:///{db_path}"
else:
    DATABASE_URL = _env_db_url

IS_SQLITE = DATABASE_URL.startswith("sqlite")
IS_POSTGRES = DATABASE_URL.startswith("postgresql")


def _engine_options() -> dict:
    """Options du moteur selon la base visée."""
    if IS_SQLITE:
        # check_same_thread=False permet à FastAPI d'utiliser la session sur différents threads
        return {"connect_args": {"check_same_thread": False}}
    if IS_POSTGRES:
        return {
            # Neon coupe les connexions de sa base endormie (après 5 min d'inactivité) :
            # on teste chaque connexion avant de s'en servir, et on les renouvelle souvent.
            "pool_pre_ping": True,
            "pool_recycle": 300,
            # 2 workers × (5 + 5) = 20 connexions au maximum, très en dessous de la limite de Neon.
            "pool_size": 5,
            "max_overflow": 5,
            # Le pooler de Neon (PgBouncer) partage les connexions entre clients : on évite
            # les requêtes préparées côté serveur, qui peuvent s'y mélanger.
            "connect_args": {"prepare_threshold": None},
        }
    return {}


# Création du moteur
engine = create_engine(DATABASE_URL, echo=False, **_engine_options())

# ⚠️ Bonnes pratiques SQLite : activer obligatoirement la vérification des clés étrangères
# Par défaut, SQLite désactive les clés étrangères pour des raisons de compatibilité historique.
# WAL est indispensable ici : uvicorn tourne avec 2 processus workers qui partagent le même
# fichier, et le mode "delete" par défaut bloque toute écriture concurrente.
@event.listens_for(engine, "connect")
def set_sqlite_pragma(dbapi_connection, connection_record):
    if DATABASE_URL.startswith("sqlite"):
        cursor = dbapi_connection.cursor()
        cursor.execute("PRAGMA foreign_keys=ON")
        cursor.execute("PRAGMA journal_mode=WAL")
        cursor.execute("PRAGMA busy_timeout=5000")
        cursor.close()

SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

Base = declarative_base()

_startup_state = threading.local()


@contextmanager
def startup_lock(target_engine=None):
    """Verrou de démarrage : un seul processus à la fois prépare la base (tables + seed).

    Avec PostgreSQL, uvicorn lance 2 workers qui créeraient les mêmes tables en même temps
    (l'un des deux échouerait). On utilise un verrou « advisory » de PostgreSQL, tenu pendant
    une transaction : il est libéré automatiquement à la fin, même en cas de plantage.
    Avec SQLite, le verrou du fichier suffit : ce verrou ne fait rien.
    Réentrant : un appel imbriqué dans le même thread ne bloque pas.
    """
    target = target_engine or engine
    if target.dialect.name != "postgresql" or getattr(_startup_state, "held", False):
        yield
        return
    _startup_state.held = True
    try:
        with target.connect() as lock_conn:
            lock_conn.execute(text("SELECT pg_advisory_xact_lock(:key)"), {"key": 7_240_618})
            try:
                yield
            finally:
                lock_conn.rollback()  # termine la transaction, donc libère le verrou
    finally:
        _startup_state.held = False


def get_db():
    """Générateur de session pour l'injection de dépendances FastAPI (Jalon 3)."""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
