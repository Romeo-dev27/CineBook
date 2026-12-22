"""
test_admin_statistics.py — GET /api/admin/statistics : droits, exactitude, données vides, requêtes.

Chaque test utilise une base SQLite temporaire isolée (jamais cinebook.db).
"""

import secrets
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, event
from sqlalchemy.orm import sessionmaker

from auth import hash_password
from database import get_db
from main import app
from migrations import run_safe_migrations
from models import Genre, Movie, User, ViewingHistoryItem, WatchlistItem

PASSWORD = secrets.token_urlsafe(16)
URL = "/api/admin/statistics"


def _utc_naive(days_ago: int = 0, hour: int = 12) -> datetime:
    day = datetime.now(timezone.utc).replace(tzinfo=None) - timedelta(days=days_ago)
    return day.replace(hour=hour, minute=0, second=0, microsecond=0)


@pytest.fixture()
def env():
    with tempfile.TemporaryDirectory() as tmpdir:
        engine = create_engine(f"sqlite:///{Path(tmpdir) / 'stats.db'}", connect_args={"check_same_thread": False})

        @event.listens_for(engine, "connect")
        def _fk_on(conn, _):
            cur = conn.cursor()
            cur.execute("PRAGMA foreign_keys=ON")
            cur.close()

        run_safe_migrations(engine)
        factory = sessionmaker(autocommit=False, autoflush=False, bind=engine)

        def override():
            db = factory()
            try:
                yield db
            finally:
                db.close()

        app.dependency_overrides[get_db] = override
        try:
            yield TestClient(app), factory, engine
        finally:
            app.dependency_overrides.pop(get_db, None)
            engine.dispose()


def _add_user(factory, email, role="USER", active=True, created=None):
    with factory() as db:
        user = User(
            email=email, hashed_password=hash_password(PASSWORD), role=role, is_active=active,
            preferred_genres=[], preferred_moods=[], preferred_atmospheres=[],
            # Date réelle de création : un compte « créé aujourd'hui à 12 h » serait postérieur au jeton
            # (iat) avant midi UTC, et auth.py refuserait alors la session (test instable selon l'heure).
            created_at=created or datetime.now(timezone.utc).replace(tzinfo=None),
        )
        db.add(user)
        db.commit()
        return user.id


def _headers(client, email):
    res = client.post("/api/auth/login", json={"email": email, "password": PASSWORD})
    assert res.status_code == 200, res.text
    return {"Authorization": f"Bearer {res.json()['access_token']}"}


def test_unauthenticated_gets_401(env):
    client, _, _ = env
    assert client.get(URL).status_code == 401


def test_regular_user_gets_403(env):
    client, factory, _ = env
    _add_user(factory, "user@example.com")
    res = client.get(URL, headers=_headers(client, "user@example.com"))
    assert res.status_code == 403
    assert "generated_at" not in res.text  # aucune statistique dans le refus


def test_empty_database_returns_zeros_and_full_day_series(env):
    client, factory, _ = env
    _add_user(factory, "admin@example.com", role="ADMIN")
    data = client.get(URL, headers=_headers(client, "admin@example.com")).json()
    assert data["users"] == {"total": 1, "active": 1, "inactive": 0, "users": 0, "admins": 1}
    assert data["catalog"] == {"movies": 0, "series": 0, "total": 0}
    assert data["engagement"] == {"watchlist_total": 0, "favorites": 0, "watched": 0, "to_watch": 0, "history_total": 0}
    assert data["most_consulted"] == [] and data["most_favorited"] == []
    assert len(data["signups_by_day"]) == 30 and len(data["views_by_day"]) == 14
    assert sum(d["count"] for d in data["views_by_day"]) == 0
    assert data["signups_last_30_days"] == 1  # l'admin lui-même, inscrit aujourd'hui


