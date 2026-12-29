"""
test_api_performance.py — Non-régression de la phase « performance de l'API ».

Les optimisations (pagination SQL, recherche SQL, recommandations vectorisées, plateformes
lues en local) ne doivent changer AUCUN résultat. Chaque test compare donc le nouveau code
à une copie fidèle de l'ancien algorithme (fonctions `_legacy_*`, recopiées telles quelles
depuis la version précédente) sur la vraie base de test (les 1 000 films).
"""

import json
import unicodedata

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, inspect, text
from sqlalchemy.orm import sessionmaker

try:
    import anime_affinity
    import scoring
    from database import SessionLocal
    from main import app
    from migrations import run_safe_migrations
    from models import Genre, AtmosphereTag, Movie
    from recommender_service import recommender_service, _movies_with_vectors, _centroid, _explain, _result, _matches_provider_legacy
    from search_utils import normalize_text
    from watch_providers_service import watch_providers_service
except ImportError:  # exécution depuis la racine avec le préfixe de paquet
    from backend import anime_affinity, scoring
    from backend.database import SessionLocal
    from backend.main import app
    from backend.migrations import run_safe_migrations
    from backend.models import Genre, AtmosphereTag, Movie
    from backend.recommender_service import recommender_service, _movies_with_vectors, _centroid, _explain, _result, _matches_provider_legacy
    from backend.search_utils import normalize_text
    from backend.watch_providers_service import watch_providers_service

client = TestClient(app)


@pytest.fixture
def db():
    session = SessionLocal()
    yield session
    session.close()


# ── Anciens algorithmes (copie de la version précédente, servant de référence) ──────────

def _legacy_recommend(db, reference_ids, top_n=5, weights=None, discovery_slider=0.3,
                      provider=None, exclude_ids=None):
    """Ancienne boucle film par film de DatabaseRecommenderService.recommend."""
    targets = list(dict.fromkeys(reference_ids))
    references = _movies_with_vectors(db).filter(Movie.id.in_(targets)).all()
    centroid = _centroid(references)
    merged, total = scoring.merged_weights(weights)
    excluded = set(targets) | set(exclude_ids or [])
    candidates = _movies_with_vectors(db).filter(~Movie.id.in_(excluded)).order_by(Movie.id).all()

    scored = []
    for candidate in candidates:
        if not _matches_provider_legacy(candidate.id, provider):
            continue
        vector = candidate.feature_vector
        profile = {"genre": vector.genre_vec, "atmosphere": vector.atmosphere_vec,
                   "visual": vector.visual_vec, "era": vector.era_scalar, "pacing": vector.pacing_scalar}
        sims = scoring.similarities(centroid, profile)
        base = scoring.weighted_similarity(sims, merged, total)
        factor = scoring.discovery_factor(candidate.vote_count, discovery_slider)
        tags = [t.name for t in candidate.atmosphere_tags]
        explanation = _explain(scoring.labelled_scores(sims), references, tags)
        if factor > 1.05 and discovery_slider > 0.2:
            explanation += " • Pépite méconnue mise en avant"
        scored.append((base, _result(candidate, sims, base, factor, explanation)))
    # À égalité de score, la plus forte affinité d'abord (avant : le plus petit identifiant).
    scored.sort(key=lambda item: (item[1]["score"], item[0]), reverse=True)
    return [result for _, result in scored[:top_n]]


def _legacy_strip_accents(text_value):
    return "".join(
        c for c in unicodedata.normalize("NFD", text_value) if unicodedata.category(c) != "Mn"
    ).lower().strip()


def _legacy_filtered_ids(db, query=None, genre=None, tag=None, provider=None):
    """Ancien filtrage : tout charger puis filtrer en Python (ordre par id)."""
    movies = db.query(Movie).order_by(Movie.id).all()
    if genre:
        movies = [m for m in movies if any(genre.lower() in g.name.lower() for g in m.genres)]
    if tag:
        movies = [m for m in movies if any(tag.lower() in t.name.lower() for t in m.atmosphere_tags)]
    if query:
        needle = _legacy_strip_accents(query)
        movies = [m for m in movies if needle in _legacy_strip_accents(m.title)]
    if provider and provider.strip() and provider.strip().lower() not in ("tous", "all", "tout"):
        movies = [m for m in movies if watch_providers_service.movie_matches_provider(m.id, provider)]
    return [m.id for m in movies]


# ── Recommandations : résultats strictement identiques ──────────────────────────────────
# Ces tests portent sur le calcul (scores, textes, présélection numpy). L'adaptation du classement
# à l'anime, ajoutée ensuite, est neutralisée ici et testée dans test_anime_recommendations.py.

@pytest.fixture
def no_anime_adaptation(monkeypatch):
    monkeypatch.setattr(anime_affinity, "reference_mode", lambda kinds: anime_affinity.MODE_NEUTRAL)


def _sample_ids(db, step=9):
    return [row[0] for row in db.query(Movie.id).order_by(Movie.id).all()][::step]


