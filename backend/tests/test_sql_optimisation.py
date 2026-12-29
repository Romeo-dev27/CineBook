"""
P2-04 — Optimisation SQL : préférences (sélection des films de départ) et administration (liste des comptes).

Équivalence : chaque test compare le nouveau code à une copie fidèle de l'ancien algorithme
(`_legacy_*`) sur la vraie base de test (1 000 films). Requêtes : un plafond de requêtes SQL
est vérifié pour éviter le retour du N+1.
"""

import secrets
import uuid
from contextlib import contextmanager

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event

from auth import create_user_token, hash_password
from database import SessionLocal, engine
from main import app
from models import Movie, User, WatchlistItem, ROLE_ADMIN, ROLE_USER
from movie_utils import MOOD_TO_ATMOSPHERES
from routes.profile import select_preference_seed_ids

client = TestClient(app)


@contextmanager
def count_queries():
    statements = []

    def before(conn, cursor, statement, parameters, context, executemany):
        statements.append(statement)

    event.listen(engine, "before_cursor_execute", before)
    try:
        yield statements
    finally:
        event.remove(engine, "before_cursor_execute", before)


@pytest.fixture
def db():
    session = SessionLocal()
    yield session
    session.close()


# ── Préférences ───────────────────────────────────────────────────────────────

def _legacy_seed_ids(db, pref_genres, pref_atmos):
    """Ancienne boucle : charge tout le catalogue puis score film par film (copie fidèle, ordre fixé par id)."""
    movies = db.query(Movie).join(Movie.feature_vector).order_by(Movie.id).all()
    scored = []
    for movie in movies:
        m_genres = {g.name.lower() for g in movie.genres}
        m_atmos = {t.name.lower() for t in movie.atmosphere_tags}
        match_score = len(pref_genres & m_genres) * 2.0 + len(pref_atmos & m_atmos) * 1.5
        if match_score > 0:
            scored.append((match_score, movie.vote_average, movie.id))
    scored.sort(key=lambda item: (item[0], item[1]), reverse=True)
    return [item[2] for item in scored[:3]]


PREFERENCE_CASES = [
    ({"science fiction", "drama"}, {"melancholic", "cold"}),
    ({"comedy"}, set()),
    (set(), {"dark", "tense"}),
    ({"action", "thriller", "crime"}, {"tense"}),
    ({"genre-inexistant"}, set()),
    (set(), {"ambiance-inexistante"}),
    ({"SCIENCE FICTION".lower()}, {"warm"}),
    ({"animation", "family"}, {"whimsical", "warm", "bright"}),
]


@pytest.mark.parametrize("pref_genres,pref_atmos", PREFERENCE_CASES)
def test_seed_selection_is_equivalent_to_the_legacy_loop(db, pref_genres, pref_atmos):
    assert select_preference_seed_ids(db, pref_genres, pref_atmos) == _legacy_seed_ids(db, pref_genres, pref_atmos)


def test_seed_selection_has_results_for_real_preferences(db):
    assert len(select_preference_seed_ids(db, {"science fiction", "drama"}, {"melancholic"})) == 3


def test_seed_selection_without_match_is_empty(db):
    assert select_preference_seed_ids(db, {"genre-inexistant"}, {"ambiance-inexistante"}) == []
    assert select_preference_seed_ids(db, set(), set()) == []


def test_seed_selection_uses_few_queries_and_loads_no_movie_rows(db):
    with count_queries() as statements:
        select_preference_seed_ids(db, {"science fiction", "drama"}, {"melancholic", "cold"})
    assert len(statements) <= 3  # genres, ambiances, puis un SELECT groupé
    assert not any("FROM movies" in s and "movies.title" in s for s in statements)


# Personne ne se connecte par mot de passe ici : un seul hachage Argon2 (volontairement lent) suffit
# pour tous les comptes, au lieu d'un par compte (62 par test).
_UNUSED_PASSWORD_HASH = hash_password(secrets.token_urlsafe(12))


def _make_user(db, email, **kwargs):
    user = User(email=email, hashed_password=_UNUSED_PASSWORD_HASH, is_active=True,
                role=kwargs.pop("role", ROLE_USER), preferred_genres=[], preferred_moods=[],
                preferred_atmospheres=[], **kwargs)
    db.add(user)
    db.commit()
    db.refresh(user)
    return user


def _auth(user):
    return {"Authorization": f"Bearer {create_user_token(user)}"}


@pytest.fixture
def pref_user(db):
    user = _make_user(db, f"pref_{uuid.uuid4().hex[:8]}@example.com")
    yield user
    db.delete(db.merge(user))
    db.commit()


def test_preference_endpoint_result_is_unchanged_and_bounded(db, pref_user):
    headers = _auth(pref_user)
    res = client.put("/api/profile/preferences", headers=headers, json={
        "preferred_genres": ["Science Fiction", "Drama"],
        "preferred_moods": ["Contemplatif"],
        "preferred_atmospheres": ["melancholic", "cold"],
    })
    assert res.status_code == 200
    with count_queries() as statements:
        res = client.get("/api/profile/preferences/recommendations", headers=headers)
    assert res.status_code == 200
    body = res.json()
    assert body["has_preferences"] is True and len(body["recommendations"]) > 0
    # Les recommandations ne contiennent pas les films de départ (comportement existant).
    pref_genres = {"science fiction", "drama"}
    pref_atmos = {"melancholic", "cold"} | {t.lower() for t in MOOD_TO_ATMOSPHERES.get("contemplatif", [])}
    seeds = _legacy_seed_ids(db, pref_genres, pref_atmos)
    assert not ({r["id"] for r in body["recommendations"]} & set(seeds))
    assert len(statements) <= 12


