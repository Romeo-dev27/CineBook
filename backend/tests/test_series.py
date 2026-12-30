"""
test_series.py — Prise en charge des séries TV : schéma, identifiants, importation, API,
favoris/historique, recommandations et droits ADMIN.

Chaque test utilise une base SQLite temporaire isolée ; TMDb est toujours simulé (le réseau
est de toute façon bloqué par le conftest racine).
"""

import secrets
import sqlite3
import tempfile
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, event, inspect, text
from sqlalchemy.orm import sessionmaker

import catalog_service
import routes.admin_catalog as admin_routes
import series_service
from auth import hash_password
from database import get_db
from main import app
from migrations import run_safe_migrations
from models import (
    TV_ID_OFFSET,
    AtmosphereTag,
    CatalogImportJob,
    Genre,
    Movie,
    MovieColorPalette,
    MovieVector,
    User,
    WatchlistItem,
    internal_id,
)
from movie_utils import ATMOSPHERE_TAGS, compute_movie_vectors
from taxonomy import normalize_tv_genres
from tmdb_importer import TmdbIntegrationError, infer_atmosphere_and_pacing

ADMIN_PASSWORD = secrets.token_urlsafe(16)
USER_PASSWORD = secrets.token_urlsafe(16)

_PALETTE = {
    "warmth": 0.2, "coolness": 0.6, "avg_brightness": 0.35, "avg_saturation": 0.5, "contrast": 0.25,
    "colorfulness": 0.2, "darkness_ratio": 0.45, "vividness_ratio": 0.3, "teal_ratio": 0.4, "orange_ratio": 0.2,
}
# Un film et une série qui PARTAGENT le numéro TMDb 1396 : c'est le cas qui provoquerait une collision.
_SHARED_TMDB_ID = 1396
_MOVIES = [
    (603, "The Matrix", 1999, 8.2, 24000, 0.85, ["Action", "Science Fiction"], ["tense", "kinetic", "dark"]),
    (_SHARED_TMDB_ID, "Un film numéro 1396", 2005, 6.0, 900, 0.4, ["Drama"], ["intimate", "raw"]),
    (152601, "Her", 2013, 8.0, 14000, 0.25, ["Drama", "Science Fiction"], ["melancholic", "intimate", "warm"]),
]


def _series_data(tmdb_id: int, name: str, genres=None, **extra) -> dict:
    """Réponse TMDb /tv/{id} simulée."""
    data = {
        "id": tmdb_id,
        "name": name,
        "original_name": name,
        "overview": f"Synopsis de {name}",
        "poster_path": f"/p{tmdb_id}.jpg",
        "backdrop_path": f"/b{tmdb_id}.jpg",
        "first_air_date": "2008-01-20",
        "vote_average": 8.9,
        "vote_count": 12000,
        "popularity": 120.0,
        "original_language": "en",
        "number_of_seasons": 5,
        "number_of_episodes": 62,
        "status": "Ended",
        "episode_run_time": [47],
        "genres": [{"id": 18, "name": g} for g in (genres or ["Drama", "Crime"])],
        "keywords": {"results": [{"name": "murder"}, {"name": "drugs"}]},
        "seasons": [
            {"season_number": 0, "name": "Specials", "episode_count": 3, "air_date": "2009-01-01"},
            {"season_number": 1, "name": "Season 1", "episode_count": 7, "air_date": "2008-01-20"},
        ],
    }
    data.update(extra)
    return data


def _make_engine(path: Path):
    engine = create_engine(f"sqlite:///{path}", connect_args={"check_same_thread": False})

    @event.listens_for(engine, "connect")
    def _fk_on(dbapi_conn, _):
        cur = dbapi_conn.cursor()
        cur.execute("PRAGMA foreign_keys=ON")
        cur.close()

    run_safe_migrations(engine)
    return engine


