"""
Tests de l'outil catalog_builder — 100 % hors ligne : TMDb est simulé par une fausse session.
"""

import itertools
import json
import random
from collections import Counter
from datetime import date

import pytest

from data_pipeline.catalog_builder import collect as collect_mod
from data_pipeline.catalog_builder import settings as S
from data_pipeline.catalog_builder.collect import (build_queries, build_shortlist, collect_candidates,
                                                   enrich, merge_candidates)
from data_pipeline.catalog_builder.report import build_watch_providers, selection_report
from data_pipeline.catalog_builder.rules import (bayesian_score, country_bucket, decade_label,
                                                 exclusion_reason, language_bucket, normalize_title,
                                                 primary_genre, year_of)
from data_pipeline.catalog_builder.selection import select_catalog, shortfalls
from data_pipeline.catalog_builder.tmdb_client import TmdbClient, TmdbError, read_api_key
from data_pipeline.catalog_builder.validate import validate_outputs

FAKE_KEY = "0123456789abcdef0123456789abcdef"

LANGS = ["en"] * 12 + ["fr", "ja", "ko", "es", "it", "de", "hi", "zh", "pt", "sv"]
COUNTRIES = {"en": ["US", "US", "US", "GB", "CA"], "fr": ["FR"], "ja": ["JP"], "ko": ["KR"], "es": ["ES"],
             "it": ["IT"], "de": ["DE"], "hi": ["IN"], "zh": ["CN"], "pt": ["BR"], "sv": ["SE"]}
GENRES = ["Drama"] * 6 + ["Comedy"] * 3 + ["Thriller", "Action", "Crime", "Science Fiction", "Horror",
          "Animation", "Romance", "Adventure", "Fantasy", "Mystery", "War", "History", "Western",
          "Music", "Family", "Documentary"]


def make_movie(i, rng):
    lang = rng.choice(LANGS)
    year = rng.choice([1935, 1955, 1965, 1975, 1985, 1995, 2005, 2012, 2014, 2016, 2018, 2022])
    genre = rng.choice(GENRES)
    return {
        "id": 1000 + i, "title": f"Film {i}", "original_title": f"Film {i}", "original_language": lang,
        "release_date": f"{year}-06-15", "runtime": 100, "overview": "Un synopsis suffisamment long pour passer le filtre.",
        "poster_path": f"/p{i}.jpg", "backdrop_path": f"/b{i}.jpg",
        "vote_average": round(rng.uniform(6.4, 8.8), 1), "vote_count": rng.randint(1200, 20000),
        "popularity": 10.0, "genres": [genre], "countries": [rng.choice(COUNTRIES[lang])],
        "collection_id": None, "imdb_id": f"tt{i}", "adult": False, "status": "Released",
        "providers": [{"id": 8, "name": "Netflix", "logo_path": "/n.png"}] if i % 2 else [],
    }


class FakeResponse:
    def __init__(self, status, payload=None, headers=None):
        self.status_code, self._payload, self.headers = status, payload or {}, headers or {}

    def json(self):
        return self._payload


class FakeSession:
    """Imite TMDb : /discover/movie renvoie les films à la suite ; /movie/{id} les détails."""

    def __init__(self, movies):
        self.movies = {m["id"]: m for m in movies}
        self.calls = []

    def get(self, url, params=None, headers=None, timeout=None):
        self.calls.append((url, dict(params or {}), dict(headers or {})))
        path = url.split("/3", 1)[1]
        if path == "/discover/movie":
            ordered = sorted(self.movies.values(), key=lambda m: -m["vote_count"])
            page = params.get("page", 1)
            chunk = ordered[(page - 1) * 20: page * 20]
            results = [{k: m[k] for k in ("id", "title", "release_date", "poster_path", "vote_average",
                                          "vote_count", "original_language", "popularity", "overview")}
                       | {"genre_ids": [], "adult": False, "video": False} for m in chunk]
            return FakeResponse(200, {"results": results, "total_pages": 10})
        movie = self.movies.get(int(path.rsplit("/", 1)[1]))
        if not movie:
            return FakeResponse(404)
        raw = {**movie, "genres": [{"id": 1, "name": g} for g in movie["genres"]],
               "production_countries": [{"iso_3166_1": c} for c in movie["countries"]],
               "belongs_to_collection": {"id": movie["collection_id"]} if movie["collection_id"] else None,
               "watch/providers": {"results": {"FR": {"flatrate": [
                   {"provider_id": p["id"], "provider_name": p["name"], "logo_path": p["logo_path"]}
                   for p in movie["providers"]]}}}}
        return FakeResponse(200, raw)


