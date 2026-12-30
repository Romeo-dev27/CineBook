"""
series_service.py — Sélection et importation en masse de séries TMDb

Choisit des séries variées (classiques, populaires, récentes, plusieurs langues et genres)
via /discover/tv, puis les ajoute une par une avec import_series_from_tmdb (le même code que
l'import d'une seule série depuis l'interface ADMIN : pas de second système).

Propriétés voulues :
  - idempotent : une série déjà présente est comptée « ignorée », jamais dupliquée ;
  - reprenable : relancer après une interruption continue là où la base en est restée,
    car chaque série est enregistrée (commit) dès qu'elle est importée ;
  - borné : on s'arrête dès que le catalogue contient `target` séries, même si TMDb a changé ;
  - suivi : la progression est écrite dans la table catalog_import_jobs (visible dans ADMIN).
"""

import logging
import threading
import time
from contextlib import contextmanager
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterator, List, Optional, Set

from sqlalchemy import func, text
from sqlalchemy.orm import Session

from catalog_service import MovieAlreadyExistsError, import_series_from_tmdb
from models import (
    IMPORT_COMPLETED,
    IMPORT_FAILED,
    IMPORT_INTERRUPTED,
    IMPORT_RUNNING,
    MEDIA_TV,
    CatalogImportJob,
    Movie,
)
from tmdb_importer import TmdbIntegrationError, discover_tmdb_tv

logger = logging.getLogger("cinebook.series")

DEFAULT_TARGET = 1000
MAX_TARGET = 2000
MAX_PAGES_PER_BUCKET = 25          # 25 pages x 20 séries : borne dure, jamais de boucle infinie
MAX_CONSECUTIVE_FAILURES = 10      # TMDb semble hors service : on s'arrête proprement
STALE_AFTER = timedelta(minutes=5)  # un import « en cours » sans signe de vie depuis 5 min est mort
PAUSE_BETWEEN_SERIES = 0.1         # secondes : reste très en dessous des limites de TMDb
SAVE_EVERY_SKIPPED = 20            # une page TMDb

# Talk-shows et journaux télévisés ne sont pas des « séries » au sens de CineBook.
EXCLUDED_GENRES = "10763,10767"

_creation_lock = threading.Lock()


@dataclass(frozen=True)
class Bucket:
    """Un critère de sélection : « jusqu'à `quota` séries qui correspondent à `params` »."""

    name: str
    quota: int
    params: Dict[str, Any] = field(default_factory=dict)


def _quality(sort_by: str, min_votes: int, **extra: Any) -> Dict[str, Any]:
    params: Dict[str, Any] = {"sort_by": sort_by, "vote_count.gte": min_votes, "without_genres": EXCLUDED_GENRES}
    params.update(extra)
    return params


# Ordre = priorité. Les quotas additionnés dépassent la cible : le catalogue s'arrête à `target`,
# et le dernier critère (« complément ») comble ce qui manquerait si TMDb en renvoie moins.
SELECTION_PLAN: List[Bucket] = [
    Bucket("Classiques les mieux notées", 130, _quality("vote_average.desc", 1500)),
    Bucket("Populaires du moment", 110, _quality("popularity.desc", 300)),
    Bucket("Récentes (depuis 2022)", 110, _quality("popularity.desc", 100, **{"first_air_date.gte": "2022-01-01"})),
    Bucket("Anciennes (avant 2005)", 70, _quality("vote_count.desc", 300, **{"first_air_date.lte": "2004-12-31"})),
    Bucket("Animation", 50, _quality("vote_count.desc", 200, with_genres="16")),
    Bucket("Documentaires", 30, _quality("vote_count.desc", 80, with_genres="99")),
    Bucket("Policier et crime", 30, _quality("vote_count.desc", 200, with_genres="80")),
    Bucket("Comédie", 30, _quality("vote_count.desc", 200, with_genres="35")),
    Bucket("Science-fiction et fantasy", 40, _quality("vote_count.desc", 200, with_genres="10765")),
    Bucket("Mystère", 20, _quality("vote_count.desc", 150, with_genres="9648")),
    Bucket("Séries françaises", 45, _quality("vote_count.desc", 60, with_original_language="fr")),
    Bucket("Animes et séries japonaises", 50, _quality("vote_count.desc", 100, with_original_language="ja")),
    Bucket("Séries coréennes", 40, _quality("vote_count.desc", 80, with_original_language="ko")),
    Bucket("Séries espagnoles", 30, _quality("vote_count.desc", 60, with_original_language="es")),
    Bucket("Séries allemandes", 25, _quality("vote_count.desc", 60, with_original_language="de")),
    Bucket("Séries italiennes", 15, _quality("vote_count.desc", 40, with_original_language="it")),
    Bucket("Séries turques", 15, _quality("vote_count.desc", 40, with_original_language="tr")),
    Bucket("Séries indiennes", 15, _quality("vote_count.desc", 30, with_original_language="hi")),
    Bucket("Séries chinoises", 15, _quality("vote_count.desc", 30, with_original_language="zh")),
    Bucket("Séries portugaises", 10, _quality("vote_count.desc", 30, with_original_language="pt")),
    Bucket("Séries nordiques", 25, _quality("vote_count.desc", 50, **{"with_original_language": "sv|da|no|fi"})),
    Bucket("Complément (les plus votées)", 1000, _quality("vote_count.desc", 150)),
]


