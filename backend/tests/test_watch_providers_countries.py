"""
Plateformes de streaming des films ET des séries, par pays (DZ, FR).

- Service : fichiers séparés, clés « tv:<id> », aucune collision film/série, pays jamais mélangés,
  abonnement / gratuit / location / achat séparés, absence de données = liste vide.
- Script de synchronisation : normalisation, idempotence, erreurs, écriture atomique, fichier des films FR protégé.
- API : pays demandé, fiche détaillée (avec location/achat) contre badges (sans), films inchangés.
"""

import json
from pathlib import Path

import pytest

import sync_watch_providers as sync_mod
import watch_providers_service as wps
from data_pipeline.catalog_builder.tmdb_client import TmdbError, TmdbNotFound
from models import TV_ID_OFFSET

# Fixture de base isolée avec 3 films (603, 1396, 152601) et assistants de test des séries.
from test_series import _import, _user_headers, env  # noqa: F401  (env : fixture pytest)


def _offer(pid, name):
    return {"id": pid, "name": name, "logo_path": f"/{name.lower()}.png"}


def _kinds(flatrate=(), free=(), ads=(), rent=(), buy=()):
    return {"flatrate": list(flatrate), "free": list(free), "ads": list(ads), "rent": list(rent), "buy": list(buy)}


TV_DATA = {
    "_meta": {"schema": 1, "note": "ne doit jamais être lu comme un titre"},
    # Breaking Bad : mêmes numéros TMDb que le film 1396 du catalogue de test
    "tv:1396": {
        "DZ": _kinds(flatrate=[_offer(8, "Netflix")]),
        "FR": _kinds(flatrate=[_offer(337, "Disney+")], rent=[_offer(2, "Apple TV Store")], buy=[_offer(10, "Amazon Video")]),
    },
    "tv:2000": {"FR": _kinds(free=[_offer(234, "Arte")], ads=[_offer(300, "TF1+")])},
    "tv:3000": {},   # synchronisé, mais TMDb ne connaît aucune offre : pas de données
}
MOVIE_COUNTRY_DATA = {
    "_meta": {"schema": 1},
    "movie:603": {"DZ": _kinds(flatrate=[_offer(283, "Crunchyroll")]), "FR": _kinds(flatrate=[_offer(999, "NE-DOIT-PAS-APPARAITRE")])},
}
LEGACY_FILMS = {   # format historique : liste à plat, France
    "1396": [{"id": 15, "name": "Hulu", "logo_path": "/hulu.png", "access": "abonnement"}],
    "603": [{"id": 8, "name": "Netflix", "logo_path": "/n.png", "access": "abonnement"}],
    "152601": [],
}


def _service(tmp_path, monkeypatch, tv=TV_DATA, movies=MOVIE_COUNTRY_DATA, legacy=LEGACY_FILMS):
    if legacy is not None:
        (tmp_path / "watch_providers.json").write_text(json.dumps(legacy), encoding="utf-8")
    if tv is not None:
        (tmp_path / wps.TV_FILE_NAME).write_text(json.dumps(tv), encoding="utf-8")
    if movies is not None:
        (tmp_path / wps.MOVIE_COUNTRY_FILE_NAME).write_text(json.dumps(movies), encoding="utf-8")
    monkeypatch.setattr(wps, "LOCAL_DATA_DIR", tmp_path)
    monkeypatch.setattr(wps, "ROOT_DATA_DIR", tmp_path / "pas_de_donnees")   # pas de repli sur les vrais fichiers
    return wps.WatchProvidersService()


def _names(providers):
    return [p["name"] for p in providers]


# ── Service ───────────────────────────────────────────────────────────────────

def test_series_and_film_with_the_same_tmdb_number_never_share_providers(tmp_path, monkeypatch):
    service = _service(tmp_path, monkeypatch)
    # La série « tv:1396 » (id interne 100001396) et le film 1396 sont deux titres différents.
    assert _names(service.get_providers_for_movie(TV_ID_OFFSET + 1396, "DZ")) == ["Netflix"]
    assert _names(service.get_providers_for_movie(1396, "FR")) == ["Hulu"]          # film : fichier historique
    assert service.get_providers_for_movie(1396, "DZ") == []                        # le film n'a rien pour DZ
    assert _names(service.get_providers_for_title("tv", 1396, "FR")) == ["Disney+"]
    assert _names(service.get_providers_for_title("movie", 1396, "FR")) == ["Hulu"]


