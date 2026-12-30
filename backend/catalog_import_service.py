"""
catalog_import_service.py — Ajout de N nouveaux titres (films ou séries) depuis TMDb

Différence avec series_service.iter_candidates (« compléter jusqu'à `target` séries au total ») :
ici l'administrateur demande une QUANTITÉ de nouveaux titres, quelle que soit la taille du
catalogue. Il n'y a donc pas de plafond global ; seule chaque opération est bornée (schemas.MAX_IMPORT_QUANTITY).

Déroulement :
  1. TMDb renvoie ses titres page par page (20 à la fois), des plus votés aux moins votés ;
  2. pour chaque page, UNE requête SQL repère les titres déjà présents : ils sont ignorés ;
  3. les autres sont importés un par un, chacun avec son propre commit, jusqu'à la quantité voulue.

La mémoire ne contient jamais plus d'une page, et une interruption ne perd que le titre en cours :
relancer reprend naturellement, puisque les titres déjà enregistrés sont reconnus en base.
"""

from typing import Any, Callable, Dict, Iterator, Optional, Set

from sqlalchemy.orm import Session

from catalog_service import import_movie_from_tmdb, import_series_from_tmdb
from models import MEDIA_TV, CatalogImportJob, Movie
from series_service import EXCLUDED_GENRES, count_titles, create_job, is_usable, run_import_job
from tmdb_importer import discover_tmdb_movies, discover_tmdb_tv

MIN_VOTES = 10       # critère de qualité, pas un quota : en dessous, la note TMDb n'est pas significative
TMDB_MAX_PAGE = 500  # TMDb refuse les pages suivantes : 500 x 20 = 10 000 résultats par recherche

Discover = Callable[[Dict[str, Any], int], Dict[str, Any]]


def _known_ids(db: Session, media_type: str, tmdb_ids: Set[int]) -> Set[int]:
    """Parmi ces identifiants TMDb, ceux qui sont déjà dans le catalogue pour ce type."""
    if not tmdb_ids:
        return set()
    rows = db.query(Movie.tmdb_id).filter(Movie.media_type == media_type, Movie.tmdb_id.in_(tmdb_ids)).all()
    return {row[0] for row in rows}


def iter_result_pages(media_type: str, discover: Optional[Discover] = None) -> Iterator[list]:
    """Pages de résultats TMDb, des titres les plus votés aux moins votés.

    TMDb s'arrête à la page 500. Pour aller plus loin, on relance alors la même recherche en
    partant du nombre de votes du dernier titre vu (`vote_count.lte`), à nouveau depuis la page 1.
    Ce seuil baisse strictement à chaque fois : la boucle se termine toujours.
    """
    is_series = media_type == MEDIA_TV
    discover = discover or (discover_tmdb_tv if is_series else discover_tmdb_movies)
    params: Dict[str, Any] = {"sort_by": "vote_count.desc", "vote_count.gte": MIN_VOTES}
    if is_series:
        params["without_genres"] = EXCLUDED_GENRES

    ceiling: Optional[int] = None
    while True:
        last_votes: Optional[int] = None
        for page in range(1, TMDB_MAX_PAGE + 1):
            data = discover(params, page)
            results = data.get("results") or []
            if not results:
                return
            votes = int(results[-1].get("vote_count") or 0)
            if ceiling is not None and votes > ceiling:
                return  # TMDb n'a pas appliqué le seuil : on relirait les mêmes pages
            yield results
            last_votes = votes
            if page < TMDB_MAX_PAGE and page >= int(data.get("total_pages") or 1):
                return
        ceiling = last_votes if ceiling is None else min(last_votes, ceiling - 1)
        if ceiling < MIN_VOTES:
            return
        params = {**params, "vote_count.lte": ceiling}


def iter_new_candidates(db: Session, media_type: str, discover: Optional[Discover] = None) -> Iterator[Dict[str, Any]]:
    """Titres présentables, chacun marqué `_known` s'il est déjà dans le catalogue."""
    for results in iter_result_pages(media_type, discover):
        usable = {int(item["id"]): item for item in results if is_usable(item) and not item.get("adult")}
        known = _known_ids(db, media_type, set(usable))
        for tmdb_id, item in usable.items():
            yield {"id": tmdb_id, "_known": tmdb_id in known}


def create_quantity_job(db: Session, media_type: str, quantity: int) -> CatalogImportJob:
    """Tâche « ajouter `quantity` titres ». `target` garde son sens d'origine (total visé)."""
    return create_job(db, count_titles(db, media_type) + quantity, media_type=media_type, quantity=quantity)


def run_quantity_import(
    db: Session,
    job_id: int,
    with_palette: bool = True,
    candidates: Optional[Iterator[Dict[str, Any]]] = None,
    pause: Optional[float] = None,
) -> CatalogImportJob:
    """Exécute une tâche créée par create_quantity_job. Ne lève pas d'exception (voir run_import_job)."""
    job = db.get(CatalogImportJob, job_id)
    media_type, quantity = job.media_type, job.quantity
    importer = import_series_from_tmdb if media_type == MEDIA_TV else import_movie_from_tmdb
    return run_import_job(
        db,
        job_id,
        candidates=candidates if candidates is not None else iter_new_candidates(db, media_type),
        import_one=lambda tmdb_id: importer(db, tmdb_id, with_palette=with_palette),
        is_done=lambda current: current.imported >= quantity,
        exhausted_note="TMDb n'a plus de nouveau titre répondant aux critères. ",
        pause=pause,
    )