def _seed(db) -> None:
    tags = {name: AtmosphereTag(name=name) for name in ATMOSPHERE_TAGS}
    genres = {name: Genre(name=name) for name in ("Drama", "Science Fiction", "Action", "Crime")}
    db.add_all([*tags.values(), *genres.values()])
    db.flush()
    for mid, title, year, rating, votes, pacing, genre_names, tag_names in _MOVIES:
        vectors = compute_movie_vectors(genre_names, tag_names, year, pacing, _PALETTE)
        db.add(
            Movie(
                id=mid, title=title, year=year, overview=f"Synopsis of {title}", vote_average=rating,
                vote_count=votes, popularity=50.0, pacing=pacing,
                genres=[genres[g] for g in genre_names], atmosphere_tags=[tags[t] for t in tag_names],
                color_palette=MovieColorPalette(**_PALETTE), feature_vector=MovieVector(**vectors),
            )
        )
    db.add(
        User(email="admin@cinebook.test", hashed_password=hash_password(ADMIN_PASSWORD), role="ADMIN",
             is_active=True, preferred_genres=[], preferred_moods=[], preferred_atmospheres=[])
    )


@pytest.fixture()
def env(monkeypatch):
    """Base isolée avec 3 films ; TMDb simulé ; renvoie (client, session_factory)."""
    with tempfile.TemporaryDirectory() as tmpdir:
        engine = _make_engine(Path(tmpdir) / "series.db")
        factory = sessionmaker(autocommit=False, autoflush=False, bind=engine)
        with factory() as db:
            _seed(db)
            db.commit()

        def override():
            session = factory()
            try:
                yield session
            finally:
                session.close()

        app.dependency_overrides[get_db] = override
        monkeypatch.setattr(catalog_service, "fetch_tmdb_tv_details", lambda tmdb_id: _series_data(tmdb_id, f"Série {tmdb_id}"))
        monkeypatch.setattr(catalog_service, "extract_movie_palette", lambda data: dict(_PALETTE))
        monkeypatch.setattr(series_service, "PAUSE_BETWEEN_SERIES", 0)
        try:
            yield TestClient(app), factory
        finally:
            app.dependency_overrides.pop(get_db, None)
            engine.dispose()


def _headers(client, email="admin@cinebook.test", password=ADMIN_PASSWORD):
    res = client.post("/api/auth/login", json={"email": email, "password": password})
    assert res.status_code == 200
    return {"Authorization": f"Bearer {res.json()['access_token']}"}


def _user_headers(client, email="alice@example.com"):
    res = client.post("/api/auth/register", json={"email": email, "password": USER_PASSWORD})
    assert res.status_code == 201
    return {"Authorization": f"Bearer {res.json()['access_token']}"}


def _import(factory, *tmdb_ids):
    with factory() as db:
        for tmdb_id in tmdb_ids:
            catalog_service.import_series_from_tmdb(db, tmdb_id)


# ── Base de données : schéma, migration, identifiants ─────────────────────────

def test_legacy_database_is_migrated_without_touching_movies_or_users():
    """Une base d'avant les séries (sans media_type) reçoit les colonnes ; films et comptes restent intacts."""
    with tempfile.TemporaryDirectory() as tmpdir:
        path = Path(tmpdir) / "legacy.db"
        con = sqlite3.connect(path)
        con.executescript(
            """
            CREATE TABLE movies (id INTEGER PRIMARY KEY, title VARCHAR(255) NOT NULL, title_search VARCHAR(255),
                original_title VARCHAR(255), year INTEGER NOT NULL, overview TEXT, poster_path VARCHAR(255),
                backdrop_path VARCHAR(255), vote_average FLOAT, vote_count INTEGER, popularity FLOAT, pacing FLOAT);
            INSERT INTO movies (id, title, year, vote_average, vote_count, popularity, pacing)
                VALUES (603, 'The Matrix', 1999, 8.2, 24000, 50, 0.8), (27205, 'Inception', 2010, 8.3, 30000, 60, 0.7);
            CREATE TABLE users (id INTEGER PRIMARY KEY, email VARCHAR(255) NOT NULL UNIQUE,
                hashed_password VARCHAR(255) NOT NULL);
            INSERT INTO users (id, email, hashed_password) VALUES (1, 'old@example.com', 'hash-intact');
            """
        )
        con.commit()
        con.close()

        engine = _make_engine(path)
        run_safe_migrations(engine)  # rejouée : doit rester sans effet
        columns = {c["name"] for c in inspect(engine).get_columns("movies")}
        assert {"media_type", "tmdb_id", "number_of_seasons", "seasons", "status"} <= columns
        with engine.connect() as conn:
            rows = conn.execute(text("SELECT id, title, media_type, tmdb_id FROM movies ORDER BY id")).all()
            assert [tuple(r) for r in rows] == [(603, "The Matrix", "movie", 603), (27205, "Inception", "movie", 27205)]
            user = conn.execute(text("SELECT email, hashed_password FROM users")).one()
            assert tuple(user) == ("old@example.com", "hash-intact")
        engine.dispose()