def test_countries_are_never_mixed(tmp_path, monkeypatch):
    service = _service(tmp_path, monkeypatch)
    assert _names(service.get_providers_for_title("tv", 1396, "DZ")) == ["Netflix"]
    assert _names(service.get_providers_for_title("tv", 1396, "FR")) == ["Disney+"]
    # Pays absent des données = pas de données (liste vide), jamais un autre pays.
    assert service.get_providers_for_title("tv", 2000, "DZ") == []
    assert service.get_providers_for_title("tv", 1396, "US") == []


def test_film_france_is_unchanged_and_other_country_comes_from_its_own_file(tmp_path, monkeypatch):
    service = _service(tmp_path, monkeypatch)
    assert _names(service.get_providers_for_movie(603, "FR")) == ["Netflix"]        # historique, pas le « FR » du 2e fichier
    assert _names(service.get_providers_for_movie(603, "DZ")) == ["Crunchyroll"]
    assert service.get_providers_for_movie(152601, "DZ") == []                      # film sans donnée DZ


def test_film_missing_from_the_legacy_file_uses_the_country_file_for_france(tmp_path, monkeypatch):
    movies = {"_meta": {}, "movie:777": {"FR": _kinds(flatrate=[_offer(8, "Netflix")]), "DZ": _kinds()}}
    service = _service(tmp_path, monkeypatch, movies=movies)
    assert _names(service.get_providers_for_movie(777, "FR")) == ["Netflix"]      # absent du fichier historique
    assert _names(service.get_providers_for_movie(603, "FR")) == ["Netflix"]      # présent : fichier historique
    assert 777 in service.movie_ids_for_provider("Netflix", "FR")


def test_subscription_free_rent_buy_are_kept_apart(tmp_path, monkeypatch):
    service = _service(tmp_path, monkeypatch)
    badges = service.get_providers_for_title("tv", 1396, "FR")
    assert [(p["name"], p["access"]) for p in badges] == [("Disney+", "abonnement")]
    full = service.get_providers_for_title("tv", 1396, "FR", include_stores=True)
    assert [(p["name"], p["access"]) for p in full] == [
        ("Disney+", "abonnement"), ("Apple TV Store", "location"), ("Amazon Video", "achat"),
    ]
    free = service.get_providers_for_title("tv", 2000, "FR")
    assert [(p["name"], p["access"]) for p in free] == [("Arte", "gratuit"), ("TF1+", "gratuit avec pub")]


def test_series_without_data_gives_an_empty_list(tmp_path, monkeypatch):
    service = _service(tmp_path, monkeypatch)
    assert service.get_providers_for_title("tv", 3000, "FR") == []        # synchronisée, aucune offre
    assert service.get_providers_for_title("tv", 4242, "FR") == []        # jamais synchronisée
    assert service.get_providers_for_movie(987_654_321, "DZ") == []


def test_missing_or_corrupt_files_are_ignored(tmp_path, monkeypatch):
    (tmp_path / wps.TV_FILE_NAME).write_text("{ pas du json", encoding="utf-8")
    service = _service(tmp_path, monkeypatch, tv=None, movies=None, legacy=None)
    assert service.get_providers_for_title("tv", 1396, "FR") == []
    assert service.get_providers_for_movie(603, "FR") == []


def test_meta_key_is_not_a_title(tmp_path, monkeypatch):
    service = _service(tmp_path, monkeypatch)
    assert "_meta" not in service._by_country


def test_provider_filter_includes_series_for_the_right_country_only(tmp_path, monkeypatch):
    service = _service(tmp_path, monkeypatch)
    assert service.movie_ids_for_provider("Netflix", "DZ") == {TV_ID_OFFSET + 1396}
    assert service.movie_ids_for_provider("Netflix", "FR") == {603}                  # film 603 (historique) ; série 1396 : pas Netflix en FR
    assert service.movie_ids_for_provider("disney", "FR") == {TV_ID_OFFSET + 1396}
    assert service.movie_ids_for_provider("Netflix", "FR") != service.movie_ids_for_provider("Netflix", "DZ")
    assert service.movie_ids_for_provider("Tous", "DZ") is None
    # location/achat ne font jamais un résultat de filtre
    assert service.movie_ids_for_provider("Apple TV Store", "FR") == set()
    assert service.movie_ids_for_provider("Amazon Video", "FR") == set()