@pytest.fixture
def world():
    rng = random.Random(7)
    return [make_movie(i, rng) for i in range(2500)]


# ── Client ──────────────────────────────────────────────────────────────────────

def test_key_missing_raises_without_leaking(monkeypatch):
    monkeypatch.delenv("TMDB_API_KEY", raising=False)
    with pytest.raises(TmdbError):
        read_api_key()


def test_v3_key_sent_as_param_and_v4_token_as_header():
    s = FakeSession([])
    TmdbClient(FAKE_KEY, session=s, delay=0).get("/discover/movie")
    assert s.calls[0][1]["api_key"] == FAKE_KEY
    token = "eyJ" + "a" * 40
    s2 = FakeSession([])
    TmdbClient(token, session=s2, delay=0).get("/discover/movie")
    assert "api_key" not in s2.calls[0][1] and s2.calls[0][2]["Authorization"] == f"Bearer {token}"


def test_errors_never_contain_the_key():
    class Broken:
        def get(self, *a, **k):
            raise ConnectionError(f"https://x/3/y?api_key={FAKE_KEY}")

    with pytest.raises(TmdbError) as exc:
        TmdbClient(FAKE_KEY, session=Broken(), delay=0).get("/movie/1")
    assert FAKE_KEY not in str(exc.value) and FAKE_KEY not in repr(exc.value.__cause__)

    class Denied:
        def get(self, *a, **k):
            return FakeResponse(401)

    with pytest.raises(TmdbError) as exc:
        TmdbClient(FAKE_KEY, session=Denied(), delay=0).get("/movie/1")
    assert FAKE_KEY not in str(exc.value)


def test_retry_on_429(monkeypatch):
    monkeypatch.setattr("data_pipeline.catalog_builder.tmdb_client.time.sleep", lambda s: None)
    answers = iter([FakeResponse(429, headers={"Retry-After": "0"}), FakeResponse(200, {"ok": 1})])

    class Flaky:
        def get(self, *a, **k):
            return next(answers)

    assert TmdbClient(FAKE_KEY, session=Flaky(), delay=0).get("/x") == {"ok": 1}


# ── Règles ──────────────────────────────────────────────────────────────────────

def test_helpers():
    assert year_of("1994-09-23") == 1994 and year_of("") is None and year_of("1994") is None
    assert decade_label(1949) == "<1950" and decade_label(1994) == "1990" and decade_label(None) == "unknown"
    assert language_bucket("cn") == "zh" and language_bucket("sv") == "other" and language_bucket("en") == "en"
    assert country_bucket("fr") == "FR" and country_bucket("BR") == "other"
    assert primary_genre(["Drama", "Western"]) == "Western"
    assert normalize_title("Amélie, d'un film!") == "amelie d un film"
    assert bayesian_score({"vote_average": 8.5, "vote_count": 20}) < bayesian_score({"vote_average": 8.0, "vote_count": 20000})