def test_series_get_a_distinct_internal_id_and_never_collide_with_movies(env):
    _, factory = env
    _import(factory, _SHARED_TMDB_ID)
    with factory() as db:
        movie = db.query(Movie).filter(Movie.id == _SHARED_TMDB_ID).one()
        series = db.query(Movie).filter(Movie.media_type == "tv").one()
        assert movie.media_type == "movie" and movie.tmdb_id == _SHARED_TMDB_ID
        assert series.id == TV_ID_OFFSET + _SHARED_TMDB_ID == internal_id("tv", _SHARED_TMDB_ID)
        assert series.tmdb_id == _SHARED_TMDB_ID
        assert movie.title == "Un film numéro 1396"  # le film n'a pas été modifié


def test_unique_constraint_is_per_media_type(env):
    _, factory = env
    with factory() as db:
        db.add(Movie(id=TV_ID_OFFSET + 5, media_type="tv", tmdb_id=5, title="A", year=2000))
        db.commit()
        db.add(Movie(id=TV_ID_OFFSET + 6, media_type="tv", tmdb_id=5, title="B", year=2000))
        with pytest.raises(Exception):
            db.commit()
        db.rollback()
        db.add(Movie(id=5, title="Film 5", year=2000))  # même numéro TMDb, mais un film : autorisé
        db.commit()


def test_repeated_import_does_not_duplicate(env):
    _, factory = env
    _import(factory, 1396)
    with factory() as db:
        with pytest.raises(catalog_service.MovieAlreadyExistsError):
            catalog_service.import_series_from_tmdb(db, 1396)
        assert db.query(Movie).filter(Movie.media_type == "tv").count() == 1
        assert db.query(Movie).filter(Movie.media_type == "movie").count() == len(_MOVIES)


def test_imported_series_has_series_fields_genres_and_vectors(env):
    _, factory = env
    with factory() as db:
        series = catalog_service.import_series_from_tmdb(db, 1399)
        assert series.title == "Série 1399" and series.year == 2008 and series.first_air_date == "2008-01-20"
        assert (series.number_of_seasons, series.number_of_episodes, series.status) == (5, 62, "Ended")
        assert series.original_language == "en"
        assert [s["season_number"] for s in series.seasons] == [0, 1]
        assert {g.name for g in series.genres} == {"Drama", "Crime"}
        assert series.feature_vector is not None and series.color_palette is not None
        assert series.title_search == "serie 1399"  # recherche sans accents


def test_tv_genres_are_mapped_to_the_movie_vocabulary():
    assert normalize_tv_genres(["Sci-Fi & Fantasy", "Drama", "Kids", "Reality"]) == [
        "Science Fiction", "Fantasy", "Drama", "Family", "Reality",
    ]
    tags, pacing = infer_atmosphere_and_pacing(_series_data(1, "X", genres=["Action & Adventure"]))
    assert "kinetic" in tags and 0.1 <= pacing <= 0.95


# ── Sélection et importation en masse ─────────────────────────────────────────

def _discover_pages(per_bucket_ids):
    """Fausse API /discover/tv : une page de séries par critère, selon `sort_by`/`with_genres`."""
    def discover(params, page):
        ids = per_bucket_ids.get(params.get("with_genres") or params.get("sort_by"), [])
        results = [
            {"id": i, "name": f"S{i}", "overview": "ok", "poster_path": "/p.jpg"} for i in ids
        ]
        return {"results": results if page == 1 else [], "total_pages": 1}
    return discover


