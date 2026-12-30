"""
test_catalog_import.py — Import en masse « ajouter N films ou séries » (catalog_import_service.py).

Droits ADMIN, bornes de quantité, pagination TMDb (y compris au-delà de 10 000 résultats),
doublons, erreurs, interruption puis reprise. TMDb est simulé, la base est temporaire et isolée
(fixture `env` de test_series.py).
"""

import contextlib
import sqlite3
import threading
import time

import pytest
from sqlalchemy import create_engine, event, inspect, text

import catalog_import_service as cis
import catalog_service
import database
import routes.admin_catalog as admin_routes
import series_service
from migrations import run_safe_migrations
from models import CatalogImportJob, Movie, WatchlistItem, internal_id
from schemas import MAX_IMPORT_QUANTITY
from test_series import _MOVIES, _headers, _user_headers, env  # noqa: F401  (env est une fixture)
from tmdb_importer import TmdbIntegrationError

URL = "/api/admin/catalog/import"
PAGE_SIZE = 20


def _movie_data(tmdb_id: int) -> dict:
    """Réponse TMDb /movie/{id} simulée."""
    return {
        "id": tmdb_id, "title": f"Film {tmdb_id}", "original_title": f"Film {tmdb_id}", "overview": "Synopsis",
        "poster_path": "/p.jpg", "backdrop_path": "/b.jpg", "release_date": "2015-06-01", "vote_average": 7.0,
        "vote_count": 500, "popularity": 10.0, "original_language": "en", "runtime": 100,
        "genres": [{"id": 18, "name": "Drama"}], "keywords": {"keywords": []},
    }