def test_exclusion_reasons():
    ok = make_movie(1, random.Random(1))
    ok.update(release_date="2010-01-01", vote_average=7.5, vote_count=5000, original_language="en")
    assert exclusion_reason(ok) is None
    cases = {
        "affiche manquante": {"poster_path": None},
        "synopsis absent ou trop court": {"overview": "court"},
        "contenu adulte": {"adult": True},
        "pas encore sorti": {"release_date": date(date.today().year + 1, 1, 1).isoformat()},
        "téléfilm (TV Movie)": {"genres": ["Drama", "TV Movie"]},
        "trop peu de votes (film mal documenté)": {"vote_count": 50},
        "pays de production inconnu": {"countries": []},
    }
    for reason, change in cases.items():
        assert exclusion_reason({**ok, **change}) == reason
    assert "durée" in exclusion_reason({**ok, "runtime": 20})
    assert "note" in exclusion_reason({**ok, "vote_average": 5.0})
    # Seuil assoupli pour un vieux film non anglophone.
    old = {**ok, "release_date": "1955-01-01", "original_language": "ja", "vote_count": 400}
    assert exclusion_reason(old) is None


def test_quota_tables_are_consistent():
    for quotas in (S.GENRE_QUOTAS, S.DECADE_QUOTAS, S.LANGUAGE_QUOTAS, S.COUNTRY_QUOTAS):
        assert sum(lo for lo, _ in quotas.values()) <= 1.0 <= sum(hi for _, hi in quotas.values())
        assert all(lo <= hi for lo, hi in quotas.values())
    assert set(S.GENRE_QUOTAS) == set(S.GENRE_RARITY_ORDER)


# ── Sélection ───────────────────────────────────────────────────────────────────

def test_selection_respects_quotas_locks_and_duplicates(world):
    locked = [m["id"] for m in world[:20]]
    world[100]["collection_id"] = world[101]["collection_id"] = world[102]["collection_id"] = 5
    world[103]["collection_id"] = world[104]["collection_id"] = 5
    world[200]["title"], world[200]["release_date"] = world[201]["title"], world[201]["release_date"]
    world[300]["poster_path"] = None
    enriched = {str(m["id"]): m for m in world}
    result = select_catalog(enriched, locked, target=300)
    selected = result["selected"]

    ids = [m["id"] for m in selected]
    assert len(selected) == 300 and len(ids) == len(set(ids))
    assert set(locked) <= set(ids)
    assert Counter(m["collection_id"] for m in selected)[5] <= S.MAX_PER_COLLECTION
    assert not ({world[200]["id"], world[201]["id"]} <= set(ids))
    assert 1300 not in ids
    reasons = {e["id"]: e["reason"] for e in result["excluded"]}
    assert reasons[1300] == "affiche manquante"

    for dim in ("genre", "decade", "language", "country"):
        counts = Counter(m["cells"][dim] for m in selected)
        quotas = {"genre": S.GENRE_QUOTAS, "decade": S.DECADE_QUOTAS,
                  "language": S.LANGUAGE_QUOTAS, "country": S.COUNTRY_QUOTAS}[dim]
        for cell, (lo, hi) in quotas.items():
            assert counts[cell] <= int(hi * 300) + 0, (dim, cell)
    assert shortfalls(selected, 300) == []
    # Le monde est dominé par Drama/anglais/US : sans quotas, le catalogue serait beaucoup plus déséquilibré.
    assert Counter(m["cells"]["language"] for m in selected)["en"] <= 0.55 * 300


def test_selection_is_deterministic(world):
    enriched = {str(m["id"]): m for m in world[:800]}
    a = select_catalog(enriched, [], target=100)
    b = select_catalog(enriched, [], target=100)
    assert [m["id"] for m in a["selected"]] == [m["id"] for m in b["selected"]]


def test_shortfall_reported_when_pool_too_small(world):
    only_english = {str(m["id"]): m for m in world if m["original_language"] == "en"}
    selected = select_catalog(only_english, [], target=100)["selected"]
    assert any("language=fr" in p for p in shortfalls(selected, 100))


# ── Chaîne complète avec TMDb simulé ────────────────────────────────────────────