def test_selection_deduplicates_filters_poor_data_and_respects_quotas():
    plan = [
        series_service.Bucket("A", 3, {"sort_by": "a"}),
        series_service.Bucket("B", 2, {"sort_by": "b"}),
    ]
    results_a = [1, 2, 3, 4]
    discover = _discover_pages({"a": results_a, "b": [3, 5, 6]})
    pages = discover
    # série sans affiche ni synopsis : écartée
    def with_junk(params, page):
        data = pages(params, page)
        if params["sort_by"] == "a" and page == 1:
            data["results"].insert(0, {"id": 99, "name": "Sans affiche", "overview": "x", "poster_path": None})
            data["results"].insert(0, {"id": 98, "name": "Sans synopsis", "overview": "", "poster_path": "/p"})
        return data

    chosen = [c["id"] for c in series_service.iter_candidates(10, plan, with_junk)]
    assert chosen == [1, 2, 3, 5, 6]  # 99 et 98 écartés ; 3 déjà pris par A ; quota B = 2
    assert [c["id"] for c in series_service.iter_candidates(4, plan, with_junk)] == [1, 2, 3, 5]  # borné par la cible


def _candidates(ids):
    return iter([{"id": i, "_bucket": "test"} for i in ids])


def test_bulk_import_is_idempotent_and_stops_at_target(env):
    _, factory = env
    with factory() as db:
        job = series_service.create_job(db, 5)
        job = series_service.run_series_import(db, job.id, target=5, candidates=_candidates(range(1, 20)), pause=0)
        assert (job.status, job.imported) == ("completed", 5)
        assert series_service.count_series(db) == 5

        # Rejouer : rien de plus (la cible est atteinte), aucun doublon, films intacts.
        job2 = series_service.create_job(db, 5)
        job2 = series_service.run_series_import(db, job2.id, target=5, candidates=_candidates(range(1, 20)), pause=0)
        assert job2.imported == 0 and series_service.count_series(db) == 5
        assert db.query(Movie).filter(Movie.media_type == "movie").count() == len(_MOVIES)


def test_bulk_import_resumes_after_interruption(env):
    _, factory = env
    with factory() as db:
        job = series_service.create_job(db, 6)
        series_service.run_series_import(db, job.id, target=3, candidates=_candidates(range(1, 4)), pause=0)  # « interrompu » à 3
        assert series_service.count_series(db) == 3
        job2 = series_service.create_job(db, 6)
        job2 = series_service.run_series_import(db, job2.id, target=6, candidates=_candidates(range(1, 10)), pause=0)
        assert (job2.skipped, job2.imported) == (3, 3)  # les 3 premières sont reconnues, 3 nouvelles ajoutées
        assert series_service.count_series(db) == 6


def test_bulk_import_counts_errors_and_aborts_when_key_is_missing(env, monkeypatch):
    _, factory = env

    def flaky(db_unused, tmdb_id, **kw):
        raise TmdbIntegrationError("Erreur TMDb (500).", 502)

    monkeypatch.setattr(series_service, "import_series_from_tmdb", flaky)
    with factory() as db:
        job = series_service.create_job(db, 50)
        job = series_service.run_series_import(db, job.id, target=50, candidates=_candidates(range(1, 40)), pause=0)
        assert job.status == "failed" and job.failed == series_service.MAX_CONSECUTIVE_FAILURES
        assert "Relancez" in job.message

        def no_key(db_unused, tmdb_id, **kw):
            raise TmdbIntegrationError("Clé TMDB_API_KEY non configurée sur le serveur.", 503)

        monkeypatch.setattr(series_service, "import_series_from_tmdb", no_key)
        job = series_service.create_job(db, 50)
        job = series_service.run_series_import(db, job.id, target=50, candidates=_candidates([1, 2]), pause=0)
        assert job.status == "failed" and job.failed == 0 and "TMDB_API_KEY" in job.message