def test_recommendations_identical_single_reference(db, no_anime_adaptation):
    # 862 : cas réel où un calcul numpy « naïf » affichait 74 % au lieu de 75 % (écart de 1e-16).
    for movie_id in _sample_ids(db) + [862]:
        new = recommender_service.recommend(db, reference_ids=[movie_id], top_n=10)
        old = _legacy_recommend(db, [movie_id], top_n=10)
        assert new == old, f"résultats différents pour le film {movie_id}"


def test_recommendations_identical_multi_reference_mix(db, no_anime_adaptation):
    ids = _sample_ids(db, step=7)
    for start in range(0, len(ids) - 3, 3):
        mix = ids[start:start + 3]
        assert recommender_service.recommend(db, reference_ids=mix, top_n=8) == _legacy_recommend(db, mix, top_n=8)


@pytest.mark.parametrize("weights,slider", [
    ({"atmosphere": 3.0, "visual": 0.0, "genre": 0.0, "era": 0.0, "pacing": 0.0}, 0.0),
    ({"atmosphere": 0.0, "visual": 2.5, "genre": 1.0, "era": 0.0, "pacing": 0.5}, 1.0),
    ({"atmosphere": 1.0, "visual": 1.0, "genre": 1.0, "era": 1.0, "pacing": 1.0}, 0.45),
    (None, 0.2),
    (None, 0.9),
])
def test_recommendations_identical_with_weights_and_discovery(db, no_anime_adaptation, weights, slider):
    for movie_id in _sample_ids(db, step=20):
        new = recommender_service.recommend(
            db, reference_ids=[movie_id], top_n=12, weights=weights, discovery_slider=slider)
        old = _legacy_recommend(db, [movie_id], top_n=12, weights=weights, discovery_slider=slider)
        assert new == old


@pytest.mark.parametrize("provider", ["Netflix", "prime", "Apple TV", "disney", "Tous", "inconnu", None])
def test_recommendations_identical_with_provider_filter(db, no_anime_adaptation, provider):
    movie_id = _sample_ids(db)[3]
    assert (recommender_service.recommend(db, reference_ids=[movie_id], top_n=20, provider=provider)
            == _legacy_recommend(db, [movie_id], top_n=20, provider=provider))


def test_recommendations_identical_with_excluded_ids_and_large_top_n(db, no_anime_adaptation):
    ids = _sample_ids(db, step=5)
    new = recommender_service.recommend(db, reference_ids=[ids[0]], top_n=5000, exclude_ids=ids[1:6])
    old = _legacy_recommend(db, [ids[0]], top_n=5000, exclude_ids=ids[1:6])
    assert new == old
    assert len(new) == db.query(Movie).count() - 1 - 5


def test_recommendations_empty_cases(db):
    assert recommender_service.recommend(db, reference_ids=[]) == []
    assert recommender_service.recommend(db, reference_ids=[999_999_999]) == []
    assert recommender_service.recommend(db, reference_ids=[_sample_ids(db)[0]], provider="plateforme-inexistante") == []


# ── Liste, recherche et compteur : mêmes résultats qu'avant ──────────────────────────────

FILTER_CASES = [
    {},
    {"query": "blade"},
    {"query": "BLADE   "},
    {"query": "  "},
    {"query": "é"},
    {"query": "zzzz-introuvable"},
    {"genre": "Drama"},
    {"genre": "science"},
    {"tag": "melancholic"},
    {"genre": "Drama", "tag": "melancholic"},
    {"genre": "Drama", "query": "a"},
    {"provider": "Netflix"},
    {"provider": "Tous"},
    {"provider": "prime", "genre": "Drama"},
]


def _all_ids_from_api(params, sort=None):
    ids, skip = [], 0
    while True:
        query = dict(params, skip=skip, limit=25)
        if sort:
            query["sort"] = sort
        page = client.get("/api/movies", params=query).json()
        ids.extend(m["id"] for m in page)
        if len(page) < 25:
            return ids
        skip += 25


@pytest.mark.parametrize("case", FILTER_CASES)
def test_list_and_count_match_legacy_filtering(db, case):
    expected = _legacy_filtered_ids(db, **case)
    assert _all_ids_from_api(case) == expected  # pages concaténées == ancien résultat complet
    count = client.get("/api/movies/count", params=case).json()
    assert count["filtered"] == len(expected)
    assert count["total"] == db.query(Movie).count()


@pytest.mark.parametrize("sort", ["title", "year", "rating", "popularity", "discovery"])
def test_sorted_pages_are_stable_and_complete(sort):
    ids = _all_ids_from_api({}, sort=sort)
    assert len(ids) == len(set(ids)) == client.get("/api/movies/count").json()["total"]
    # Une 2e lecture donne exactement le même ordre : pages sans doublon ni trou.
    assert _all_ids_from_api({}, sort=sort) == ids