def test_full_pipeline_offline_and_key_never_written(world, tmp_path, monkeypatch):
    monkeypatch.setattr(collect_mod, "DISCOVER_CACHE", tmp_path / "discover.json")
    monkeypatch.setattr(collect_mod, "DETAILS_CACHE", tmp_path / "details.json")
    session = FakeSession(world)
    client = TmdbClient(FAKE_KEY, session=session, delay=0)
    queries = build_queries()[:6]
    assert len({q["key"] for q in build_queries()}) == len(build_queries())

    cache = collect_candidates(client, log=lambda m: None, queries=queries)
    assert len(cache) == 6
    calls_before = len(session.calls)
    collect_candidates(client, log=lambda m: None, queries=queries)        # reprise : rien à refaire
    assert len(session.calls) == calls_before

    candidates = merge_candidates(cache)
    locked = [1000, 1001]
    shortlist = build_shortlist(candidates, locked)
    assert shortlist[:2] == locked and len(shortlist) == len(set(shortlist))
    details = enrich(client, shortlist, log=lambda m: None)
    assert details[str(shortlist[2])]["genres"]

    selected = select_catalog(details, locked, target=50)["selected"]
    providers = build_watch_providers(selected)
    for m in selected:
        m.pop("providers", None)
    outcome = validate_outputs(selected, providers, locked, [], target=len(selected))
    assert outcome["errors"] == []

    files_text = [p.read_text(encoding="utf-8") for p in tmp_path.iterdir()]
    files_text += [json.dumps(selected), json.dumps(providers)]
    assert all(FAKE_KEY not in t for t in files_text)
    assert "Sélectionnés" in selection_report({"selected": selected, "excluded": [], "target": len(selected)})


def test_validate_detects_problems_and_secrets():
    movie = make_movie(1, random.Random(1))
    movie["cells"] = {"genre": "Drama", "decade": "2010", "language": "en", "country": "US"}
    movie["existing"] = False
    dup = {**movie, "id": 2}
    bad = validate_outputs([movie, dup], {"1001": [], "2": [{"id": 1}]}, [999], ["api_key=abc"], target=2)
    joined = " ".join(bad["errors"])
    for expected in ("doublon titre/année", "films actuels absents", "watch_providers", "clé/jeton"):
        assert expected in joined


# ── Corrections après revue (404, présélection par genre) ───────────────────────

class SessionWith404(FakeSession):
    """Comme FakeSession, mais certains films répondent 404."""

    def __init__(self, movies, missing):
        super().__init__(movies)
        self.missing = set(missing)

    def get(self, url, params=None, headers=None, timeout=None):
        if url.rsplit("/", 1)[-1].isdigit() and int(url.rsplit("/", 1)[-1]) in self.missing:
            self.calls.append((url, dict(params or {}), dict(headers or {})))
            return FakeResponse(404)
        return super().get(url, params, headers, timeout)


def test_404_in_middle_of_enrich_is_noted_and_collection_continues(world, tmp_path, monkeypatch):
    monkeypatch.setattr(collect_mod, "DETAILS_CACHE", tmp_path / "details.json")
    session = SessionWith404(world, missing=[1003])
    client = TmdbClient(FAKE_KEY, session=session, delay=0)
    details = enrich(client, [1001, 1002, 1003, 1004, 1005], log=lambda m: None)
    assert details["1003"] == {"id": 1003, "not_found": True}
    assert details["1004"]["title"] and details["1005"]["title"]       # les films suivants sont bien collectés
    calls = len(session.calls)
    enrich(client, [1001, 1002, 1003, 1004, 1005], log=lambda m: None)  # reprise : le 404 n'est PAS redemandé
    assert len(session.calls) == calls