def test_stale_running_job_becomes_interrupted(env):
    _, factory = env
    with factory() as db:
        job = series_service.create_job(db, 10)
        from datetime import datetime, timedelta, timezone
        job.updated_at = datetime.now(timezone.utc) - timedelta(minutes=30)
        db.commit()
        assert series_service.get_running_job(db) is None
        assert db.get(CatalogImportJob, job.id).status == "interrupted"


# ── API : recherche, fiches, favoris, historique ──────────────────────────────

def test_search_filter_and_count_by_media_type(env):
    client, factory = env
    _import(factory, 1396, 1399)
    movies = client.get("/api/movies?media_type=movie&limit=150").json()
    series = client.get("/api/movies?media_type=tv&limit=150").json()
    mixed = client.get("/api/movies?media_type=all&limit=150").json()
    default = client.get("/api/movies?limit=150").json()
    assert {m["media_type"] for m in movies} == {"movie"} and len(movies) == len(_MOVIES)
    assert {m["media_type"] for m in series} == {"tv"} and len(series) == 2
    assert len(mixed) == len(default) == len(_MOVIES) + 2
    assert {m["id"] for m in series} == {TV_ID_OFFSET + 1396, TV_ID_OFFSET + 1399}

    assert [m["title"] for m in client.get("/api/movies?query=serie 1399").json()] == ["Série 1399"]
    assert client.get("/api/movies?query=matrix&media_type=tv").json() == []
    count = client.get("/api/movies/count?media_type=tv").json()
    assert count == {"total": 2, "filtered": 2}
    assert client.get("/api/movies/count").json()["total"] == len(_MOVIES) + 2
    assert client.get("/api/movies/count?media_type=movie&query=matrix").json() == {"total": len(_MOVIES), "filtered": 1}
    assert client.get("/api/movies?media_type=banane").status_code == 422


def test_detail_of_movie_and_series(env):
    client, factory = env
    _import(factory, _SHARED_TMDB_ID)
    movie = client.get(f"/api/movies/{_SHARED_TMDB_ID}").json()
    assert movie["media_type"] == "movie" and movie["tmdb_id"] == _SHARED_TMDB_ID
    assert movie["number_of_seasons"] is None and movie["seasons"] == []

    series = client.get(f"/api/movies/{TV_ID_OFFSET + _SHARED_TMDB_ID}").json()
    assert series["media_type"] == "tv" and series["tmdb_id"] == _SHARED_TMDB_ID
    assert (series["number_of_seasons"], series["number_of_episodes"], series["status"]) == (5, 62, "Ended")
    assert series["seasons"][1] == {"season_number": 1, "name": "Season 1", "episode_count": 7, "air_date": "2008-01-20"}
    assert series["poster_path"] and series["backdrop_path"] and series["original_language"] == "en"


def test_watchlist_and_history_handle_both_types(env):
    client, factory = env
    _import(factory, _SHARED_TMDB_ID)
    headers = _user_headers(client)
    series_id = TV_ID_OFFSET + _SHARED_TMDB_ID
    for mid in (_SHARED_TMDB_ID, series_id):  # le film ET la série portant le même numéro TMDb
        assert client.post("/api/watchlist", headers=headers, json={"movie_id": mid, "status": "favorite"}).status_code == 201
        assert client.post(f"/api/profile/history/{mid}", headers=headers).status_code in (200, 201)

    items = client.get("/api/watchlist", headers=headers).json()
    assert {(i["movie"]["id"], i["movie"]["media_type"]) for i in items} == {(_SHARED_TMDB_ID, "movie"), (series_id, "tv")}
    history = client.get("/api/profile/history", headers=headers).json()
    assert {(h["movie"]["id"], h["movie"]["media_type"]) for h in history} == {(_SHARED_TMDB_ID, "movie"), (series_id, "tv")}
    assert client.delete(f"/api/watchlist/{series_id}", headers=headers).status_code == 200
    remaining = client.get("/api/watchlist", headers=headers).json()
    assert [i["movie"]["id"] for i in remaining] == [_SHARED_TMDB_ID]


# ── Recommandations ───────────────────────────────────────────────────────────