def test_normalize_country():
    assert wps.normalize_country(None) == wps.DEFAULT_COUNTRY == "FR"
    assert wps.normalize_country(" dz ") == "DZ"
    with pytest.raises(ValueError):
        wps.normalize_country("US")


def test_decode_internal_id_and_keys():
    assert wps.decode_internal_id(603) == ("movie", 603)
    assert wps.decode_internal_id(TV_ID_OFFSET + 1396) == ("tv", 1396)
    assert wps.title_key("tv", 1396) == "tv:1396" and wps.title_key("movie", 1396) == "movie:1396"


# ── Script de synchronisation ─────────────────────────────────────────────────

RAW_1396 = {
    "id": 1396,
    "results": {
        "DZ": {"link": "https://tmdb/x", "flatrate": [{"provider_id": 8, "provider_name": "Netflix", "logo_path": "/n.png"},
                                                       {"provider_id": 1796, "provider_name": "Netflix Standard with Ads", "logo_path": "/n2.png"}]},
        "FR": {"link": "https://tmdb/y", "rent": [{"provider_id": 2, "provider_name": "Apple TV Store", "logo_path": "/a.png"}],
               "buy": [{"provider_id": 10, "provider_name": "Amazon Video", "logo_path": "/v.png"}]},
        "US": {"flatrate": [{"provider_id": 8, "provider_name": "Netflix", "logo_path": "/n.png"}]},
    },
}


class FakeClient:
    def __init__(self, responses=None, errors=None):
        self.responses = responses or {}
        self.errors = errors or {}
        self.calls = []
        self.request_count = 0
        self.retry_count = 0
        self.status_counts = {}

    def get(self, path, params=None):
        self.calls.append(path)
        self.request_count += 1
        for fragment, error in self.errors.items():
            if fragment in path:
                raise error
        return self.responses.get(path, {"results": {}})


def test_normalize_response_keeps_asked_countries_merges_variants_and_all_kinds():
    entry = sync_mod.normalize_response(RAW_1396, ("DZ", "FR"))
    assert set(entry) == {"DZ", "FR"}                                  # US ignoré
    assert [p["name"] for p in entry["DZ"]["flatrate"]] == ["Netflix"]  # « Standard with Ads » fusionné
    assert [p["name"] for p in entry["FR"]["rent"]] == ["Apple TV Store"]
    assert [p["name"] for p in entry["FR"]["buy"]] == ["Amazon Video"]
    assert set(entry["DZ"]) == {"flatrate", "free", "ads", "rent", "buy"}   # toutes les catégories, vides comprises
    assert entry["DZ"]["rent"] == []


def test_normalize_response_removes_channel_variants_whatever_their_case():
    raw = {"results": {"FR": {"flatrate": [
        {"provider_id": 531, "provider_name": "Paramount Plus", "logo_path": "/p.png"},
        {"provider_id": 1853, "provider_name": "Paramount Plus Apple TV channel", "logo_path": "/p2.png"},
        {"provider_id": 9999, "provider_name": "France TV Amazon Channel", "logo_path": "/f.png"},
    ]}}}
    names = [p["name"] for p in sync_mod.normalize_response(raw, ("FR",))["FR"]["flatrate"]]
    assert names == ["Paramount+", "France TV"], names        # variantes fusionnées, suffixe « channel » retiré
    assert len(names) == len(set(names))                      # aucun doublon de nom


def test_normalize_response_handles_empty_and_missing_data():
    assert sync_mod.normalize_response({"results": {}}, ("DZ", "FR")) == {}
    assert sync_mod.normalize_response({}, ("DZ",)) == {}
    assert sync_mod.normalize_response(None, ("DZ",)) == {}
    only_fr = sync_mod.normalize_response({"results": {"FR": {"flatrate": []}}}, ("DZ", "FR"))
    assert set(only_fr) == {"FR"} and only_fr["FR"]["flatrate"] == []   # pays présent mais sans offre


