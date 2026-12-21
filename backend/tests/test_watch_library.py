"""
test_watch_library.py — Bibliothèque personnelle « À regarder / Vu » (API /api/watchlist).

La table watchlist_items sert de bibliothèque : une ligne par (utilisateur, titre) et un statut
(to_watch, watched, favorite). Ces tests couvrent films et séries, l'absence de doublons,
le remplacement de statut, la persistance, l'isolation entre utilisateurs et les erreurs.
Base SQLite temporaire isolée.
"""

import secrets
import tempfile
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, event
from sqlalchemy.orm import sessionmaker

import routes.watchlist as watchlist_routes
from database import get_db
from main import app
from migrations import run_safe_migrations
from models import Movie, TV_ID_OFFSET, WatchlistItem

PASSWORD = secrets.token_urlsafe(16)
MOVIE_ID = 1001
SERIES_ID = TV_ID_OFFSET + 2002


@pytest.fixture()
def env():
    with tempfile.TemporaryDirectory() as tmpdir:
        engine = create_engine(f"sqlite:///{Path(tmpdir) / 'lib.db'}", connect_args={"check_same_thread": False})

        @event.listens_for(engine, "connect")
        def _fk_on(conn, _):
            cur = conn.cursor()
            cur.execute("PRAGMA foreign_keys=ON")
            cur.close()

        run_safe_migrations(engine)
        factory = sessionmaker(autocommit=False, autoflush=False, bind=engine)
        with factory() as db:
            db.add(Movie(id=MOVIE_ID, media_type="movie", tmdb_id=MOVIE_ID, title="Un film", year=2020,
                         vote_average=7.0, vote_count=1, popularity=1.0, pacing=0.5))
            db.add(Movie(id=SERIES_ID, media_type="tv", tmdb_id=2002, title="Une série", year=2019,
                         vote_average=8.0, vote_count=1, popularity=1.0, pacing=0.5))
            db.commit()

        def override():
            db = factory()
            try:
                yield db
            finally:
                db.close()

        app.dependency_overrides[get_db] = override
        try:
            yield TestClient(app), factory
        finally:
            app.dependency_overrides.pop(get_db, None)
            engine.dispose()


def _user(client, email):
    res = client.post("/api/auth/register", json={"email": email, "password": PASSWORD})
    assert res.status_code == 201
    return {"Authorization": f"Bearer {res.json()['access_token']}"}


def _rows(factory, **filters):
    with factory() as db:
        return db.query(WatchlistItem).filter_by(**filters).all()


def test_requires_authentication(env):
    client, _ = env
    assert client.get("/api/watchlist").status_code == 401
    assert client.post("/api/watchlist", json={"movie_id": MOVIE_ID}).status_code == 401
    assert client.patch(f"/api/watchlist/{MOVIE_ID}", json={"status": "watched"}).status_code == 401
    assert client.delete(f"/api/watchlist/{MOVIE_ID}").status_code == 401


def test_movies_and_series_can_be_added_to_watch_or_watched(env):
    client, _ = env
    h = _user(client, "a@example.com")
    movie = client.post("/api/watchlist", json={"movie_id": MOVIE_ID, "status": "to_watch"}, headers=h)
    series = client.post("/api/watchlist", json={"movie_id": SERIES_ID, "status": "watched"}, headers=h)
    assert movie.status_code == 201 and series.status_code == 201
    assert movie.json()["movie"]["media_type"] == "movie"
    assert series.json()["movie"]["media_type"] == "tv" and series.json()["status"] == "watched"
    by_id = {i["movie_id"]: i["status"] for i in client.get("/api/watchlist", headers=h).json()}
    assert by_id == {MOVIE_ID: "to_watch", SERIES_ID: "watched"}


def test_status_change_replaces_and_never_duplicates(env):
    client, factory = env
    h = _user(client, "a@example.com")
    for status in ("to_watch", "watched", "to_watch", "favorite"):
        res = client.post("/api/watchlist", json={"movie_id": MOVIE_ID, "status": status}, headers=h)
        assert res.status_code in (200, 201) and res.json()["status"] == status
    assert client.patch(f"/api/watchlist/{MOVIE_ID}", json={"status": "watched"}, headers=h).json()["status"] == "watched"
    rows = _rows(factory, movie_id=MOVIE_ID)
    assert len(rows) == 1 and rows[0].status == "watched"
    assert len(client.get("/api/watchlist", headers=h).json()) == 1