def test_404_is_listed_in_exclusions_and_a_missing_current_film_is_flagged(world):
    enriched = {str(m["id"]): m for m in world[:300]}
    enriched["1005"] = {"id": 1005, "not_found": True}
    enriched["1006"] = {"id": 1006, "not_found": True}
    result = select_catalog(enriched, [1000, 1006], target=60)
    reasons = {e["id"]: e["reason"] for e in result["excluded"]}
    assert "404" in reasons[1005]
    assert "ACTUEL" in reasons[1006]
    ids = {m["id"] for m in result["selected"]}
    assert 1000 in ids and 1005 not in ids and 1006 not in ids


def test_shortlist_is_capped_and_keeps_minority_genres(monkeypatch):
    monkeypatch.setattr(S, "SHORTLIST_SIZE", 200)
    rng = random.Random(3)
    genre_ids = {"Western": 37, "Music": 10402}
    candidates = {}
    for i in range(1200):                      # 1 200 drames très bien notés
        candidates[i] = _discover_item(i, 18, rng, votes=9000)
    for i in range(1200, 1260):                # seulement 60 westerns/musiques, moins bien notés
        gid = genre_ids["Western"] if i % 2 else genre_ids["Music"]
        candidates[i] = _discover_item(i, gid, rng, votes=1500)
    shortlist = build_shortlist(candidates, locked_ids=[0])
    assert len(shortlist) <= 200 and len(shortlist) == len(set(shortlist)) and shortlist[0] == 0
    westerns = [i for i in shortlist if i >= 1200 and i % 2]
    musicals = [i for i in shortlist if i >= 1200 and i % 2 == 0]
    # Moins bien notés que les 1 200 drames : sans budget par genre, aucun n'aurait été gardé.
    assert len(westerns) >= 3 and len(musicals) >= 3


def _discover_item(i, genre_id, rng, votes):
    return {"id": i, "title": f"F{i}", "release_date": f"{rng.choice([1955, 1975, 1995, 2015])}-05-05",
            "poster_path": "/p.jpg", "vote_average": 7.5, "vote_count": votes + i,
            "original_language": rng.choice(["en", "fr", "ja"]), "genre_ids": [genre_id],
            "adult": False, "video": False}


def test_shortlist_default_size_matches_plan():
    assert S.SHORTLIST_SIZE == 1800


# ── Ajouts : seed candidat, verrou, journal d'exécution ──────────────────────────

def test_retries_and_statuses_are_counted(monkeypatch):
    monkeypatch.setattr("data_pipeline.catalog_builder.tmdb_client.time.sleep", lambda s: None)
    answers = iter([FakeResponse(429, headers={"Retry-After": "0"}), FakeResponse(503), FakeResponse(200, {"ok": 1})])

    class Flaky:
        def get(self, *a, **k):
            return next(answers)

    client = TmdbClient(FAKE_KEY, session=Flaky(), delay=0)
    client.get("/x")
    assert (client.request_count, client.retry_count) == (3, 2)
    assert client.status_counts == {"429": 1, "503": 1}


def test_seed_candidate_keeps_current_entries_verbatim(world):
    from data_pipeline.catalog_builder.report import build_seed_candidate
    current = [{"tmdb_id": m["id"], "title": m["title"], "year": 1999, "category": "crime_noir",
                "atmosphere_seeds": ["dark"]} for m in world[:10]]
    result = select_catalog({str(m["id"]): m for m in world}, [m["tmdb_id"] for m in current], target=200)
    seed = build_seed_candidate(current, result["selected"])
    assert seed[:10] == current                       # recopiés à l'identique, même ordre
    assert len(seed) == 200 and len({e["tmdb_id"] for e in seed}) == 200
    assert all(e["category_auto"] and e["atmosphere_seeds"] == [] for e in seed[10:])
    assert all(set(e) >= {"tmdb_id", "title", "year", "category"} for e in seed)


def test_second_collection_is_refused_while_locked(tmp_path, monkeypatch):
    from data_pipeline.catalog_builder import __main__ as cli
    monkeypatch.setattr(cli, "LOCK_FILE", tmp_path / "collect.lock")
    cli._acquire_lock()
    with pytest.raises(SystemExit):
        cli._acquire_lock()
    (tmp_path / "collect.lock").unlink()
    cli._acquire_lock()                               # libéré → de nouveau possible


