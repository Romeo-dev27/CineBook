"""
Liens externes de la fiche (P1) :
  - IMDb : identifiant validé, URL exacte du titre, films et séries, absence de lien trompeur ;
  - plateformes : un lien direct n'est conservé que s'il est en https ; sinon il est ignoré.
"""

import pytest

import external_links_service as els
import watch_providers_service as wps
from models import TV_ID_OFFSET
from tmdb_importer import TmdbIntegrationError

from test_series import env  # noqa: F401  (fixture pytest : client + base isolée avec les films 603, 1396, 152601)


@pytest.fixture(autouse=True)
def _clean_cache():
    els.clear_cache()
    yield
    els.clear_cache()


def _fake_tmdb(monkeypatch, responses):
    calls = []

    def fake(path, params=None, not_found="x"):
        calls.append(path)
        value = responses.get(path)
        if isinstance(value, Exception):
            raise value
        if value is None:
            raise TmdbIntegrationError(not_found, status_code=404)
        return value

    monkeypatch.setattr(els, "_tmdb_get_json", fake)
    return calls


# ── IMDb : validation ─────────────────────────────────────────────────────────

@pytest.mark.parametrize("value", ["tt0133093", "tt1234567", "tt12345678", " tt0133093 "])
def test_valid_imdb_ids(value):
    assert els.valid_imdb_id(value) == value.strip()


@pytest.mark.parametrize("value", [None, "", "133093", "tt", "tt12", "nm0000206", "tt0133093/../x", "TT0133093", 133093, "tt0133093?x=1"])
def test_invalid_imdb_ids_are_rejected(value):
    assert els.valid_imdb_id(value) is None
    assert els.imdb_url(value) is None


def test_imdb_url_points_to_the_exact_title_page():
    assert els.imdb_url("tt0133093") == "https://www.imdb.com/title/tt0133093/"


# ── IMDb : service et API ─────────────────────────────────────────────────────

def test_movie_and_series_use_their_own_tmdb_endpoint(env, monkeypatch):
    client, _ = env
    calls = _fake_tmdb(monkeypatch, {
        "/movie/603/external_ids": {"imdb_id": "tt0133093"},
        "/tv/1396/external_ids": {"imdb_id": "tt0903747"},
    })
    movie = client.get("/api/movies/603").json()
    assert movie["media_type"] == "movie"
    res = client.get("/api/movies/603/external-links")
    assert res.status_code == 200
    assert res.json() == {"imdb_id": "tt0133093", "imdb_url": "https://www.imdb.com/title/tt0133093/"}
    assert calls == ["/movie/603/external_ids"]
    # Une série qui partage le numéro TMDb 1396 avec un film n'est jamais confondue avec lui.
    assert els.get_imdb_id("tv", 1396) == "tt0903747"
    assert calls[-1] == "/tv/1396/external_ids"


def test_series_from_the_catalogue_gets_the_tv_endpoint(env, monkeypatch):
    client, factory = env
    from models import Movie
    with factory() as db:
        db.add(Movie(id=TV_ID_OFFSET + 555, tmdb_id=555, media_type="tv", title="Série test", year=2020,
                     vote_average=7.0, vote_count=10, popularity=1.0, pacing=0.5))
        db.commit()
    calls = _fake_tmdb(monkeypatch, {"/tv/555/external_ids": {"imdb_id": "tt7654321"}})
    res = client.get(f"/api/movies/{TV_ID_OFFSET + 555}/external-links")
    assert res.json()["imdb_url"] == "https://www.imdb.com/title/tt7654321/"
    assert calls == ["/tv/555/external_ids"]


def test_absent_imdb_id_gives_no_link(env, monkeypatch):
    client, _ = env
    _fake_tmdb(monkeypatch, {"/movie/603/external_ids": {"imdb_id": None}})
    assert client.get("/api/movies/603/external-links").json() == {"imdb_id": None, "imdb_url": None}


def test_malformed_imdb_id_from_tmdb_is_ignored(env, monkeypatch):
    client, _ = env
    _fake_tmdb(monkeypatch, {"/movie/603/external_ids": {"imdb_id": "https://evil.example/x"}})
    assert client.get("/api/movies/603/external-links").json() == {"imdb_id": None, "imdb_url": None}


def test_tmdb_failure_gives_no_link_without_error_and_is_not_cached(env, monkeypatch):
    client, _ = env
    _fake_tmdb(monkeypatch, {"/movie/603/external_ids": TmdbIntegrationError("panne", status_code=502)})
    res = client.get("/api/movies/603/external-links")
    assert res.status_code == 200 and res.json() == {"imdb_id": None, "imdb_url": None}
    # Juste après la panne, TMDb n'est pas redemandé (pas de rafale d'appels).
    calls = _fake_tmdb(monkeypatch, {"/movie/603/external_ids": {"imdb_id": "tt0133093"}})
    assert client.get("/api/movies/603/external-links").json()["imdb_id"] is None
    assert calls == []
    # Délai écoulé, le service revient : le lien apparaît, la panne n'a pas été mémorisée définitivement.
    monkeypatch.setattr(els, "RETRY_AFTER_FAILURE", 0.0)
    assert client.get("/api/movies/603/external-links").json()["imdb_id"] == "tt0133093"