def test_recommendations_mix_both_types_and_can_be_restricted(env):
    client, factory = env
    _import(factory, 1396, 1399, 1400)

    def recommend(**extra):
        res = client.post("/api/recommend", json={"movie_id": 603, "top_n": 20, **extra})
        assert res.status_code == 200
        return res.json()

    mixed = recommend()
    assert {r["media_type"] for r in mixed["recommendations"]} == {"movie", "tv"}
    assert 603 not in [r["id"] for r in mixed["recommendations"]]
    assert {r["media_type"] for r in recommend(media_type="tv")["recommendations"]} == {"tv"}
    only_movies = recommend(media_type="movie")["recommendations"]
    assert {r["media_type"] for r in only_movies} == {"movie"} and len(only_movies) == len(_MOVIES) - 1

    # Une série peut aussi servir de référence ; la référence n'est jamais proposée.
    ref = TV_ID_OFFSET + 1399
    from_series = client.post("/api/recommend", json={"movie_id": ref, "top_n": 20}).json()
    assert from_series["reference_movie"]["media_type"] == "tv"
    assert ref not in [r["id"] for r in from_series["recommendations"]]

    # Contenu déjà dans les favoris : exclu via exclude_ids, comme pour les films.
    excluded = recommend(exclude_ids=[TV_ID_OFFSET + 1400])["recommendations"]
    assert TV_ID_OFFSET + 1400 not in [r["id"] for r in excluded]


# ── Administration ────────────────────────────────────────────────────────────

def test_admin_endpoints_require_the_admin_role(env):
    client, _ = env
    user = _user_headers(client)
    for method, url, body in (
        ("post", "/api/admin/series/import", {"target": 5}),
        ("get", "/api/admin/series/import/latest", None),
        ("get", "/api/admin/tmdb/search?query=x&media_type=tv", None),
    ):
        for headers, expected in (({}, 401), (user, 403)):
            res = getattr(client, method)(url, headers=headers, **({"json": body} if body else {}))
            assert res.status_code == expected, (url, res.status_code)


def test_admin_series_import_job_progress_and_conflict(env, monkeypatch):
    client, factory = env
    admin = _headers(client)
    assert client.get("/api/admin/series/import/latest", headers=admin).json() is None

    monkeypatch.setattr(admin_routes, "SessionLocal", factory)  # la tâche de fond ouvre sa propre session
    monkeypatch.setattr(
        series_service, "iter_candidates", lambda target, *a, **k: _candidates(range(100, 100 + 40))
    )
    started = client.post("/api/admin/series/import", headers=admin, json={"target": 4, "with_palette": False})
    assert started.status_code == 202  # la tâche de fond s'exécute avant la fin du TestClient
    latest = client.get("/api/admin/series/import/latest", headers=admin).json()
    assert (latest["status"], latest["imported"], latest["skipped"], latest["target"]) == ("completed", 4, 0, 4)
    assert latest["series_in_catalog"] == 4

    overview = client.get("/api/admin/overview", headers=admin).json()
    assert (overview["total_movies"], overview["total_series"]) == (len(_MOVIES), 4)

    # Un import « en cours » bloque le suivant (409).
    with factory() as db:
        series_service.create_job(db, 10)
    assert client.post("/api/admin/series/import", headers=admin, json={"target": 10}).status_code == 409


def test_admin_can_search_and_import_a_single_series(env, monkeypatch):
    client, _ = env
    admin = _headers(client)
    hit = {"tmdb_id": 1396, "title": "Breaking Bad", "original_title": "Breaking Bad", "year": 2008,
           "overview": "x", "poster_path": "/p", "backdrop_path": None, "vote_average": 8.9, "vote_count": 100}
    monkeypatch.setattr(admin_routes, "search_tmdb_tv", lambda query, year=None: [hit])

    res = client.get("/api/admin/tmdb/search?query=breaking&media_type=tv", headers=admin).json()
    assert res[0]["already_in_catalog"] is False  # le FILM n° 1396 existe, mais pas la série

    created = client.post("/api/admin/movies/import-tmdb", headers=admin, json={"tmdb_id": 1396, "media_type": "tv"})
    assert created.status_code == 201 and created.json()["media_type"] == "tv"
    again = client.post("/api/admin/movies/import-tmdb", headers=admin, json={"tmdb_id": 1396, "media_type": "tv"})
    assert again.status_code == 409
    assert client.get("/api/admin/tmdb/search?query=breaking&media_type=tv", headers=admin).json()[0]["already_in_catalog"] is True

    listed = client.get("/api/admin/movies?media_type=tv", headers=admin).json()
    assert [m["media_type"] for m in listed] == ["tv"]


