"""
test_cinema_profile.py — Profil cinématographique : GET /api/profile/cinema.

Vérifie les statistiques exactes (favoris, films/séries, genres, historique), l'état vide,
l'isolation entre utilisateurs, l'authentification et la limite du nombre de requêtes SQL.
"""

import secrets
import uuid

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event

from database import SessionLocal, engine
from main import app
from models import Genre, Movie, TV_ID_OFFSET, ViewingHistoryItem, WatchlistItem

client = TestClient(app)
PASSWORD = secrets.token_urlsafe(16)

# Identifiants très éloignés du catalogue réel pour ne rien écraser.
F1, F2, F3, TVF, TVW = 910_000_001, 910_000_002, 910_000_003, 910_000_004, 910_000_005


@pytest.fixture(scope="module", autouse=True)
def catalog():
    db = SessionLocal()
    try:
        genres = {}
        for name in ("TestAction", "TestDrame", "TestComedie"):
            g = db.query(Genre).filter(Genre.name == name).first() or Genre(name=name)
            db.add(g)
            genres[name] = g
        db.flush()

        def add(mid, title, media, names):
            tmdb = mid - TV_ID_OFFSET if media == "tv" else mid
            m = Movie(id=mid, media_type=media, tmdb_id=tmdb, title=title, year=2020,
                      vote_average=7.0, vote_count=10, popularity=1.0, pacing=0.5)
            m.genres = [genres[n] for n in names]
            db.add(m)

        add(F1, "Film A", "movie", ["TestAction", "TestDrame"])
        add(F2, "Film B", "movie", ["TestAction"])
        add(F3, "Film C", "movie", ["TestComedie"])
        add(TV_ID_OFFSET + 910_000_004, "Serie D", "tv", ["TestDrame"])
        add(TV_ID_OFFSET + 910_000_005, "Serie E", "tv", ["TestComedie"])
        db.commit()
    finally:
        db.close()
    yield
    # Nettoyage : la base de test est partagée, d'autres tests comptent les films.
    db = SessionLocal()
    try:
        ids = [F1, F2, F3, TV_D, TV_E]
        db.query(WatchlistItem).filter(WatchlistItem.movie_id.in_(ids)).delete(synchronize_session=False)
        db.query(ViewingHistoryItem).filter(ViewingHistoryItem.movie_id.in_(ids)).delete(synchronize_session=False)
        for movie in db.query(Movie).filter(Movie.id.in_(ids)).all():
            db.delete(movie)
        for genre in db.query(Genre).filter(Genre.name.like("Test%")).all():
            db.delete(genre)
        db.commit()
    finally:
        db.close()


TV_D = TV_ID_OFFSET + 910_000_004
TV_E = TV_ID_OFFSET + 910_000_005


def _new_user():
    email = f"profil_{uuid.uuid4().hex[:8]}@example.com"
    res = client.post("/api/auth/register", json={"email": email, "password": PASSWORD})
    assert res.status_code == 201
    return {"Authorization": f"Bearer {res.json()['access_token']}"}


def _add(headers, movie_id, status):
    res = client.post("/api/watchlist", json={"movie_id": movie_id, "status": status}, headers=headers)
    assert res.status_code in (200, 201), res.text


def test_requires_authentication():
    assert client.get("/api/profile/cinema").status_code == 401


def test_empty_profile_for_new_user():
    h = _new_user()
    data = client.get("/api/profile/cinema", headers=h).json()
    assert data["watchlist_total"] == 0
    assert data["favorites"] == {"movies": 0, "series": 0}
    assert data["history"] == {"movies": 0, "series": 0}
    assert data["favorite_genres"] == []
    assert data["favorites_preview"] == []
    assert data["recent_history"] == []