def test_sync_is_idempotent_and_refresh_refetches():
    titles = [(1396, "Breaking Bad"), (2000, "Autre")]
    client = FakeClient({"/tv/1396/watch/providers": RAW_1396})
    data, report = sync_mod.sync(titles, client, "tv", ("DZ", "FR"), {}, log=lambda *_: None)
    assert report["fetched"] == 2 and client.calls.count("/tv/1396/watch/providers") == 1
    assert report["with_offers"] == {"DZ": 1, "FR": 1} and report["without_any_offer"] == 1
    # 2e exécution : rien n'est redemandé
    client2 = FakeClient()
    data2, report2 = sync_mod.sync(titles, client2, "tv", ("DZ", "FR"), data, log=lambda *_: None)
    assert client2.calls == [] and report2["skipped_already_synced"] == 2 and data2 == data
    # --refresh : redemandé
    client3 = FakeClient({"/tv/1396/watch/providers": RAW_1396})
    _, report3 = sync_mod.sync(titles, client3, "tv", ("DZ", "FR"), data, refresh=True, log=lambda *_: None)
    assert report3["fetched"] == 2 and len(client3.calls) == 2


def test_sync_not_found_is_recorded_and_error_keeps_previous_value_for_retry():
    existing = {"tv:1": {"DZ": _kinds(flatrate=[_offer(8, "Netflix")])}}
    client = FakeClient(errors={"/tv/2/": TmdbNotFound("404"), "/tv/3/": TmdbError("500")})
    data, report = sync_mod.sync([(1, "A"), (2, "B"), (3, "C")], client, "tv", ("DZ",), existing, refresh=True, log=lambda *_: None)
    assert data["tv:2"] == {} and report["not_found"] == 1                  # noté, ne sera pas redemandé
    assert "tv:3" not in data and report["errors"] == 1                      # non enregistré : retenté plus tard
    assert data["tv:1"] == {}                                                # refait avec la réponse vide du faux client
    # une erreur ne détruit pas l'ancienne valeur
    existing2 = {"tv:3": {"DZ": _kinds(flatrate=[_offer(8, "Netflix")])}}
    data2, _ = sync_mod.sync([(3, "C")], FakeClient(errors={"/tv/3/": TmdbError("500")}), "tv", ("DZ",), existing2, refresh=True, log=lambda *_: None)
    assert data2["tv:3"] == existing2["tv:3"]


def test_sync_stops_after_too_many_consecutive_errors_and_keeps_acquired_data():
    titles = [(i, f"T{i}") for i in range(1, 30)]
    client = FakeClient(errors={"/tv/": TmdbError("503")})
    data, report = sync_mod.sync(titles, client, "tv", ("DZ",), {"tv:999": {}}, log=lambda *_: None)
    assert report["stopped_early"] and report["errors"] == sync_mod.MAX_CONSECUTIVE_ERRORS
    assert len(client.calls) == sync_mod.MAX_CONSECUTIVE_ERRORS and data == {"tv:999": {}}
    assert report["kept_orphans"] == 1


def test_sync_never_deletes_entries_of_titles_no_longer_in_the_catalog():
    existing = {"tv:777": {"FR": _kinds(flatrate=[_offer(8, "Netflix")])}}
    data, report = sync_mod.sync([(1, "A")], FakeClient(), "tv", ("FR",), existing, log=lambda *_: None)
    assert "tv:777" in data and report["kept_orphans"] == 1


def test_write_atomic_keeps_previous_file_when_writing_fails(tmp_path, monkeypatch):
    target = tmp_path / "watch_providers_tv.json"
    sync_mod.write_atomic(target, {"tv:1": {}})
    assert json.loads(target.read_text(encoding="utf-8")) == {"tv:1": {}}

    def boom(*_args, **_kwargs):
        raise OSError("disque plein")

    monkeypatch.setattr(sync_mod.json, "dump", boom)
    with pytest.raises(OSError):
        sync_mod.write_atomic(target, {"tv:2": {}})
    assert json.loads(target.read_text(encoding="utf-8")) == {"tv:1": {}}     # ancien fichier intact
    assert [p.name for p in tmp_path.iterdir()] == [target.name]                # aucun fichier temporaire restant


