"""
test_optimisation.py — Cache des vecteurs (candidate_index.py) et volume lu en base.

Un cache n'est acceptable que s'il ne sert jamais de donnée fausse : ces tests vérifient d'abord
la fraîcheur des recommandations, ensuite le gain (nombre de requêtes et colonnes lues).
"""

import secrets
import uuid
from contextlib import contextmanager

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event, text

import candidate_index
from auth import create_user_token, hash_password
from candidate_index import CandidateCache, candidate_cache, load_candidate_index
from database import SessionLocal, engine
from main import app
from models import ROLE_ADMIN, Movie, MovieVector, User
from recommender_service import recommender_service

client = TestClient(app)
TWIN_ID = 987_000_001  # jumeau d'un vrai film : toujours premier de ses recommandations


@contextmanager
def recorded_queries():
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


@pytest.fixture
def admin(db):
    user = User(email=f"opt_{uuid.uuid4().hex[:8]}@example.com", role=ROLE_ADMIN, is_active=True,
                hashed_password=hash_password(secrets.token_urlsafe(12)))
    db.add(user)
    db.commit()
    yield {"Authorization": f"Bearer {create_user_token(user)}"}
    db.delete(user)
    db.commit()


@pytest.fixture
def source(db):
    """Film réel servant de référence ; retire le jumeau à la fin."""
    yield db.query(Movie).filter(Movie.id == 862).one()
    db.rollback()
    twin = db.get(Movie, TWIN_ID)
    if twin is not None:
        db.delete(twin)
        db.commit()


def _add_twin(db, source):
    vector = source.feature_vector
    db.add(Movie(
        id=TWIN_ID, title="Jumeau de test", year=source.year, vote_count=source.vote_count, pacing=source.pacing,
        genres=list(source.genres), atmosphere_tags=list(source.atmosphere_tags),
        original_language=source.original_language, original_title=source.original_title,
        feature_vector=MovieVector(
            genre_vec=vector.genre_vec, atmosphere_vec=vector.atmosphere_vec, visual_vec=vector.visual_vec,
            era_scalar=vector.era_scalar, pacing_scalar=vector.pacing_scalar),
    ))


def _recommended_ids(movie_id=862, top_n=5):
    response = client.post(
        "/api/recommend", json={"movie_ids": [movie_id], "top_n": top_n, "discovery_slider": 0})
    assert response.status_code == 200
    return [item["id"] for item in response.json()["recommendations"]]


# ── Fraîcheur du cache ──────────────────────────────────────────────────────────────────

def test_added_edited_and_deleted_titles_are_seen_immediately(db, admin, source):
    assert TWIN_ID not in _recommended_ids()
    _add_twin(db, source)
    db.commit()
    assert TWIN_ID in _recommended_ids()

    before = load_candidate_index(db)
    edited = client.patch(f"/api/admin/movies/{TWIN_ID}", headers=admin, json={"pacing": 0.0, "year": 1921})
    assert edited.status_code == 200
    after = candidate_cache.get(db)
    position = after.ids.index(TWIN_ID)
    assert after.profile(position)["pacing"] == 0.0 != before.profile(position)["pacing"]

    assert client.delete(f"/api/admin/movies/{TWIN_ID}", headers=admin).status_code == 200
    assert TWIN_ID not in _recommended_ids()


def test_title_deleted_by_another_process_is_never_returned(db, source):
    """Un autre worker supprime un titre : ce processus n'est pas prévenu, mais ne le propose jamais."""
    _add_twin(db, source)
    db.commit()
    assert TWIN_ID in _recommended_ids()  # le jumeau est maintenant dans le cache
    db.expunge_all()
    with engine.begin() as conn:  # SQL direct : contourne la détection, comme un autre processus
        for table, column in (("movie_genres", "movie_id"), ("movie_atmosphere_tags", "movie_id"),
                              ("movie_vectors", "movie_id"), ("movies", "id")):
            conn.execute(text(f"DELETE FROM {table} WHERE {column} = :id"), {"id": TWIN_ID})
    ids = _recommended_ids()
    assert TWIN_ID not in ids and len(ids) == 5  # liste complète, sans trou