def test_exact_statistics():
    h = _new_user()
    _add(h, F1, "favorite")      # Action + Drame
    _add(h, F2, "favorite")      # Action
    _add(h, TV_D, "favorite")    # Drame (série)
    _add(h, F3, "watched")
    _add(h, TV_E, "to_watch")
    client.post(f"/api/profile/history/{F1}", headers=h)
    client.post(f"/api/profile/history/{TV_D}", headers=h)
    client.post(f"/api/profile/history/{F1}", headers=h)  # même fiche : toujours 1 entrée

    data = client.get("/api/profile/cinema", headers=h).json()
    assert data["watchlist_total"] == 5
    assert data["library"] == {"movies": 3, "series": 2}
    assert data["favorites"] == {"movies": 2, "series": 1}
    assert data["watched"] == {"movies": 1, "series": 0}
    assert data["to_watch"] == {"movies": 0, "series": 1}
    assert data["history"] == {"movies": 1, "series": 1}

    genres = {g["name"]: g for g in data["favorite_genres"]}
    assert genres["TestAction"]["count"] == 2
    assert genres["TestAction"]["percent"] == 66.7
    assert genres["TestDrame"]["count"] == 2
    assert "TestComedie" not in genres  # film « vu » et série « à voir » ne comptent pas
    assert [g["count"] for g in data["favorite_genres"]] == sorted(
        [g["count"] for g in data["favorite_genres"]], reverse=True
    )

    assert {m["id"] for m in data["favorites_preview"]} == {F1, F2, TV_D}
    assert len(data["recent_history"]) == 2
    assert data["recent_history"][0]["movie_id"] == F1  # la plus récente d'abord


def test_isolation_between_users():
    a, b = _new_user(), _new_user()
    _add(a, F1, "favorite")
    client.post(f"/api/profile/history/{F1}", headers=a)
    data_b = client.get("/api/profile/cinema", headers=b).json()
    assert data_b["watchlist_total"] == 0
    assert data_b["favorites_preview"] == []
    assert data_b["recent_history"] == []
    assert data_b["favorite_genres"] == []
    assert client.get("/api/profile/cinema", headers=a).json()["favorites"]["movies"] == 1


def test_constant_number_of_queries():
    h = _new_user()
    for mid in (F1, F2, F3):
        _add(h, mid, "favorite")
    for mid in (F1, F2, F3, TV_D):
        client.post(f"/api/profile/history/{mid}", headers=h)

    def count_queries():
        n = []
        listener = lambda *a, **k: n.append(1)  # noqa: E731
        event.listen(engine, "before_cursor_execute", listener)
        try:
            assert client.get("/api/profile/cinema", headers=h).status_code == 200
        finally:
            event.remove(engine, "before_cursor_execute", listener)
        return len(n)

    small = count_queries()
    _add(h, TV_D, "favorite")
    _add(h, TV_E, "favorite")
    assert count_queries() == small  # plus de favoris, même nombre de requêtes
    assert small <= 8


def test_library_status_changes_keep_counts_consistent():
    """« À regarder » et « Vu » sont exclusifs ; une fiche consultée n'est jamais comptée comme vue."""
    h = _new_user()
    _add(h, F1, "to_watch")
    _add(h, TV_E, "to_watch")
    client.post(f"/api/profile/history/{F2}", headers=h)  # simple consultation
    data = client.get("/api/profile/cinema", headers=h).json()
    assert data["to_watch"] == {"movies": 1, "series": 1} and data["watched"] == {"movies": 0, "series": 0}
    assert data["history"]["movies"] == 1 and data["watchlist_total"] == 2

    assert client.patch(f"/api/watchlist/{F1}", json={"status": "watched"}, headers=h).status_code == 200
    data = client.get("/api/profile/cinema", headers=h).json()
    assert data["to_watch"] == {"movies": 0, "series": 1}
    assert data["watched"] == {"movies": 1, "series": 0}
    assert data["watchlist_total"] == 2  # le titre a changé de liste, il n'a pas été dupliqué

    assert client.delete(f"/api/watchlist/{TV_E}", headers=h).status_code == 200
    data = client.get("/api/profile/cinema", headers=h).json()
    assert data["to_watch"] == {"movies": 0, "series": 0} and data["watchlist_total"] == 1