def test_load_titles_from_api_paginates_and_keeps_real_tmdb_ids():
    pages = {
        0: [{"media_type": "tv", "tmdb_id": i, "title": f"S{i}", "id": 100000000 + i} for i in range(1, 151)],
        150: [{"media_type": "tv", "tmdb_id": 151, "title": "S151", "id": 100000151},
              {"media_type": "movie", "tmdb_id": 9, "title": "Film", "id": 9}],
    }
    urls = []

    def opener(url):
        urls.append(url)
        return pages[int(url.split("skip=")[1].split("&")[0])]

    titles = sync_mod.load_titles_from_api("https://x.test/api/", "tv", opener)
    assert len(titles) == 151 and titles[0] == (1, "S1") and titles[-1] == (151, "S151")   # identifiants TMDb, pas internes
    assert len(urls) == 2 and urls[0].startswith("https://x.test/api/movies?media_type=tv&limit=150&skip=0")


def test_main_refuses_to_touch_the_france_films_file(tmp_path):
    with pytest.raises(SystemExit):
        sync_mod.main(["--output", str(tmp_path / "watch_providers.json")])


def test_main_end_to_end_with_fake_tmdb(tmp_path, monkeypatch, capsys):
    output = tmp_path / "out.json"
    monkeypatch.setattr(sync_mod, "load_titles", lambda media: [(1396, "Breaking Bad"), (2000, "Autre")])
    fake = FakeClient({"/tv/1396/watch/providers": RAW_1396})
    monkeypatch.setattr(sync_mod.TmdbClient, "from_environment", classmethod(lambda cls: fake))
    assert sync_mod.main(["--output", str(output)]) == 0
    saved = json.loads(output.read_text(encoding="utf-8"))
    assert saved["_meta"]["countries"] == ["DZ", "FR"] and saved["_meta"]["schema"] == 1
    assert set(saved) == {"_meta", "tv:1396", "tv:2000"}
    assert "Rapport de synchronisation" in capsys.readouterr().out
    # relance : aucun nouvel appel TMDb
    fake.calls.clear()
    assert sync_mod.main(["--output", str(output)]) == 0 and fake.calls == []


# ── API ───────────────────────────────────────────────────────────────────────

def _patch_singleton(monkeypatch, tv=TV_DATA, movies=MOVIE_COUNTRY_DATA, legacy=LEGACY_FILMS):
    svc = wps.watch_providers_service
    by_country = {}
    for source in (tv, movies):
        for key, value in source.items():
            if not key.startswith("_"):
                by_country[key] = {c.upper(): k for c, k in value.items()}
    monkeypatch.setattr(svc, "_by_country", by_country)
    monkeypatch.setattr(svc, "_cache", {k: {"FR": v} for k, v in legacy.items()})


def test_api_series_detail_uses_the_requested_country_and_shows_stores_only_in_detail(env, monkeypatch):
    client, factory = env
    _import(factory, 1396)                       # série « Série 1396 » (id interne 100001396), film 1396 aussi dans la base
    _patch_singleton(monkeypatch)
    sid = TV_ID_OFFSET + 1396

    dz = client.get(f"/api/movies/{sid}?country=DZ").json()
    assert [p["name"] for p in dz["streaming_providers"]] == ["Netflix"]
    fr = client.get(f"/api/movies/{sid}?country=FR").json()
    assert [(p["name"], p["access"]) for p in fr["streaming_providers"]] == [
        ("Disney+", "abonnement"), ("Apple TV Store", "location"), ("Amazon Video", "achat")]
    # Le film 1396 garde ses propres plateformes (jamais celles de la série)
    film = client.get("/api/movies/1396?country=FR").json()
    assert [p["name"] for p in film["streaming_providers"]] == ["Hulu"]
    assert client.get("/api/movies/1396?country=DZ").json()["streaming_providers"] == []


def test_api_default_country_is_france_for_existing_clients_and_unknown_country_is_422(env, monkeypatch):
    client, factory = env
    _patch_singleton(monkeypatch)
    legacy = client.get("/api/movies/603").json()
    assert [p["name"] for p in legacy["streaming_providers"]] == ["Netflix"]          # sans paramètre : comportement historique
    assert client.get("/api/movies/603?country=FR").json() == legacy
    assert client.get("/api/movies/603?country=US").status_code == 422
    assert client.get("/api/movies?country=XX").status_code == 422
    assert [p["name"] for p in client.get("/api/movies/603?country=DZ").json()["streaming_providers"]] == ["Crunchyroll"]