def test_deleting_a_series_leaves_the_movie_with_the_same_tmdb_number(env):
    client, factory = env
    admin = _headers(client)
    _import(factory, _SHARED_TMDB_ID)
    assert client.delete(f"/api/admin/movies/{TV_ID_OFFSET + _SHARED_TMDB_ID}", headers=admin).status_code == 200
    assert client.get(f"/api/movies/{_SHARED_TMDB_ID}").status_code == 200


def test_user_data_survives_series_import(env):
    client, factory = env
    headers = _user_headers(client, "bob@example.com")
    client.post("/api/watchlist", headers=headers, json={"movie_id": 603, "status": "to_watch"})
    with factory() as db:
        before = db.query(User).count()
        job = series_service.create_job(db, 8)
        series_service.run_series_import(db, job.id, target=8, candidates=_candidates(range(1, 12)), pause=0)
        assert db.query(User).count() == before
        assert db.query(WatchlistItem).count() == 1
    assert client.get("/api/watchlist", headers=headers).json()[0]["movie"]["id"] == 603


# ── Catalogue réel (base de test amorcée avec les 1 000 films) ────────────────

def test_seeded_catalogue_keeps_its_1000_movies_as_movies():
    from database import SessionLocal

    with SessionLocal() as db:
        movies = db.query(Movie).filter(Movie.media_type == "movie")
        assert movies.count() == 1000
        assert db.query(Movie).filter(Movie.media_type == "tv").count() == 0
        assert movies.filter(Movie.tmdb_id != Movie.id).count() == 0  # film : id = identifiant TMDb
        assert db.query(Movie).filter(Movie.id >= TV_ID_OFFSET).count() == 0


# ── Limites de l'API TMDb ─────────────────────────────────────────────────────

def test_tmdb_client_retries_on_429_then_succeeds(monkeypatch):
    import io
    import json
    import urllib.error
    import tmdb_importer

    calls = {"n": 0}

    class _Response(io.BytesIO):
        def __enter__(self):
            return self

        def __exit__(self, *exc):
            return False

    def fake_urlopen(req, timeout=None):
        calls["n"] += 1
        if calls["n"] < 3:
            raise urllib.error.HTTPError(req.full_url, 429, "Too Many Requests", {"Retry-After": "1"}, None)
        return _Response(json.dumps({"results": []}).encode())

    waits = []
    monkeypatch.setenv("TMDB_API_KEY", "cle-de-test")
    monkeypatch.setattr(tmdb_importer.urllib.request, "urlopen", fake_urlopen)
    monkeypatch.setattr(tmdb_importer.time, "sleep", waits.append)
    assert tmdb_importer.discover_tmdb_tv({"sort_by": "popularity.desc"}, 1) == {"results": []}
    assert calls["n"] == 3 and waits == [1.0, 1.0]  # a respecté Retry-After


def test_tmdb_client_gives_up_after_max_attempts(monkeypatch):
    import urllib.error
    import tmdb_importer

    def always_429(req, timeout=None):
        raise urllib.error.HTTPError(req.full_url, 429, "Too Many Requests", {}, None)

    monkeypatch.setenv("TMDB_API_KEY", "cle-de-test")
    monkeypatch.setattr(tmdb_importer.urllib.request, "urlopen", always_429)
    monkeypatch.setattr(tmdb_importer.time, "sleep", lambda s: None)
    with pytest.raises(TmdbIntegrationError) as err:
        tmdb_importer.fetch_tmdb_tv_details(1)
    assert err.value.status_code == 429 and "cle-de-test" not in err.value.message