def test_secret_check_ignores_ring_bearer_but_catches_tokens_and_the_real_key():
    from data_pipeline.catalog_builder.validate import SECRET_PATTERN
    assert not SECRET_PATTERN.search("Frodo, the ring-bearer and his fellowship")
    assert SECRET_PATTERN.search("Authorization: Bearer abcdefghijklmnopqrstuvwxyz012345")
    assert SECRET_PATTERN.search(FAKE_KEY)
    outcome = validate_outputs([], {}, [], ["texte contenant zzz-secret-zzz"], target=0, real_key="zzz-secret-zzz")
    assert any("CLÉ TMDB" in e for e in outcome["errors"])


# ── Finalisation : plateformes, catégories, réparation des quotas ─────────────────

def test_production_rule_for_providers():
    from data_pipeline.catalog_builder.report import build_watch_providers, production_providers
    p = lambda i, n: {"id": i, "name": n, "logo_path": f"/{i}.png"}
    kinds = {"flatrate": [p(8, "Netflix"), p(9, "Netflix Standard with Ads")], "free": [], "ads": [],
             "rent": [p(3, "Orange VOD"), p(2, "Apple TV Store")], "buy": [p(10, "YouTube")]}
    assert [x["name"] for x in production_providers(kinds)] == ["Netflix", "Apple TV"]   # location/achat ignorés sauf Apple TV
    only_rent = {"flatrate": [], "free": [], "ads": [], "rent": [p(3, "Orange VOD")], "buy": []}
    assert production_providers(only_rent) == []                                            # louer n'est pas « disponible »
    assert [x["name"] for x in production_providers({"ads": [p(5, "Pluto TV")]})] == ["Pluto TV"]
    # cache par type prioritaire ; sinon ancien format conservé tel quel (provisoire)
    movies = [{"id": 1, "providers": [p(3, "Orange VOD")]}, {"id": 2, "providers": []}]
    out = build_watch_providers(movies, {"1": only_rent})
    assert out == {"1": [], "2": []}


def test_category_suggestion_follows_current_catalogue_conventions():
    from data_pipeline.catalog_builder.report import suggest_category
    film = lambda genres, primary: {"genres": genres, "cells": {"genre": primary}}
    assert suggest_category(film(["Family", "Animation", "Comedy"], "Family")) == "animation"
    assert suggest_category(film(["Drama", "Western"], "Western")) == "world_cinema_classic"
    assert suggest_category(film(["Crime", "Drama"], "Crime")) == "crime_noir"


def test_quota_repair_never_trades_a_better_film_for_a_worse_one(world):
    enriched = {str(m["id"]): m for m in world[:600]}
    result = select_catalog(enriched, [], target=300)
    by_id = {str(m["id"]): m for m in world}
    for swap in result["swaps"]:
        assert bayesian_score(by_id[str(swap["added"])]) >= bayesian_score(by_id[str(swap["removed"])])
    assert len({m["id"] for m in result["selected"]}) == len(result["selected"])


def test_refresh_providers_is_resumable(tmp_path, monkeypatch):
    monkeypatch.setattr(collect_mod, "PROVIDERS_CACHE", tmp_path / "providers.json")
    calls = []

    class Client:
        def get(self, path, params=None):
            calls.append(path)
            return {"id": 1, "results": {"FR": {"flatrate": [{"provider_id": 8, "provider_name": "Netflix"}]}}}

    collect_mod.refresh_providers(Client(), [1, 2], log=lambda s: None)
    collect_mod.refresh_providers(Client(), [1, 2, 3], log=lambda s: None)
    assert calls == ["/movie/1/watch/providers", "/movie/2/watch/providers", "/movie/3/watch/providers"]
    cache = json.loads((tmp_path / "providers.json").read_text(encoding="utf-8"))
    assert cache["1"]["flatrate"][0]["name"] == "Netflix" and cache["1"]["rent"] == []