def test_api_library_badges_exclude_rent_and_buy_and_follow_the_country(env, monkeypatch):
    client, factory = env
    _import(factory, 1396, 2000)
    _patch_singleton(monkeypatch)
    fr = {m["id"]: m for m in client.get("/api/movies?media_type=tv&country=FR").json()}
    assert [p["name"] for p in fr[TV_ID_OFFSET + 1396]["streaming_providers"]] == ["Disney+"]    # pas de location/achat sur les cartes
    assert [p["name"] for p in fr[TV_ID_OFFSET + 2000]["streaming_providers"]] == ["Arte", "TF1+"]
    dz = {m["id"]: m for m in client.get("/api/movies?media_type=tv&country=DZ").json()}
    assert [p["name"] for p in dz[TV_ID_OFFSET + 1396]["streaming_providers"]] == ["Netflix"]
    assert dz[TV_ID_OFFSET + 2000]["streaming_providers"] == []                               # pas de donnée DZ : aucun badge


def test_api_provider_filter_and_count_use_the_country(env, monkeypatch):
    client, factory = env
    _import(factory, 1396, 2000)
    _patch_singleton(monkeypatch)
    dz = client.get("/api/movies?provider=Netflix&country=DZ").json()
    assert [m["id"] for m in dz] == [TV_ID_OFFSET + 1396]
    assert client.get("/api/movies/count?provider=Netflix&country=DZ&media_type=tv").json()["filtered"] == 1
    assert client.get("/api/movies?provider=Netflix&media_type=tv&country=FR").json() == []


def test_api_providers_endpoint_for_a_series(env, monkeypatch):
    client, factory = env
    _import(factory, 1396)
    _patch_singleton(monkeypatch)
    res = client.get(f"/api/movies/{TV_ID_OFFSET + 1396}/providers?country=FR")
    assert res.status_code == 200
    assert [(p["name"], p["access"]) for p in res.json()] == [
        ("Disney+", "abonnement"), ("Apple TV Store", "location"), ("Amazon Video", "achat")]
    assert client.get("/api/movies/603/providers").json()[0]["name"] == "Netflix"


def test_api_recommendations_carry_series_providers_for_the_country(env, monkeypatch):
    client, factory = env
    _import(factory, 1396, 2000)
    _patch_singleton(monkeypatch)
    res = client.post("/api/recommend?country=DZ", json={"movie_id": 603, "top_n": 20, "media_type": "tv"})
    assert res.status_code == 200
    by_id = {r["id"]: r for r in res.json()["recommendations"]}
    assert [p["name"] for p in by_id[TV_ID_OFFSET + 1396]["streaming_providers"]] == ["Netflix"]
    assert by_id[TV_ID_OFFSET + 2000]["streaming_providers"] == []


def test_api_watchlist_and_history_follow_the_country(env, monkeypatch):
    client, factory = env
    _import(factory, 1396)
    _patch_singleton(monkeypatch)
    headers = _user_headers(client)
    sid = TV_ID_OFFSET + 1396
    assert client.post("/api/watchlist", headers=headers, json={"movie_id": sid, "status": "favorite"}).status_code == 201
    assert client.post(f"/api/profile/history/{sid}?country=DZ", headers=headers).status_code in (200, 201)
    wl = client.get("/api/watchlist?country=DZ", headers=headers).json()
    assert [p["name"] for p in wl[0]["movie"]["streaming_providers"]] == ["Netflix"]
    hist = client.get("/api/profile/history?country=FR", headers=headers).json()
    assert [p["name"] for p in hist[0]["movie"]["streaming_providers"]] == ["Disney+"]


def test_api_old_calls_without_country_keep_working_for_films(env, monkeypatch):
    client, factory = env
    _patch_singleton(monkeypatch)
    assert client.get("/api/movies?query=matrix").status_code == 200
    assert client.get("/api/movies/count").status_code == 200
    brief = client.get("/api/movies?query=matrix").json()[0]
    assert [p["name"] for p in brief["streaming_providers"]] == ["Netflix"]