def test_result_is_cached_after_first_success(env, monkeypatch):
    client, _ = env
    calls = _fake_tmdb(monkeypatch, {"/movie/603/external_ids": {"imdb_id": "tt0133093"}})
    client.get("/api/movies/603/external-links")
    client.get("/api/movies/603/external-links")
    assert calls == ["/movie/603/external_ids"]


def test_unknown_title_is_404(env):
    client, _ = env
    assert client.get("/api/movies/987654/external-links").status_code == 404


# ── Plateformes : lien direct ─────────────────────────────────────────────────

@pytest.mark.parametrize("url", [
    "https://www.netflix.com/title/80057281",
    "https://www.disneyplus.com/movies/x/abc",
])
def test_https_provider_url_is_kept(url):
    entry = wps._provider_entry({"id": 8, "name": "Netflix", "url": url}, "flatrate")
    assert entry["url"] == url


@pytest.mark.parametrize("url", [
    None, "", "   ", 42, "netflix.com/title/1", "http://www.netflix.com/title/1", "javascript:alert(1)",
    "https://", "ftp://x.com/a", "https://user:pw@www.netflix.com/title/1", "//netflix.com/x",
])
def test_missing_or_invalid_provider_url_is_dropped(url):
    entry = wps._provider_entry({"id": 8, "name": "Netflix", "url": url}, "flatrate")
    assert "url" not in entry
    assert entry == {"id": 8, "name": "Netflix", "logo_path": None, "access": "abonnement"}


def test_url_flows_through_the_api_per_country(tmp_path, monkeypatch):
    import json
    data = {"tv:1396": {
        "DZ": {"flatrate": [{"id": 8, "name": "Netflix", "logo_path": None, "url": "https://www.netflix.com/title/1"}]},
        "FR": {"flatrate": [{"id": 337, "name": "Disney+", "logo_path": None}]},
    }}
    (tmp_path / wps.TV_FILE_NAME).write_text(json.dumps(data), encoding="utf-8")
    monkeypatch.setattr(wps, "LOCAL_DATA_DIR", tmp_path)
    monkeypatch.setattr(wps, "ROOT_DATA_DIR", tmp_path / "absent")
    service = wps.WatchProvidersService()
    dz = service.get_providers_for_title("tv", 1396, "DZ")
    fr = service.get_providers_for_title("tv", 1396, "FR")
    assert dz[0]["url"] == "https://www.netflix.com/title/1"   # lien du pays DZ uniquement
    assert "url" not in fr[0]                                  # FR : pas de lien fourni, aucun lien déduit


# ── IMDb : réponses TMDb incomplètes et délais dépassés ───────────────────────

@pytest.mark.parametrize("payload", [{}, [], "tt0133093", {"imdb_id": 133093}, {"imdb_id": ""}, {"imdb_id": "tt12"}])
def test_incomplete_or_wrongly_typed_tmdb_payload_gives_no_link(env, monkeypatch, payload):
    client, _ = env
    _fake_tmdb(monkeypatch, {"/movie/603/external_ids": payload})
    res = client.get("/api/movies/603/external-links")
    assert res.status_code == 200
    assert res.json() == {"imdb_id": None, "imdb_url": None}


def test_tmdb_timeout_gives_no_link_without_error_and_without_leaking_the_key(env, monkeypatch):
    """Vrai délai dépassé dans l'appel TMDb : réponse 200 « aucun lien », sans clé ni détail technique."""
    import socket

    import tmdb_importer

    client, _ = env
    monkeypatch.setattr(els, "_tmdb_get_json", tmdb_importer._tmdb_get_json)
    monkeypatch.setattr(tmdb_importer, "_get_api_key", lambda: "SECRET-KEY-123")
    monkeypatch.setattr(tmdb_importer, "MAX_ATTEMPTS", 1)

    def boom(*args, **kwargs):
        raise socket.timeout("timed out")

    monkeypatch.setattr(tmdb_importer.urllib.request, "urlopen", boom)
    res = client.get("/api/movies/603/external-links")
    assert res.status_code == 200
    assert res.json() == {"imdb_id": None, "imdb_url": None}
    assert "SECRET-KEY-123" not in res.text


def test_series_failure_is_remembered_separately_from_movies(env, monkeypatch):
    """Une panne sur une série ne bloque pas le lien d'un film (clés de cache distinctes)."""
    client, factory = env
    from models import Movie
    series_id = TV_ID_OFFSET + 555
    with factory() as db:
        db.add(Movie(id=series_id, tmdb_id=555, media_type="tv", title="Série test", year=2020,
                     vote_average=7.0, vote_count=10, popularity=1.0, pacing=0.5))
        db.commit()
    _fake_tmdb(
        monkeypatch,
        {
            "/tv/555/external_ids": TmdbIntegrationError("panne", status_code=502),
            "/movie/603/external_ids": {"imdb_id": "tt0133093"},
        },
    )
    assert client.get(f"/api/movies/{series_id}/external-links").json()["imdb_id"] is None
    assert client.get("/api/movies/603/external-links").json()["imdb_id"] == "tt0133093"