def test_cache_is_refreshed_after_max_age(db):
    now = [0.0]
    cache = CandidateCache(max_age=60, clock=lambda: now[0])
    first = cache.get(db)
    now[0] = 59.0
    assert cache.get(db) is first
    now[0] = 60.0
    assert cache.get(db) is not first


def test_uncommitted_changes_never_reach_the_shared_cache(db, source):
    other = SessionLocal()
    try:
        _add_twin(db, source)
        db.flush()
        assert TWIN_ID in candidate_cache.get(db).ids  # la session voit ses propres données
        db.rollback()
        assert TWIN_ID not in candidate_cache.get(other).ids
    finally:
        other.close()


def test_change_during_loading_is_not_hidden(db, monkeypatch):
    """Le catalogue change pendant la lecture : le résultat, peut-être ancien, n'est pas réutilisé."""
    cache = CandidateCache()
    real_load = candidate_index.load_candidate_index

    def load_then_change(session):
        index = real_load(session)
        cache.invalidate()
        return index

    monkeypatch.setattr(candidate_index, "load_candidate_index", load_then_change)
    first = cache.get(db)
    monkeypatch.setattr(candidate_index, "load_candidate_index", real_load)
    assert cache.get(db) is not first


def test_cached_profiles_are_exactly_the_stored_numbers(db):
    index = load_candidate_index(db)
    for position in range(0, len(index.ids), 97):
        vector = db.query(MovieVector).filter(MovieVector.movie_id == index.ids[position]).one()
        assert index.profile(position) == {
            "genre": vector.genre_vec, "atmosphere": vector.atmosphere_vec, "visual": vector.visual_vec,
            "era": vector.era_scalar, "pacing": vector.pacing_scalar}


# ── Gains mesurables ────────────────────────────────────────────────────────────────────

def test_second_recommendation_does_not_reread_the_catalogue(db):
    recommender_service.recommend(db, reference_ids=[862])
    with recorded_queries() as statements:
        recommender_service.recommend(db, reference_ids=[603])
    assert len(statements) <= 2  # titre choisi, puis fiches des résultats


@pytest.mark.parametrize("url", ["/api/movies?limit=24", "/api/watchlist", "/api/profile/cinema", "/api/profile/history"])
def test_lists_do_not_read_vectors_palettes_or_overviews(url, admin):
    client.post("/api/watchlist", headers=admin, json={"movie_id": 862, "status": "favorite"})
    client.post("/api/profile/history/862", headers=admin)
    with recorded_queries() as statements:
        response = client.get(url, headers=admin)
    assert response.status_code == 200 and response.json()
    sql = " ".join(statements)
    assert "title" in sql
    for heavy in ("genre_vec", "warmth", "overview", "seasons"):
        assert heavy not in sql
    assert len(statements) <= 6  # aucun chargement film par film


def test_admin_catalogue_loads_only_the_requested_page(db, admin):
    expected = [row.id for row in db.query(Movie.id).order_by(Movie.title.asc(), Movie.id.asc())]
    with recorded_queries() as statements:
        page = client.get("/api/admin/movies?skip=10&limit=20", headers=admin).json()
    assert [movie["id"] for movie in page] == expected[10:30]
    assert page[0]["genres"] and page[0]["overview"]
    assert len(statements) <= 5
    assert "genre_vec" not in " ".join(statements)


@pytest.mark.parametrize("needle", ["THE", "é", "zzz-introuvable"])
def test_admin_search_matches_title_or_original_title(db, admin, needle):
    expected = [
        movie.id for movie in db.query(Movie).order_by(Movie.title.asc(), Movie.id.asc())
        if needle.lower() in movie.title.lower() or needle.lower() in (movie.original_title or "").lower()]
    found = client.get("/api/admin/movies", headers=admin, params={"query": needle, "limit": 300}).json()
    assert [movie["id"] for movie in found] == expected[:300]