class FakeTmdb:
    """Fausse API /discover : `votes[i]` est le nombre de votes du titre d'identifiant i + 1."""

    def __init__(self, votes, max_page=500):
        self.titles = [(i + 1, v) for i, v in enumerate(votes)]
        self.max_page = max_page
        self.calls = []

    def __call__(self, params, page):
        assert page <= self.max_page, "TMDb refuse cette page"
        self.calls.append((params.get("vote_count.lte"), page))
        low, high = params["vote_count.gte"], params.get("vote_count.lte", float("inf"))
        found = sorted((t for t in self.titles if low <= t[1] <= high), key=lambda t: (-t[1], t[0]))
        chunk = found[(page - 1) * PAGE_SIZE: page * PAGE_SIZE]
        return {
            "results": [
                {"id": i, "title": f"T{i}", "overview": "ok", "poster_path": "/p.jpg", "vote_count": v}
                for i, v in chunk
            ],
            "total_pages": -(-len(found) // PAGE_SIZE),
        }


@pytest.fixture()
def tmdb(env, monkeypatch):  # noqa: F811
    """200 titres simulés pour les films comme pour les séries ; renvoie une fonction de remplacement."""
    monkeypatch.setattr(catalog_service, "fetch_tmdb_movie_details", _movie_data)
    monkeypatch.setattr(admin_routes, "SessionLocal", env[1])

    def install(fake):
        monkeypatch.setattr(cis, "discover_tmdb_movies", fake)
        monkeypatch.setattr(cis, "discover_tmdb_tv", fake)
        return fake

    install(FakeTmdb(range(1000, 800, -1)))
    return install


def _run(factory, media_type, quantity, **kw):
    with factory() as db:
        job = cis.create_quantity_job(db, media_type, quantity)
        job = cis.run_quantity_import(db, job.id, **kw)
        return {c.name: getattr(job, c.name) for c in CatalogImportJob.__table__.columns}


def _count(factory, media_type):
    with factory() as db:
        return series_service.count_titles(db, media_type)


# ── Sécurité et quantités ─────────────────────────────────────────────────────

def test_only_admins_can_import_or_read_progress(env, tmdb):  # noqa: F811
    client, factory = env
    body = {"media_type": "movie", "quantity": 10}
    for headers, expected in (({}, 401), (_user_headers(client), 403)):
        assert client.post(URL, headers=headers, json=body).status_code == expected
        assert client.get(f"{URL}/latest", headers=headers).status_code == expected
    assert _count(factory, "movie") == len(_MOVIES)


@pytest.mark.parametrize("body", [
    {"media_type": "movie", "quantity": 0},
    {"media_type": "movie", "quantity": -5},
    {"media_type": "movie", "quantity": MAX_IMPORT_QUANTITY + 1},
    {"media_type": "movie", "quantity": 10**30},
    {"media_type": "movie", "quantity": 1.5},
    {"media_type": "movie", "quantity": "10"},
    {"media_type": "movie", "quantity": True},
    {"media_type": "movie", "quantity": None},
    {"media_type": "movie"},
    {"media_type": "all", "quantity": 10},
    {"quantity": 10},
])
def test_invalid_requests_are_refused_by_the_server(env, tmdb, body):  # noqa: F811
    client, factory = env
    assert client.post(URL, headers=_headers(client), json=body).status_code == 422
    with factory() as db:
        assert db.query(CatalogImportJob).count() == 0


@pytest.mark.parametrize("media_type,before", [("movie", len(_MOVIES)), ("tv", 0)])
def test_admin_adds_exactly_the_requested_quantity(env, tmdb, media_type, before):  # noqa: F811
    client, factory = env
    admin = _headers(client)
    assert client.get(f"{URL}/latest", headers=admin).json() is None
    started = client.post(URL, headers=admin, json={"media_type": media_type, "quantity": 25})
    assert started.status_code == 202 and started.json()["quantity"] == 25

    latest = client.get(f"{URL}/latest", headers=admin).json()
    assert (latest["status"], latest["media_type"], latest["imported"]) == ("completed", media_type, 25)
    assert latest["in_catalog"] == _count(factory, media_type) == before + 25
    # L'autre type n'a pas bougé.
    other = "tv" if media_type == "movie" else "movie"
    assert _count(factory, other) == (0 if other == "tv" else len(_MOVIES))


def test_a_second_import_is_refused_while_one_is_running(env, tmdb):  # noqa: F811
    client, factory = env
    admin = _headers(client)
    with factory() as db:
        cis.create_quantity_job(db, "tv", 10)
    assert client.post(URL, headers=admin, json={"media_type": "movie", "quantity": 10}).status_code == 409
    assert client.post("/api/admin/series/import", headers=admin, json={"target": 10}).status_code == 409


def test_simultaneous_requests_create_a_single_job(monkeypatch):
    """Deux clics au même instant. Sous PostgreSQL, le verrou Python est neutralisé pour imiter deux workers."""
    if database.IS_POSTGRES:
        monkeypatch.setattr(series_service, "_creation_lock", contextlib.nullcontext())
    barrier, created = threading.Barrier(4), []
    real_get = series_service.get_running_job

    def slow_check(db):
        running = real_get(db)
        time.sleep(0.05)  # élargit la fenêtre entre « vérifier » et « créer »
        return running

    def click():
        with database.SessionLocal() as db:
            barrier.wait()
            with series_service.job_creation_lock(db):
                if slow_check(db) is None:
                    created.append(cis.create_quantity_job(db, "movie", 1).id)

    threads = [threading.Thread(target=click) for _ in range(4)]
    try:
        for t in threads:
            t.start()
        for t in threads:
            t.join(30)
        assert len(created) == 1
    finally:
        with database.SessionLocal() as db:
            db.query(CatalogImportJob).filter(CatalogImportJob.id.in_(created)).delete()
            db.commit()


# ── Dépassement des 1 000 titres et pagination ────────────────────────────────

def test_catalogue_can_grow_beyond_1000_titles(env, tmdb):  # noqa: F811
    _, factory = env
    with factory() as db:
        db.add_all(
            Movie(id=internal_id("tv", i), media_type="tv", tmdb_id=i, title=f"S{i}", year=2010)
            for i in range(1, 1001)
        )
        db.commit()
    tmdb(FakeTmdb(range(3000, 1800, -1)))  # 1 200 séries sur TMDb, dont nos 1 000
    job = _run(factory, "tv", 100)
    assert (job["status"], job["imported"], job["skipped"], job["target"]) == ("completed", 100, 1000, 1100)
    assert _count(factory, "tv") == 1100


def test_stops_requesting_pages_once_the_quantity_is_reached(env, tmdb):  # noqa: F811
    _, factory = env
    fake = tmdb(FakeTmdb(range(1000, 800, -1)))
    assert _run(factory, "tv", 20)["imported"] == 20
    assert fake.calls == [(None, 1)]  # une page suffit : pas de seconde requête


def test_pagination_goes_past_the_tmdb_page_limit(monkeypatch):
    """TMDb s'arrête à la page 500 : on repart du nombre de votes atteint, sans rien manquer."""
    monkeypatch.setattr(cis, "TMDB_MAX_PAGE", 3)
    votes = [500 - i // 7 for i in range(400)]  # beaucoup d'ex æquo, y compris aux frontières
    fake = FakeTmdb(votes, max_page=3)
    seen = {item["id"] for page in cis.iter_result_pages("movie", fake) for item in page}
    assert seen == set(range(1, 401))
    assert len(fake.calls) < 60


def test_pagination_always_terminates(monkeypatch):
    monkeypatch.setattr(cis, "TMDB_MAX_PAGE", 3)
    # Plus d'ex æquo que TMDb ne peut en montrer : le seuil baisse quand même.
    assert sum(1 for _ in cis.iter_result_pages("tv", FakeTmdb([50] * 300 + [40] * 10, max_page=3))) == 7

    # TMDb ignore le seuil vote_count.lte : on s'arrête au lieu de relire les mêmes pages.
    everything = FakeTmdb(range(1000, 0, -1), max_page=3)

    def ignores_ceiling(params, page):
        return everything({k: v for k, v in params.items() if k != "vote_count.lte"}, page)

    assert sum(1 for _ in cis.iter_result_pages("tv", ignores_ceiling)) == 3


def test_reports_when_tmdb_has_nothing_left(env, tmdb):  # noqa: F811
    _, factory = env
    tmdb(FakeTmdb([100] * 5 + [2] * 50))  # 50 titres sous le seuil de votes
    job = _run(factory, "tv", 10)
    assert (job["status"], job["imported"]) == ("completed", 5)
    assert "plus de nouveau titre" in job["message"]


# ── Doublons et données existantes ────────────────────────────────────────────

def test_repeating_an_import_adds_new_titles_without_duplicates(env, tmdb):  # noqa: F811
    _, factory = env
    first, second = _run(factory, "movie", 30), _run(factory, "movie", 30)
    assert (first["imported"], first["skipped"]) == (30, 0)
    assert (second["imported"], second["skipped"]) == (30, 30)
    with factory() as db:
        ids = [r[0] for r in db.query(Movie.tmdb_id).filter(Movie.media_type == "movie")]
        assert len(ids) == len(set(ids)) == len(_MOVIES) + 60


def test_film_and_series_sharing_a_tmdb_number_are_both_kept(env, tmdb):  # noqa: F811
    _, factory = env
    _run(factory, "movie", 5)
    assert _run(factory, "tv", 5)["skipped"] == 0
    assert (_count(factory, "movie"), _count(factory, "tv")) == (len(_MOVIES) + 5, 5)


def test_title_added_meanwhile_by_a_manual_import_is_a_duplicate_not_an_error(env, tmdb, monkeypatch):  # noqa: F811
    """La contrainte unique tranche : le film arrive entre notre vérification et notre enregistrement."""
    _, factory = env

    def raced(tmdb_id):
        if tmdb_id == 2:
            with factory() as other:
                other.add(Movie(id=2, title="Ajouté à la main", year=2015))
                other.commit()
        return _movie_data(tmdb_id)

    monkeypatch.setattr(catalog_service, "fetch_tmdb_movie_details", raced)
    job = _run(factory, "movie", 5)
    assert (job["imported"], job["skipped"], job["failed"], job["candidates"]) == (5, 1, 0, 6)
    with factory() as db:
        assert db.get(Movie, 2).title == "Ajouté à la main"


def test_existing_data_is_untouched(env, tmdb):  # noqa: F811
    client, factory = env
    user = _user_headers(client)
    client.post("/api/watchlist", headers=user, json={"movie_id": 603, "status": "favorite"})
    before = client.get("/api/movies/603").json()
    _run(factory, "movie", 20)
    assert client.get("/api/movies/603").json() == before
    with factory() as db:
        assert db.query(WatchlistItem).count() == 1


def test_old_jobs_table_receives_the_new_column(tmp_path):
    path = tmp_path / "old.db"
    con = sqlite3.connect(path)
    con.executescript(
        """
        CREATE TABLE catalog_import_jobs (id INTEGER PRIMARY KEY, media_type VARCHAR(10), status VARCHAR(20),
            target INTEGER, candidates INTEGER, imported INTEGER, skipped INTEGER, failed INTEGER,
            message VARCHAR(500), created_at DATETIME, updated_at DATETIME, finished_at DATETIME);
        INSERT INTO catalog_import_jobs (id, media_type, status, target, imported) VALUES (1, 'tv', 'completed', 1000, 1000);
        """
    )
    con.close()
    engine = create_engine(f"sqlite:///{path}")
    run_safe_migrations(engine)
    run_safe_migrations(engine)  # rejouable
    assert "quantity" in {c["name"] for c in inspect(engine).get_columns("catalog_import_jobs")}
    with engine.connect() as conn:
        assert tuple(conn.execute(text("SELECT target, imported, quantity FROM catalog_import_jobs")).one()) == (1000, 1000, None)
    engine.dispose()


# ── Lots, erreurs et reprise ──────────────────────────────────────────────────

def test_duplicates_are_checked_page_by_page(env, tmdb):  # noqa: F811
    """Une requête d'existence par page de 20, jamais la liste entière du catalogue."""
    _, factory = env
    _run(factory, "tv", 100)
    seen = []

    @event.listens_for(factory.kw["bind"], "before_cursor_execute")
    def _record(conn, cursor, statement, parameters, context, executemany):
        if "tmdb_id IN" in statement:
            seen.append(len(parameters) - 1)

    assert _run(factory, "tv", 10)["skipped"] == 100
    assert seen == [PAGE_SIZE] * 6


def test_partial_failures_do_not_reduce_the_quantity(env, tmdb, monkeypatch):  # noqa: F811
    _, factory = env

    def flaky(tmdb_id):
        if tmdb_id in (2, 4):
            raise TmdbIntegrationError("Erreur TMDb (500).", 502)
        if tmdb_id == 6:
            return {"id": tmdb_id, "genres": "données inattendues"}
        return _movie_data(tmdb_id)

    monkeypatch.setattr(catalog_service, "fetch_tmdb_movie_details", flaky)
    job = _run(factory, "movie", 10)
    assert (job["status"], job["imported"], job["failed"]) == ("completed", 10, 3)


def test_titles_removed_from_tmdb_do_not_stop_the_import(env, tmdb, monkeypatch):  # noqa: F811
    _, factory = env

    def many_404(tmdb_id):
        if tmdb_id <= 15:
            raise TmdbIntegrationError("Film introuvable sur TMDb.", 404)
        return _movie_data(tmdb_id)

    monkeypatch.setattr(catalog_service, "fetch_tmdb_movie_details", many_404)
    job = _run(factory, "movie", 5)
    assert (job["status"], job["imported"], job["failed"]) == ("completed", 5, 15)


@pytest.mark.parametrize("status_code,expected_failed", [(429, series_service.MAX_CONSECUTIVE_FAILURES), (503, 0)])
def test_import_stops_cleanly_when_tmdb_is_unavailable(env, tmdb, monkeypatch, status_code, expected_failed):  # noqa: F811
    _, factory = env

    def down(tmdb_id):
        raise TmdbIntegrationError("TMDb indisponible.", status_code)

    monkeypatch.setattr(catalog_service, "fetch_tmdb_movie_details", down)
    job = _run(factory, "movie", 50)
    assert (job["status"], job["imported"], job["failed"]) == ("failed", 0, expected_failed)
    assert job["finished_at"] is not None


def test_import_resumes_after_a_failure_in_the_middle(env, tmdb):  # noqa: F811
    """La page 3 échoue : les 40 premiers titres sont gardés, relancer ajoute seulement la suite."""
    _, factory = env
    healthy = FakeTmdb(range(1000, 800, -1))

    def breaks_on_page_3(params, page):
        if page == 3:
            raise TmdbIntegrationError("Impossible de joindre TMDb.", 502)
        return healthy(params, page)

    tmdb(breaks_on_page_3)
    job = _run(factory, "tv", 60)
    assert (job["status"], job["imported"]) == ("failed", 40) and "Relancez" in job["message"]
    assert _count(factory, "tv") == 40

    tmdb(healthy)
    resumed = _run(factory, "tv", 20)
    assert (resumed["status"], resumed["imported"], resumed["skipped"]) == ("completed", 20, 40)
    assert _count(factory, "tv") == 60


def test_stale_job_no_longer_blocks_a_new_import(env, tmdb):  # noqa: F811
    client, factory = env
    with factory() as db:
        job = cis.create_quantity_job(db, "movie", 100)
        job.updated_at = series_service._now() - 2 * series_service.STALE_AFTER
        db.commit()
    admin = _headers(client)
    assert client.get(f"{URL}/latest", headers=admin).json()["status"] == "interrupted"
    assert client.post(URL, headers=admin, json={"media_type": "movie", "quantity": 5}).status_code == 202