def test_preference_endpoint_without_matching_catalog_returns_empty_list(db, pref_user):
    headers = _auth(pref_user)
    client.put("/api/profile/preferences", headers=headers, json={
        "preferred_genres": ["Genre Inexistant"], "preferred_moods": [], "preferred_atmospheres": [],
    })
    res = client.get("/api/profile/preferences/recommendations", headers=headers)
    assert res.json() == {"has_preferences": True, "recommendations": []}


# ── Administration : liste des comptes ────────────────────────────────────────

@pytest.fixture
def many_users(db):
    admin = _make_user(db, f"adm_{uuid.uuid4().hex[:8]}@example.com", role=ROLE_ADMIN, display_name="Admin Test")
    users = [
        _make_user(db, f"bulk_{uuid.uuid4().hex[:8]}@example.com", display_name=f"Éric Bulk {i}") for i in range(61)
    ]
    movie_ids = [row[0] for row in db.query(Movie.id).order_by(Movie.id).limit(5).all()]
    expected = {}
    for i, user in enumerate(users):
        n = i % 4  # 0 à 3 éléments de watchlist
        for movie_id in movie_ids[:n]:
            db.add(WatchlistItem(user_id=user.id, movie_id=movie_id))
        expected[user.id] = n
    db.commit()
    yield admin, users, expected
    for user in [admin, *users]:
        db.delete(db.merge(user))
    db.commit()


def test_admin_users_uses_a_constant_number_of_queries(many_users):
    admin, users, expected = many_users
    with count_queries() as statements:
        res = client.get("/api/admin/users?limit=500", headers=_auth(admin))
    assert res.status_code == 200
    rows = {r["id"]: r for r in res.json()}
    assert len(rows) >= 62
    assert len(statements) <= 5, f"{len(statements)} requêtes"


def test_admin_users_watchlist_counts_are_exact(many_users):
    admin, users, expected = many_users
    rows = {r["id"]: r for r in client.get("/api/admin/users?limit=500", headers=_auth(admin)).json()}
    for user_id, count in expected.items():
        assert rows[user_id]["watchlist_count"] == count
    assert rows[admin.id]["watchlist_count"] == 0
    assert rows[admin.id]["role"] == "ADMIN"


def test_admin_users_does_not_select_sensitive_columns(many_users):
    admin, _, _ = many_users
    with count_queries() as statements:
        client.get("/api/admin/users?limit=5", headers=_auth(admin))
    user_selects = [s for s in statements if "FROM users" in s and "SELECT" in s and "users.id" in s]
    assert user_selects
    # La requête de liste ne lit ni le mot de passe haché ni les préférences JSON.
    list_selects = [s for s in user_selects if "ORDER BY users.created_at" in s]
    assert list_selects and all("hashed_password" not in s and "preferred_genres" not in s for s in list_selects)


def test_admin_users_search_keeps_accent_and_case_behaviour(many_users):
    admin, users, _ = many_users
    res = client.get("/api/admin/users?query=éric bulk 7", headers=_auth(admin))
    assert [r["display_name"] for r in res.json()] == ["Éric Bulk 7"]
    assert len(client.get("/api/admin/users?query=ÉRIC BULK&limit=500", headers=_auth(admin)).json()) == 61


def test_admin_users_pagination_and_filters_unchanged(many_users):
    admin, users, _ = many_users
    headers = _auth(admin)
    page1 = client.get("/api/admin/users?limit=10&skip=0&query=bulk", headers=headers).json()
    page2 = client.get("/api/admin/users?limit=10&skip=10&query=bulk", headers=headers).json()
    assert len(page1) == 10 and len(page2) == 10
    assert not ({r["id"] for r in page1} & {r["id"] for r in page2})
    assert [r["id"] for r in page1] == sorted((r["id"] for r in page1), reverse=True)  # plus récents d'abord
    admins = client.get("/api/admin/users?role=admin&limit=500", headers=headers).json()
    assert admin.id in {r["id"] for r in admins} and all(r["role"] == "ADMIN" for r in admins)


def test_admin_users_requires_admin_role(many_users):
    _, users, _ = many_users
    assert client.get("/api/admin/users").status_code == 401
    assert client.get("/api/admin/users", headers=_auth(users[0])).status_code == 403


def test_admin_overview_recent_users_uses_one_grouped_count(many_users):
    admin, users, _ = many_users
    with count_queries() as statements:
        res = client.get("/api/admin/overview", headers=_auth(admin))
    assert res.status_code == 200
    assert len(res.json()["recent_users"]) == 8
    grouped = [s for s in statements if "GROUP BY watchlist_items.user_id" in s]
    assert len(grouped) == 1  # un seul COUNT groupé pour les 8 comptes récents
    assert len(statements) <= 14  # avant : 20 requêtes dont 8 COUNT individuels