def is_usable(item: Dict[str, Any]) -> bool:
    """Données minimales pour une fiche présentable (série ou film) : titre, synopsis et affiche."""
    return bool(
        item.get("id")
        and (item.get("name") or item.get("original_name") or item.get("title") or item.get("original_title"))
        and (item.get("overview") or "").strip()
        and item.get("poster_path")
    )


def _bucket_candidates(
    bucket: Bucket,
    seen: Set[int],
    target: int,
    discover: Callable[[Dict[str, Any], int], Dict[str, Any]],
) -> Iterator[Dict[str, Any]]:
    """Séries nouvelles d'un seul lot du plan, page après page, dans la limite du quota."""
    taken = 0
    for page in range(1, MAX_PAGES_PER_BUCKET + 1):
        data = discover(bucket.params, page)
        results = data.get("results") or []
        for item in results:
            if taken >= bucket.quota or len(seen) >= target:
                return
            tmdb_id = item.get("id")
            if tmdb_id in seen or not is_usable(item):
                continue
            seen.add(tmdb_id)
            taken += 1
            yield {**item, "_bucket": bucket.name}
        if taken >= bucket.quota or len(seen) >= target:
            return
        if page >= int(data.get("total_pages") or 1) or not results:
            return


def iter_candidates(
    target: int,
    plan: Optional[List[Bucket]] = None,
    discover: Callable[[Dict[str, Any], int], Dict[str, Any]] = discover_tmdb_tv,
) -> Iterator[Dict[str, Any]]:
    """Séries à importer, sans doublon, dans l'ordre du plan, jusqu'à `target` au maximum."""
    seen: Set[int] = set()
    for bucket in plan or SELECTION_PLAN:
        if len(seen) >= target:
            return
        yield from _bucket_candidates(bucket, seen, target, discover)


# ── Suivi de la progression ───────────────────────────────────────────────────

def _now() -> datetime:
    return datetime.now(timezone.utc)


def count_titles(db: Session, media_type: str) -> int:
    return db.query(func.count(Movie.id)).filter(Movie.media_type == media_type).scalar() or 0


def count_series(db: Session) -> int:
    return count_titles(db, MEDIA_TV)


def expire_stale_jobs(db: Session) -> None:
    """Un import « en cours » dont plus rien ne bouge (serveur redémarré) devient « interrompu »."""
    limit = _now() - STALE_AFTER
    for job in db.query(CatalogImportJob).filter(CatalogImportJob.status == IMPORT_RUNNING).all():
        updated = job.updated_at if job.updated_at.tzinfo else job.updated_at.replace(tzinfo=timezone.utc)
        if updated < limit:
            job.status = IMPORT_INTERRUPTED
            job.message = "Import interrompu (serveur arrêté). Relancez-le pour reprendre."
            job.finished_at = _now()
    db.commit()


def get_running_job(db: Session) -> Optional[CatalogImportJob]:
    expire_stale_jobs(db)
    return db.query(CatalogImportJob).filter(CatalogImportJob.status == IMPORT_RUNNING).first()


@contextmanager
def job_creation_lock(db: Session) -> Iterator[None]:
    """Rend « vérifier qu'aucun import ne tourne, puis en créer un » indivisible.

    Sans lui, deux clics simultanés pourraient lancer deux imports. Le verrou Python protège un
    processus ; sous PostgreSQL, un verrou « advisory » couvre aussi le second worker. Il est tenu
    par une connexion séparée car get_running_job et create_job font leurs propres commits.
    """
    with _creation_lock:
        bind = db.get_bind()
        if bind.dialect.name != "postgresql":
            yield
            return
        with bind.connect() as conn:
            conn.execute(text("SELECT pg_advisory_xact_lock(:key)"), {"key": 7_240_619})
            try:
                yield
            finally:
                conn.rollback()  # termine la transaction, donc libère le verrou


def create_job(
    db: Session, target: int, media_type: str = MEDIA_TV, quantity: Optional[int] = None
) -> CatalogImportJob:
    job = CatalogImportJob(
        media_type=media_type,
        status=IMPORT_RUNNING,
        target=target,
        quantity=quantity,
        message="Sélection des titres sur TMDb…",
    )
    db.add(job)
    db.commit()
    db.refresh(job)
    return job