def _populate(factory, admin=None):
    admin = admin or _add_user(factory, "admin@example.com", role="ADMIN", created=_utc_naive(40))
    alice = _add_user(factory, "alice@example.com", created=_utc_naive(3))
    bob = _add_user(factory, "bob@example.com", created=_utc_naive(3))
    _add_user(factory, "carol@example.com", active=False, created=_utc_naive(10))
    _add_user(factory, "dave@example.com", created=_utc_naive(0))
    with factory() as db:
        drama = Genre(name="Drame")
        db.add(drama)
        for mid, title, media in [(1, "Film A", "movie"), (2, "Film B", "movie"), (100_000_005, "Série C", "tv")]:
            db.add(Movie(id=mid, media_type=media, tmdb_id=mid if media == "movie" else 5, title=title, year=2020,
                         vote_average=7.0, vote_count=1, popularity=1.0, pacing=0.5, genres=[drama]))
        db.flush()
        for user, mid, st in [(alice, 1, "favorite"), (bob, 1, "favorite"), (alice, 2, "watched"),
                              (bob, 100_000_005, "favorite"), (admin, 2, "to_watch")]:
            db.add(WatchlistItem(user_id=user, movie_id=mid, status=st, created_at=_utc_naive(1)))
        for user, mid, days in [(alice, 1, 0), (bob, 1, 0), (alice, 2, 2), (bob, 100_000_005, 40)]:
            db.add(ViewingHistoryItem(user_id=user, movie_id=mid, viewed_at=_utc_naive(days)))
        db.commit()


def test_statistics_are_exact(env):
    client, factory, _ = env
    _populate(factory)
    data = client.get(URL, headers=_headers(client, "admin@example.com")).json()

    assert data["users"] == {"total": 5, "active": 4, "inactive": 1, "users": 4, "admins": 1}
    assert data["catalog"] == {"movies": 2, "series": 1, "total": 3}
    assert data["engagement"] == {"watchlist_total": 5, "favorites": 3, "watched": 1, "to_watch": 1, "history_total": 4}

    signups = {d["date"]: d["count"] for d in data["signups_by_day"]}
    assert signups[_utc_naive(3).date().isoformat()] == 2
    assert signups[_utc_naive(0).date().isoformat()] == 1
    assert data["signups_last_30_days"] == 4  # l'admin (il y a 40 jours) est hors fenêtre
    assert data["signups_last_7_days"] == 3   # carol (il y a 10 jours) aussi

    views = {d["date"]: d["count"] for d in data["views_by_day"]}
    assert views[_utc_naive(0).date().isoformat()] == 2
    assert views[_utc_naive(2).date().isoformat()] == 1
    assert sum(views.values()) == 3  # la consultation d'il y a 40 jours est hors fenêtre
    adds = {d["date"]: d["count"] for d in data["watchlist_adds_by_day"]}
    assert adds[_utc_naive(1).date().isoformat()] == 5

    assert data["most_favorited"][0] == {"movie_id": 1, "title": "Film A", "media_type": "movie", "year": 2020, "count": 2}
    assert data["most_consulted"][0]["title"] == "Film A" and data["most_consulted"][0]["count"] == 2
    assert {t["media_type"] for t in data["most_favorited"]} == {"movie", "tv"}


def test_number_of_queries_does_not_grow_with_data(env):
    client, factory, engine = env
    admin_id = _add_user(factory, "admin@example.com", role="ADMIN")
    headers = _headers(client, "admin@example.com")

    def count_queries() -> int:
        n = []
        listener = lambda *a, **k: n.append(1)  # noqa: E731
        event.listen(engine, "before_cursor_execute", listener)
        try:
            assert client.get(URL, headers=headers).status_code == 200
        finally:
            event.remove(engine, "before_cursor_execute", listener)
        return len(n)

    small = count_queries()
    _populate(factory, admin=admin_id)
    assert count_queries() == small
    assert small <= 14  # authentification + une dizaine d'agrégations


def test_other_admin_routes_still_work(env):
    client, factory, _ = env
    _add_user(factory, "admin@example.com", role="ADMIN")
    headers = _headers(client, "admin@example.com")
    assert client.get("/api/admin/overview", headers=headers).status_code == 200
    assert client.get("/api/admin/users", headers=headers).status_code == 200
