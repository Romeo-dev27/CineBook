"""
test_anime_recommendations.py — Recommandations adaptées au titre choisi (anime ou non).

Catalogue de test : les 1 000 films du projet et 204 vraies séries du catalogue CineBook
(tests/data/series_sample.json), dans une base SQLite isolée. Aucun accès réseau.
"""

import json
from pathlib import Path

import pytest
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

try:
    import anime_affinity as aa
    import catalog_service
    import scoring
    from migrations import run_safe_migrations
    from models import TV_ID_OFFSET, AtmosphereTag, Genre, Movie, MovieColorPalette, MovieVector
    from recommender_service import _animation_ids, _kind, recommender_service
    from taxonomy import ATMOSPHERE_TAGS
except ImportError:
    from backend import anime_affinity as aa
    from backend import catalog_service, scoring
    from backend.migrations import run_safe_migrations
    from backend.models import TV_ID_OFFSET, AtmosphereTag, Genre, Movie, MovieColorPalette, MovieVector
    from backend.recommender_service import _animation_ids, _kind, recommender_service
    from backend.taxonomy import ATMOSPHERE_TAGS

ROOT = Path(__file__).resolve().parents[2]
SERIES = json.loads((Path(__file__).parent / "data" / "series_sample.json").read_text(encoding="utf-8"))
FILMS = json.loads((ROOT / "data_pipeline" / "data" / "feature_matrix.json").read_text(encoding="utf-8"))

SPIDER_MAN_FILMS = [557, 558, 429617, 634649]  # Spider-Man, 2, Far From Home, No Way Home
SPIDER_VERSE = [324857, 569094]
ANIME_FILMS = [129, 149, 372058, 10494]  # Spirited Away, Akira, Your Name., Perfect Blue
DISCOVERY = [0.0, 0.3, 0.6, 1.0]


@pytest.fixture(scope="module")
def db(tmp_path_factory):
    engine = create_engine(f"sqlite:///{(tmp_path_factory.mktemp('anime') / 'catalogue.db').as_posix()}")
    run_safe_migrations(engine)
    session = sessionmaker(bind=engine)()
    tags = {name: AtmosphereTag(name=name) for name in ATMOSPHERE_TAGS}
    names = {g for title in [*FILMS.values(), *SERIES] for g in title["genres"]}
    genres = {name: Genre(name=name) for name in sorted(names)}
    session.add_all([*tags.values(), *genres.values()])

    def common(data):
        keys = ("title", "original_title", "year", "vote_average", "vote_count", "pacing")
        return {
            **{key: data[key] for key in keys},
            "genres": [genres[g] for g in data["genres"]],
            "atmosphere_tags": [tags[t] for t in data["atmosphere_tags"] if t in tags],
        }

    for data in FILMS.values():
        v = data["vectors"]
        session.add(Movie(id=data["id"], tmdb_id=data["id"], **common(data), feature_vector=MovieVector(
            genre_vec=v["genre"], atmosphere_vec=v["atmosphere"], visual_vec=v["visual"],
            era_scalar=float(v["era"][0]), pacing_scalar=float(v["pacing"][0]))))
    for data in SERIES:
        palette = data["color_palette"]
        series = Movie(id=TV_ID_OFFSET + data["tmdb_id"], media_type="tv", tmdb_id=data["tmdb_id"],
                       original_language=data["original_language"], **common(data),
                       color_palette=MovieColorPalette(**palette) if palette else None)
        catalog_service._refresh_feature_vector(series)
        session.add(series)
    session.commit()
    yield session
    session.close()
    engine.dispose()


@pytest.fixture(scope="module")
def kinds(db):
    animation = _animation_ids(db)
    return {m.id: _kind(m, m.id, animation) for m in db.query(Movie).all()}


def _series_id(title):
    return TV_ID_OFFSET + next(s["tmdb_id"] for s in SERIES if s["title"] == title)


def _recommend(db, *ids, **options):
    return recommender_service.recommend(db, reference_ids=list(ids), **options)


def _count(results, kinds, *wanted):
    return sum(kinds[r["id"]] in wanted for r in results)


def _sources(kinds, kind, step):
    return sorted(i for i, k in kinds.items() if k == kind)[::step]


# ── Classification ──────────────────────────────────────────────────────────────