def _progress_message(item: Dict[str, Any], job: CatalogImportJob) -> str:
    return f"{item.get('_bucket', 'Import en cours')} — {job.imported} ajoutés, {job.skipped} déjà présents"


def _save(db: Session, job: CatalogImportJob, message: Optional[str] = None) -> None:
    if message is not None:
        job.message = message[:500]
    job.updated_at = _now()
    db.commit()


def run_series_import(
    db: Session,
    job_id: int,
    target: int = DEFAULT_TARGET,
    with_palette: bool = True,
    candidates: Optional[Iterator[Dict[str, Any]]] = None,
    pause: Optional[float] = None,
    on_progress: Optional[Callable[[CatalogImportJob], None]] = None,
) -> CatalogImportJob:
    """Importe les séries sélectionnées jusqu'à ce que le catalogue en contienne `target`."""
    return run_import_job(
        db,
        job_id,
        candidates=candidates if candidates is not None else iter_candidates(target),
        import_one=lambda tmdb_id: import_series_from_tmdb(db, tmdb_id, with_palette=with_palette),
        is_done=lambda job: count_series(db) >= target,
        pause=pause,
        on_progress=on_progress,
    )


def _finish(db: Session, job: CatalogImportJob, status: str, message: str) -> CatalogImportJob:
    job.status = status
    job.finished_at = _now()
    _save(db, job, message)
    return job


def run_import_job(
    db: Session,
    job_id: int,
    candidates: Iterator[Dict[str, Any]],
    import_one: Callable[[int], Any],
    is_done: Callable[[CatalogImportJob], bool],
    exhausted_note: str = "",
    pause: Optional[float] = None,
    on_progress: Optional[Callable[[CatalogImportJob], None]] = None,
) -> CatalogImportJob:
    """Boucle commune à tous les imports en masse : un titre à la fois, jusqu'à `is_done`.

    Un candidat marqué `_known` (déjà repéré en base) est compté sans être importé.
    Ne lève pas d'exception : tout est consigné dans la tâche (statut, compteurs, message).
    """
    pause = PAUSE_BETWEEN_SERIES if pause is None else pause
    job = db.get(CatalogImportJob, job_id)
    consecutive_failures = 0
    try:
        for item in iter(()) if is_done(job) else candidates:
            job.candidates += 1
            if item.get("_known"):
                job.skipped += 1
                if job.skipped % SAVE_EVERY_SKIPPED == 0:  # signe de vie, sans un commit par titre ignoré
                    _save(db, job, _progress_message(item, job))
                continue
            db.commit()  # compteurs enregistrés avant l'import : un rollback ne peut plus les perdre

            tmdb_id = int(item["id"])
            try:
                import_one(tmdb_id)
                job.imported += 1
                consecutive_failures = 0
            except MovieAlreadyExistsError:
                job.skipped += 1
            except TmdbIntegrationError as exc:
                if exc.status_code in (401, 503):  # clé absente ou refusée : inutile d'insister
                    return _finish(db, job, IMPORT_FAILED, exc.message)
                job.failed += 1
                if exc.status_code != 404:  # 404 : titre retiré de TMDb, le service répond bien
                    consecutive_failures += 1
                logger.warning("Titre TMDb %s non importé (%s)", tmdb_id, exc.message)
            except Exception as exc:  # donnée inattendue : on passe au suivant
                db.rollback()
                job = db.get(CatalogImportJob, job_id)
                job.failed += 1
                consecutive_failures += 1
                logger.warning("Titre TMDb %s non importé (%s)", tmdb_id, type(exc).__name__)

            if consecutive_failures >= MAX_CONSECUTIVE_FAILURES:
                return _finish(
                    db, job, IMPORT_FAILED,
                    "TMDb ne répond plus correctement : import arrêté. Relancez-le plus tard pour reprendre.",
                )

            _save(db, job, _progress_message(item, job))
            if on_progress:
                on_progress(job)
            if is_done(job):  # vérifié ici : on ne redemande pas une page à TMDb pour rien
                break
            if pause:
                time.sleep(pause)

        note = "" if is_done(job) else exhausted_note
        _finish(
            db, job, IMPORT_COMPLETED,
            f"{note}Terminé : {job.imported} ajoutés, {job.skipped} déjà présents, {job.failed} en erreur.",
        )
    except TmdbIntegrationError as exc:  # échec pendant la sélection (discover)
        db.rollback()
        job = db.get(CatalogImportJob, job_id)
        _finish(db, job, IMPORT_FAILED, f"{exc.message} Relancez l'import pour reprendre.")
    except Exception as exc:
        db.rollback()
        job = db.get(CatalogImportJob, job_id)
        _finish(db, job, IMPORT_FAILED, f"Erreur inattendue ({type(exc).__name__}). Relancez l'import pour reprendre.")
    return job