def test_tv_specials_listed_in_settings_are_excluded():
    from data_pipeline.catalog_builder.rules import exclusion_reason
    film = {"id": 691179, "title": "Friends: The Reunion", "release_date": "2021-05-27"}
    assert "émission spéciale TV" in exclusion_reason(film)


def test_candidate_providers_keep_subscription_only():
    from data_pipeline.catalog_builder.report import build_watch_providers, subscription_providers
    p = lambda i, n: {"id": i, "name": n, "logo_path": f"/{i}.png"}
    kinds = {"flatrate": [p(8, "Netflix"), p(9, "Netflix Standard with Ads"), p(10, "Canal+ Amazon Channel")],
             "free": [p(1, "Arte")], "ads": [p(5, "Pluto TV")],
             "rent": [p(2, "Apple TV Store"), p(3, "Orange VOD")], "buy": [p(4, "YouTube")]}
    assert [x["name"] for x in subscription_providers(kinds)] == ["Netflix", "Canal+"]
    no_subscription = {"flatrate": [], "free": [p(1, "Arte")], "ads": [p(5, "Pluto TV")],
                       "rent": [p(2, "Apple TV Store")], "buy": []}
    assert subscription_providers(no_subscription) == []          # film conservé, simplement sans badge
    assert build_watch_providers([{"id": 7, "providers": [p(2, "x")]}], {"7": kinds})["7"][0]["name"] == "Netflix"


# ── Normalisation des plateformes (décisions du 18/12/2026) ───────────────────────

def _offer(i, n):
    return {"id": i, "name": n, "logo_path": f"/{i}.png"}


def test_apple_tv_plus_and_apple_tv_store_are_distinct():
    from data_pipeline.catalog_builder.platforms import all_offers, display_providers
    kinds = {"flatrate": [_offer(350, "Apple TV"), _offer(2243, "Apple TV Amazon Channel")],
             "rent": [_offer(2, "Apple TV Store")], "buy": [_offer(2, "Apple TV Store")]}
    badges = display_providers(kinds)
    assert badges == [{"id": 350, "name": "Apple TV", "logo_path": "/350.png", "access": "abonnement"}]
    store_only = {"rent": [_offer(2, "Apple TV Store")], "buy": [_offer(2, "Apple TV Store")]}
    assert display_providers(store_only) == []                           # la boutique n'est jamais un badge
    offers = all_offers(store_only)
    assert offers["rent"][0]["name"] == "Apple TV Store" and offers["flatrate"] == []


def test_paramount_variants_give_a_single_badge():
    from data_pipeline.catalog_builder.platforms import display_providers
    kinds = {"flatrate": [_offer(582, "Paramount+ Amazon Channel"), _offer(531, "Paramount Plus"),
                          _offer(2303, "Paramount Plus Premium")]}
    badges = display_providers(kinds)
    assert [(b["id"], b["name"]) for b in badges] == [(531, "Paramount+")]
    assert badges[0]["logo_path"] == "/531.png"                          # logo de l'offre de référence


def test_canonical_table_merges_only_variants_of_the_same_service():
    from data_pipeline.catalog_builder.platforms import canonical_name, display_providers
    assert canonical_name(1796, "Netflix Standard with Ads") == "Netflix"
    assert canonical_name(2173, "Anime Digital Network Amazon Channel") == canonical_name(415, "Animation Digital Network")
    assert canonical_name(1737, "INA  madelen Amazon Channel") == "INA madelen"
    assert canonical_name(685, "Cine+ OCS Amazon Channel ") == "Ciné+ OCS"
    assert canonical_name(9999, "Sony Pictures Core Amazon Channel") == "Sony Pictures Core"
    # services différents : jamais fusionnés
    kinds = {"flatrate": [_offer(381, "Canal+"), _offer(685, "Cine+ OCS Amazon Channel "),
                          _offer(2785, "JustWatch TV Plus")], "free": [_offer(2786, "JustWatch TV Free")]}
    assert [b["name"] for b in display_providers(kinds)] == ["Canal+", "Ciné+ OCS", "JustWatch TV Plus", "JustWatch TV Free"]


