"""
Règles d'affichage des plateformes (18/12/2026) côté API :
« Apple TV » = abonnement Apple TV+ uniquement ; Apple TV Store (id TMDb 2, location/achat)
n'est ni un badge ni un résultat du filtre « Apple TV ».
"""

import json

import watch_providers_service as wps


def _service_with(tmp_path, monkeypatch, data):
    (tmp_path / "watch_providers.json").write_text(json.dumps(data), encoding="utf-8")
    monkeypatch.setattr(wps, "LOCAL_DATA_DIR", tmp_path)
    return wps.WatchProvidersService()


DATA = {
    "1": [{"id": 350, "name": "Apple TV", "logo_path": "/plus.png", "access": "abonnement"}],
    "2": [{"id": 2, "name": "Apple TV", "logo_path": "/store.png"}],            # ancien format : boutique
    "3": [{"id": 8, "name": "Netflix", "logo_path": "/n.png"},
          {"id": 2, "name": "Apple TV", "logo_path": "/store.png"}],
    "4": [{"id": 234, "name": "Arte", "logo_path": "/arte.png", "access": "gratuit"}],
    "5": [],
}


def test_apple_tv_filter_targets_apple_tv_plus_only(tmp_path, monkeypatch):
    service = _service_with(tmp_path, monkeypatch, DATA)
    assert service.movie_ids_for_provider("Apple TV") == {1}
    assert service.movie_matches_provider(1, "Apple TV")
    assert not service.movie_matches_provider(2, "Apple TV")
    assert not service.movie_matches_provider(3, "Apple TV")


def test_apple_tv_store_is_never_a_badge(tmp_path, monkeypatch):
    service = _service_with(tmp_path, monkeypatch, DATA)
    assert service.get_providers_for_movie(2) == []
    assert [p["name"] for p in service.get_providers_for_movie(3)] == ["Netflix"]


def test_free_offer_is_returned_and_film_without_offer_gives_empty_list(tmp_path, monkeypatch):
    service = _service_with(tmp_path, monkeypatch, DATA)
    assert [p["name"] for p in service.get_providers_for_movie(4)] == ["Arte"]
    assert service.get_providers_for_movie(5) == []
    assert service.get_providers_for_movies([4, 5, 999]) == {4: service.get_providers_for_movie(4), 5: [], 999: []}


def test_new_access_field_is_accepted_by_the_api_schema():
    from schemas import WatchProviderOut
    out = WatchProviderOut(**DATA["4"][0])
    assert (out.id, out.name, out.logo_path) == (234, "Arte", "/arte.png")