def test_api_exposes_every_country_so_the_app_can_switch_without_a_new_call(env, monkeypatch):
    client, factory = env
    _import(factory, 1396, 2000)
    _patch_singleton(monkeypatch)
    sid = TV_ID_OFFSET + 1396
    brief = next(m for m in client.get("/api/movies?media_type=tv").json() if m["id"] == sid)
    assert set(brief["streaming_by_country"]) == {"DZ", "FR"}
    assert [p["name"] for p in brief["streaming_by_country"]["DZ"]] == ["Netflix"]
    assert [p["name"] for p in brief["streaming_by_country"]["FR"]] == ["Disney+"]            # carte : sans location/achat
    detail = client.get(f"/api/movies/{sid}").json()
    assert [p["access"] for p in detail["streaming_by_country"]["FR"]] == ["abonnement", "location", "achat"]
    film = client.get("/api/movies/603").json()
    assert [p["name"] for p in film["streaming_by_country"]["FR"]] == ["Netflix"]               # film : fichier historique
    assert [p["name"] for p in film["streaming_by_country"]["DZ"]] == ["Crunchyroll"]
    rec = client.post("/api/recommend", json={"movie_id": 603, "top_n": 20, "media_type": "tv"}).json()
    item = next(r for r in rec["recommendations"] if r["id"] == sid)
    assert [p["name"] for p in item["streaming_by_country"]["DZ"]] == ["Netflix"]


# ── Fichiers de données réels du dépôt ────────────────────────────────────────

REAL_DATA_DIR = Path(__file__).resolve().parent.parent / "data"


def _real_file(name):
    return json.loads((REAL_DATA_DIR / name).read_text(encoding="utf-8"))


@pytest.mark.parametrize("file_name, prefix", [(wps.TV_FILE_NAME, "tv:"), (wps.MOVIE_COUNTRY_FILE_NAME, "movie:")])
def test_real_country_files_are_valid_and_loaded(file_name, prefix):
    data = _real_file(file_name)
    meta = data.pop("_meta")
    assert meta["schema"] == 1 and set(meta["countries"]) == {"DZ", "FR"} and meta["titles"] == len(data) > 900
    kinds = {"flatrate", "free", "ads", "rent", "buy"}
    for key, by_country in data.items():
        assert key.startswith(prefix) and key[len(prefix):].isdigit(), key          # clé par type + vrai numéro TMDb
        assert set(by_country) <= {"DZ", "FR"}
        for country_kinds in by_country.values():
            assert set(country_kinds) == kinds
            for offers in country_kinds.values():
                assert all({"id", "name"} <= set(o) and o["name"] for o in offers)
    loaded = wps.watch_providers_service._by_country
    assert sum(1 for k in loaded if k.startswith(prefix)) == len(data)               # le service les a bien chargés


def test_real_films_france_badges_are_unchanged_by_the_new_files():
    legacy = _real_file("watch_providers.json")
    service = wps.watch_providers_service
    assert len(legacy) == 1000
    for movie_id, providers in legacy.items():
        expected = [p for p in providers if p.get("id") not in wps.STORE_ONLY_PROVIDER_IDS]
        assert service.get_providers_for_movie(int(movie_id), "FR") == expected, movie_id


def test_real_pilot_series_are_covered_and_keyed_by_the_real_tmdb_number():
    tv = _real_file(wps.TV_FILE_NAME)
    pilot = [246, 1396, 1398, 1429, 1438, 31132, 31911, 37854, 40075, 46298, 60059, 60625, 70785, 72637,
             85937, 87108, 89456, 92685, 94605, 127532]
    assert all(f"tv:{t}" in tv for t in pilot)
    # Breaking Bad (série) et le film du même numéro 1396 ne partagent pas leurs plateformes
    service = wps.watch_providers_service
    for country in ("DZ", "FR"):
        expected = [p["name"] for p in tv["tv:1396"][country]["flatrate"]]
        assert [p["name"] for p in service.get_providers_for_movie(TV_ID_OFFSET + 1396, country) if p["access"] == "abonnement"] == expected
    legacy = _real_file("watch_providers.json")["1396"]
    assert [p["name"] for p in service.get_providers_for_movie(1396, "FR")] == [p["name"] for p in legacy]   # film : inchangé