@pytest.mark.parametrize("args,expected", [
    ((True, "tv", 1, "ja", "ナルト"), aa.ANIME),
    ((False, "tv", 2, "ja", "今際の国のアリス"), aa.OTHER),  # série japonaise en prise de vues réelles
    ((True, "movie", 324857, None, "Spider-Man: Into the Spider-Verse"), aa.OTHER),
    ((True, "movie", 149, None, "AKIRA"), aa.ANIME),  # titre en lettres latines : la langue tranche
    ((True, "movie", 999_999_999, None, "となりのトトロ"), aa.ANIME),  # langue inconnue, kanas
    ((True, "movie", 999_999_999, None, "千年女優"), aa.UNCERTAIN),  # idéogrammes : chinois ou japonais ?
    ((True, "movie", 999_999_999, None, "Unknown"), aa.UNCERTAIN),
    ((True, "movie", 999_999_999, None, None), aa.UNCERTAIN),
    ((True, "tv", 3, "zh", "凸变英雄X"), aa.UNCERTAIN),
    ((True, "tv", 4, "fr", "Wakfu"), aa.OTHER),
    ((True, "tv", 105248, "en", "Cyberpunk: Edgerunners"), aa.ANIME),
    ((True, "tv", 149, "en", "Un numéro de film connu"), aa.OTHER),  # numéros films et séries distincts
])
def test_classify(args, expected):
    assert aa.classify(*args) == expected


def test_every_animated_film_of_the_catalogue_has_a_known_language():
    """Le fichier de langues couvre tout le catalogue et concorde avec les données TMDb d'origine."""
    selection = json.loads((ROOT / "data_pipeline/data/catalog_phase2/selection.json").read_text(encoding="utf-8"))
    tmdb = {int(film["id"]): film["original_language"] for film in selection}
    animated = {film["id"] for film in FILMS.values() if "Animation" in film["genres"]}
    assert animated <= set(aa._LANGUAGES)
    assert all(aa._LANGUAGES[i] == tmdb[i] for i in animated)


def test_imported_film_keeps_its_original_language(db, monkeypatch):
    data = {"id": 888_888_888, "title": "Film importé", "original_language": "ja", "release_date": "2020-01-01", "genres": []}
    monkeypatch.setattr(catalog_service, "fetch_tmdb_movie_details", lambda tmdb_id: data)
    monkeypatch.setattr(catalog_service, "extract_movie_palette", lambda details: None)
    movie = catalog_service.import_movie_from_tmdb(db, 888_888_888)
    try:
        assert movie.original_language == "ja"
    finally:
        db.delete(movie)
        db.commit()


# ── Titre choisi non-anime ──────────────────────────────────────────────────────

@pytest.mark.parametrize("discovery", DISCOVERY)
@pytest.mark.parametrize("movie_id", SPIDER_MAN_FILMS + SPIDER_VERSE)
def test_spider_man_gets_at_most_one_anime(db, kinds, movie_id, discovery):
    assert kinds[movie_id] == aa.OTHER
    results = _recommend(db, movie_id, discovery_slider=discovery)
    assert len(results) == 5
    assert _count(results, kinds, aa.ANIME, aa.UNCERTAIN) <= 1


@pytest.mark.parametrize("discovery", DISCOVERY)
@pytest.mark.parametrize("title", ["Breaking Bad", "Stranger Things", "Friends", "Arcane", "Alice in Borderland"])
def test_non_anime_series_gets_at_most_one_anime(db, kinds, title, discovery):
    results = _recommend(db, _series_id(title), discovery_slider=discovery)
    assert len(results) == 5
    assert _count(results, kinds, aa.ANIME, aa.UNCERTAIN) <= 1


def test_discovery_never_raises_the_share_of_anime(db, kinds):
    """Sur un échantillon varié (tous genres, films et séries), pas seulement les exemples ci-dessus."""
    sources = _sources(kinds, aa.OTHER, 25)
    assert len(sources) > 35
    totals = []
    for discovery in (0.0, 0.5, 1.0):
        counts = [_count(_recommend(db, i, discovery_slider=discovery), kinds, aa.ANIME, aa.UNCERTAIN) for i in sources]
        assert max(counts) <= 1
        totals.append(sum(counts))
    assert totals[0] >= totals[1] >= totals[2]


def test_a_clearly_better_anime_is_still_allowed():
    """L'anime n'est pas interdit : à affinité nettement supérieure, il passe devant."""
    other = aa.ranking_score(0.80, 1.0, aa.OTHER, aa.MODE_NON_ANIME)
    assert aa.ranking_score(0.90, 1.0, aa.ANIME, aa.MODE_NON_ANIME) > other
    assert aa.ranking_score(0.82, 1.0, aa.ANIME, aa.MODE_NON_ANIME) < other
    # Le bonus Découverte ne l'aide pas.
    assert aa.ranking_score(0.82, 1.4, aa.ANIME, aa.MODE_NON_ANIME) < other