def test_invalid_sort_is_still_rejected():
    assert client.get("/api/movies?sort=nimporte").status_code == 422


def test_search_ignores_accents_case_and_like_wildcards(db):
    movie = db.query(Movie).filter(Movie.title.like("%é%")).first()
    if movie is not None:
        stripped = _legacy_strip_accents(movie.title)
        ids = [m["id"] for m in client.get("/api/movies", params={"query": stripped.upper(), "limit": 150}).json()]
        assert movie.id in ids
    # % et _ sont du texte ordinaire, pas des jokers : aucun titre n'en contient.
    assert client.get("/api/movies", params={"query": "%"}).json() == []
    assert client.get("/api/movies", params={"query": "_"}).json() == []


def test_pagination_returns_only_the_requested_page():
    first = client.get("/api/movies?sort=title&limit=7&skip=0").json()
    second = client.get("/api/movies?sort=title&limit=7&skip=7").json()
    everything = client.get("/api/movies?sort=title&limit=14").json()
    assert [m["id"] for m in first + second] == [m["id"] for m in everything]
    assert client.get("/api/movies?skip=100000").json() == []


# ── Plateformes : lecture locale uniquement ─────────────────────────────────────────────

def test_providers_never_call_tmdb_even_with_an_api_key(monkeypatch):
    """Un film absent du cache local donne [] sans aucun accès réseau (conftest le ferait échouer)."""
    import urllib.request
    monkeypatch.setenv("TMDB_API_KEY", "cle-factice")
    monkeypatch.setattr(urllib.request, "urlopen", lambda *a, **k: pytest.fail("appel TMDb interdit"))
    assert watch_providers_service.get_providers_for_movie(987_654_321) == []
    assert watch_providers_service.get_providers_for_movie(987_654_321, country="US") == []
    assert not hasattr(watch_providers_service, "_fetch_from_tmdb")


def test_movie_ids_for_provider_matches_per_movie_rule():
    for query in ("Netflix", "prime", "apple", "disney", "inconnu"):
        ids = watch_providers_service.movie_ids_for_provider(query)
        # Tous les titres connus : films du fichier historique, puis séries et films des fichiers par pays
        # (identifiant interne : une série est décalée de 100 000 000).
        known = {int(m) for m in watch_providers_service._cache}
        for key in watch_providers_service._by_country:
            kind, _, tmdb = key.partition(":")
            known.add(int(tmdb) + (100_000_000 if kind == "tv" else 0))
        per_movie = {m for m in known if watch_providers_service.movie_matches_provider(m, query)}
        assert ids == per_movie
    for no_filter in (None, "", "  ", "Tous", "all", "TOUT"):
        assert watch_providers_service.movie_ids_for_provider(no_filter) is None


# ── Migration : colonne title_search et index, rejouables ───────────────────────────────

def _legacy_movies_engine(tmp_path):
    """Base « d'avant » : table movies sans title_search, ni index."""
    engine = create_engine(f"sqlite:///{(tmp_path / 'old.db').as_posix()}")
    with engine.begin() as conn:
        conn.execute(text(
            "CREATE TABLE movies (id INTEGER PRIMARY KEY, title VARCHAR(255) NOT NULL, "
            "original_title VARCHAR(255), year INTEGER NOT NULL, overview TEXT, poster_path VARCHAR(255), "
            "backdrop_path VARCHAR(255), vote_average FLOAT, vote_count INTEGER, popularity FLOAT, pacing FLOAT)"))
        conn.execute(text("INSERT INTO movies (id, title, year) VALUES (1, 'Amélie', 2001), (2, 'ÉCLAT', 2010)"))
    return engine


def test_migration_adds_column_fills_titles_and_is_idempotent(tmp_path):
    engine = _legacy_movies_engine(tmp_path)
    for _ in range(3):  # rejouer ne casse rien et ne change rien
        run_safe_migrations(engine)
        columns = {c["name"] for c in inspect(engine).get_columns("movies")}
        assert "title_search" in columns
        with engine.connect() as conn:
            rows = conn.execute(text("SELECT id, title_search FROM movies ORDER BY id")).all()
        assert rows == [(1, "amelie"), (2, "eclat")]
    indexes = {i["name"] for i in inspect(engine).get_indexes("movies")}
    assert {"ix_movies_vote_average", "ix_movies_vote_count", "ix_movies_popularity"} <= indexes
    engine.dispose()


def test_title_search_follows_title_changes(tmp_path):
    engine = create_engine(f"sqlite:///{(tmp_path / 'new.db').as_posix()}")
    run_safe_migrations(engine)
    session = sessionmaker(bind=engine)()
    movie = Movie(id=1, title="Le Fabuleux Destin d'Amélie", year=2001)
    session.add(movie)
    session.commit()
    assert movie.title_search == "le fabuleux destin d'amelie"
    movie.title = "Léon"
    session.commit()
    assert movie.title_search == normalize_text("Léon") == "leon"
    session.close()
    engine.dispose()