def test_free_offers_are_shown_and_rent_buy_are_not():
    from data_pipeline.catalog_builder.platforms import display_providers
    kinds = {"flatrate": [], "free": [_offer(234, "Arte")], "ads": [_offer(300, "Pluto TV")],
             "rent": [_offer(3, "Orange VOD")], "buy": [_offer(10, "YouTube")]}
    badges = display_providers(kinds)
    assert [(b["name"], b["access"]) for b in badges] == [("Arte", "gratuit"), ("Pluto TV", "gratuit avec pub")]
    rent_buy_only = {"rent": [_offer(3, "Orange VOD")], "buy": [_offer(10, "YouTube")]}
    assert display_providers(rent_buy_only) == []
    # un service présent en abonnement et en gratuit n'apparaît qu'une fois (abonnement d'abord)
    both = {"flatrate": [_offer(1967, "Molotov TV")], "ads": [_offer(1967, "Molotov TV")]}
    assert [(b["name"], b["access"]) for b in display_providers(both)] == [("Molotov TV", "abonnement")]


def test_film_without_any_offer_is_kept_without_error():
    from data_pipeline.catalog_builder.platforms import all_offers, display_providers, summary
    from data_pipeline.catalog_builder.report import build_watch_providers
    assert display_providers({}) == [] and display_providers({k: [] for k in ("flatrate", "rent")}) == []
    assert build_watch_providers([{"id": 5, "providers": []}], {"5": {}}) == {"5": []}
    offers = {"5": all_offers({})}
    assert summary(offers) == ({"flatrate": 0, "free": 0, "ads": 0, "rent": 0, "buy": 0}, 1)


def test_all_offers_keeps_every_original_offer_separated_by_kind():
    from data_pipeline.catalog_builder.platforms import all_offers
    kinds = {"flatrate": [_offer(8, "Netflix"), _offer(1796, "Netflix Standard with Ads")],
             "rent": [_offer(2, "Apple TV Store"), _offer(3, "Orange VOD")], "buy": [_offer(10, "YouTube")]}
    offers = all_offers(kinds)
    assert offers["flatrate"] == [{"id": 8, "name": "Netflix", "tmdb_ids": [8, 1796], "logo_path": "/8.png"}]
    kept_ids = {i for entries in offers.values() for e in entries for i in e["tmdb_ids"]}
    assert kept_ids == {8, 1796, 2, 3, 10}                              # aucune offre perdue
    assert [e["name"] for e in offers["rent"]] == ["Apple TV Store", "Orange VOD"]


def test_validate_rejects_duplicate_badges_and_apple_tv_store():
    movie = {"id": 1, "title": "A", "release_date": "2000-01-01", "overview": "x" * 50, "poster_path": "/a.jpg",
             "backdrop_path": "/b.jpg", "vote_average": 7, "vote_count": 2000, "genres": ["Drama"],
             "original_language": "en", "countries": ["US"], "cells": {"genre": "Drama", "decade": "2000",
                                                                         "language": "en", "country": "US"}}
    dup = {"1": [{"id": 531, "name": "Paramount+", "logo_path": None}, {"id": 582, "name": "Paramount+", "logo_path": None}]}
    store = {"1": [{"id": 2, "name": "Apple TV", "logo_path": None}]}
    assert any("double" in e for e in validate_outputs([movie], dup, [], [], target=1)["errors"])
    assert any("Apple TV Store" in e for e in validate_outputs([movie], store, [], [], target=1)["errors"])