# ── Titre choisi anime ──────────────────────────────────────────────────────────

@pytest.mark.parametrize("discovery", DISCOVERY)
@pytest.mark.parametrize("title", ["Naruto", "Death Note"])
def test_anime_series_gets_mostly_anime(db, kinds, title, discovery):
    results = _recommend(db, _series_id(title), discovery_slider=discovery)
    assert len(results) == 5
    assert _count(results, kinds, aa.ANIME) >= 3


@pytest.mark.parametrize("discovery", DISCOVERY)
@pytest.mark.parametrize("title", ["Haikyu!!", "Your Lie in April", "Monster"])
def test_other_genres_of_anime_get_at_least_as_many_anime_as_before(db, kinds, monkeypatch, title, discovery):
    """Sport, romance, policier : l'anime est favorisé, sans quota forcé s'il y a peu d'animes proches."""
    adapted = _count(_recommend(db, _series_id(title), discovery_slider=discovery), kinds, aa.ANIME)
    monkeypatch.setattr(aa, "reference_mode", lambda found: aa.MODE_NEUTRAL)
    neutral = _count(_recommend(db, _series_id(title), discovery_slider=discovery), kinds, aa.ANIME)
    assert adapted >= max(1, neutral)


@pytest.mark.parametrize("movie_id", ANIME_FILMS)
def test_anime_film_gets_mostly_anime(db, kinds, movie_id):
    assert _count(_recommend(db, movie_id), kinds, aa.ANIME) >= 3


def test_non_anime_titles_remain_possible_for_anime_sources(db, kinds):
    counts = [_count(_recommend(db, i), kinds, aa.ANIME) for i in _sources(kinds, aa.ANIME, 4)]
    assert sum(counts) / len(counts) > 3
    assert min(counts) < 5


def test_high_discovery_brings_different_anime(db, kinds):
    naruto = _series_id("Naruto")
    calm = {r["id"] for r in _recommend(db, naruto, discovery_slider=0.0)}
    bold = _recommend(db, naruto, discovery_slider=1.0)
    assert {r["id"] for r in bold if kinds[r["id"]] == aa.ANIME} - calm


# ── Cas particuliers ────────────────────────────────────────────────────────────

def test_mixed_or_uncertain_selection_stays_neutral():
    assert aa.reference_mode([aa.ANIME, aa.OTHER]) == aa.MODE_NEUTRAL
    assert aa.reference_mode([aa.UNCERTAIN]) == aa.MODE_NEUTRAL
    assert aa.reference_mode([aa.ANIME, aa.ANIME]) == aa.MODE_ANIME
    for kind in (aa.ANIME, aa.OTHER, aa.UNCERTAIN):
        assert aa.ranking_score(0.8, 1.2, kind, aa.MODE_NEUTRAL) == pytest.approx(0.96)


def test_affinity_percentages_keep_their_meaning(db):
    """Le score affiché reste affinité x Découverte, trié, sans bonus ni malus anime."""
    for source in (SPIDER_MAN_FILMS[0], _series_id("Naruto")):
        results = _recommend(db, source, discovery_slider=0.6)
        scores = [r["score"] for r in results]
        assert scores == sorted(scores, reverse=True)
        for r in results:
            factor = scoring.discovery_factor(r["vote_count"], 0.6)
            assert r["score"] == pytest.approx(min(1.0, r["base_similarity"] * factor), abs=2e-4)


def test_results_are_deterministic(db):
    assert _recommend(db, 557, discovery_slider=1.0) == _recommend(db, 557, discovery_slider=1.0)


def test_when_only_anime_is_left_the_best_ones_are_returned(db, kinds):
    """Limite souple : plutôt que des cases vides, les meilleurs animes restants, sans doublon."""
    animes = sorted(i for i, k in kinds.items() if k == aa.ANIME)
    others = [i for i in kinds if i not in animes[:4] and i != 557]
    results = _recommend(db, 557, exclude_ids=others)
    assert {r["id"] for r in results} == set(animes[:4])  # 4 candidats : 4 résultats, rien d'inventé
    assert _recommend(db, 557, exclude_ids=list(kinds)) == []


def test_pick_fills_with_the_remaining_titles_only_when_needed():
    limited = [True, True, False, False, True]
    assert aa.pick([0, 1, 2, 3, 4], limited, 3) == [0, 2, 3]
    assert aa.pick([0, 1, 2, 3, 4], limited, 5) == [0, 2, 3, 1, 4]
    assert aa.pick([0, 1, 2, 3, 4], limited, 10) == [0, 1, 2, 3, 4]