def test_remove_then_readd(env):
    client, factory = env
    h = _user(client, "a@example.com")
    client.post("/api/watchlist", json={"movie_id": SERIES_ID}, headers=h)
    assert client.delete(f"/api/watchlist/{SERIES_ID}", headers=h).status_code == 200
    assert _rows(factory, movie_id=SERIES_ID) == []
    assert client.delete(f"/api/watchlist/{SERIES_ID}", headers=h).status_code == 404
    assert client.post("/api/watchlist", json={"movie_id": SERIES_ID, "status": "watched"}, headers=h).status_code == 201


def test_persistence_after_logout_and_login(env):
    client, _ = env
    _user(client, "a@example.com")
    h = {"Authorization": "Bearer " + client.post(
        "/api/auth/login", json={"email": "a@example.com", "password": PASSWORD}).json()["access_token"]}
    client.post("/api/watchlist", json={"movie_id": MOVIE_ID, "status": "watched"}, headers=h)
    again = {"Authorization": "Bearer " + client.post(
        "/api/auth/login", json={"email": "a@example.com", "password": PASSWORD}).json()["access_token"]}
    items = client.get("/api/watchlist", headers=again).json()
    assert [(i["movie_id"], i["status"]) for i in items] == [(MOVIE_ID, "watched")]


def test_users_are_isolated(env):
    client, factory = env
    alice, bob = _user(client, "alice@example.com"), _user(client, "bob@example.com")
    client.post("/api/watchlist", json={"movie_id": MOVIE_ID, "status": "watched"}, headers=alice)
    # Bob ne voit rien et ne peut ni modifier ni supprimer la ligne d'Alice.
    assert client.get("/api/watchlist", headers=bob).json() == []
    assert client.patch(f"/api/watchlist/{MOVIE_ID}", json={"status": "to_watch"}, headers=bob).status_code == 404
    assert client.delete(f"/api/watchlist/{MOVIE_ID}", headers=bob).status_code == 404
    # Son propre ajout du même titre n'écrase pas celui d'Alice.
    client.post("/api/watchlist", json={"movie_id": MOVIE_ID, "status": "to_watch"}, headers=bob)
    statuses = sorted(r.status for r in _rows(factory, movie_id=MOVIE_ID))
    assert statuses == ["to_watch", "watched"]
    assert client.get("/api/watchlist", headers=alice).json()[0]["status"] == "watched"
    # Un identifiant d'utilisateur fourni par le client est ignoré.
    forged = client.post("/api/watchlist", json={"movie_id": SERIES_ID, "user_id": 1}, headers=bob)
    assert forged.status_code == 201
    assert [r.movie_id for r in _rows(factory, user_id=1)] == [MOVIE_ID]


def test_invalid_input_is_rejected(env):
    client, _ = env
    h = _user(client, "a@example.com")
    assert client.post("/api/watchlist", json={"movie_id": MOVIE_ID, "status": "nope"}, headers=h).status_code == 422
    assert client.post("/api/watchlist", json={"movie_id": "abc"}, headers=h).status_code == 422
    assert client.post("/api/watchlist", json={}, headers=h).status_code == 422
    assert client.post("/api/watchlist", json={"movie_id": 424242}, headers=h).status_code == 404
    assert client.patch("/api/watchlist/abc", json={"status": "watched"}, headers=h).status_code == 422
    client.post("/api/watchlist", json={"movie_id": MOVIE_ID}, headers=h)
    assert client.patch(f"/api/watchlist/{MOVIE_ID}", json={"status": "bad"}, headers=h).status_code == 422
    assert client.get("/api/watchlist", headers=h).json()[0]["status"] == "to_watch"


def test_simultaneous_double_submit_creates_a_single_row(env, monkeypatch):
    """Deux requêtes qui passent le contrôle « n'existe pas » en même temps : pas de 500, pas de doublon."""
    client, factory = env
    h = _user(client, "a@example.com")
    client.post("/api/watchlist", json={"movie_id": MOVIE_ID, "status": "to_watch"}, headers=h)

    real_find = watchlist_routes._find_item
    calls = {"n": 0}

    def racing_find(db, user_id, movie_id):
        calls["n"] += 1
        return None if calls["n"] == 1 else real_find(db, user_id, movie_id)

    monkeypatch.setattr(watchlist_routes, "_find_item", racing_find)
    res = client.post("/api/watchlist", json={"movie_id": MOVIE_ID, "status": "watched"}, headers=h)
    assert res.status_code == 201 and res.json()["status"] == "watched"
    rows = _rows(factory, movie_id=MOVIE_ID)
    assert len(rows) == 1 and rows[0].status == "watched"
