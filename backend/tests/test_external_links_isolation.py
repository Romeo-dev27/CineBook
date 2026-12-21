"""
P2-01 — Isolation du client TMDb de la route publique /external-links.

Vérifie que la route publique :
  - utilise des réglages courts (1 essai, délai de 3 s) sans toucher à ceux de l'import admin (4 essais, 10 s) ;
  - ne dort jamais entre deux essais ;
  - ouvre un disjoncteur global après des échecs répétés (tous titres confondus) ;
  - limite le nombre d'appels TMDb simultanés et ne bloque donc pas les autres routes.
"""

import threading
import time
import urllib.error

import pytest

import external_links_service as els
import tmdb_importer
from tmdb_importer import TmdbIntegrationError

from test_series import env  # noqa: F401  (client + base isolée avec les films 603, 1396, 152601)


@pytest.fixture(autouse=True)
def _clean_state():
    els.clear_cache()
    yield
    els.clear_cache()


@pytest.fixture
def tmdb_key(monkeypatch):
    monkeypatch.setenv("TMDB_API_KEY", "SECRET-KEY-123")


def _count_calls(monkeypatch, behaviour):
    """Remplace urlopen : enregistre chaque appel (et son délai) puis exécute `behaviour`."""
    calls = []

    def fake_urlopen(req, timeout=None):
        calls.append(timeout)
        return behaviour()

    monkeypatch.setattr(tmdb_importer.urllib.request, "urlopen", fake_urlopen)
    return calls


def _no_sleep(monkeypatch):
    sleeps = []
    monkeypatch.setattr(tmdb_importer.time, "sleep", lambda s: sleeps.append(s))
    return sleeps


class _Resp:
    def __init__(self, body: bytes):
        self._body = body

    def read(self):
        return self._body

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


# ── Réglages propres à chaque usage ───────────────────────────────────────────

def test_public_route_uses_short_timeout_and_single_attempt(env, monkeypatch, tmdb_key):
    client, _ = env
    sleeps = _no_sleep(monkeypatch)
    calls = _count_calls(monkeypatch, lambda: (_ for _ in ()).throw(TimeoutError("lent")))
    res = client.get("/api/movies/603/external-links")
    assert res.status_code == 200
    assert res.json() == {"imdb_id": None, "imdb_url": None}
    assert calls == [els.PUBLIC_TIMEOUT]  # un seul appel, délai court
    assert sleeps == []  # aucune attente entre essais
    assert "SECRET-KEY-123" not in res.text


def test_admin_client_keeps_four_attempts_and_ten_second_timeout(monkeypatch, tmdb_key):
    sleeps = _no_sleep(monkeypatch)

    def always_503():
        raise urllib.error.HTTPError("http://x", 503, "indisponible", {}, None)

    calls = _count_calls(monkeypatch, always_503)
    with pytest.raises(TmdbIntegrationError):
        tmdb_importer._tmdb_get_json("/movie/603")
    assert calls == [tmdb_importer.REQUEST_TIMEOUT] * tmdb_importer.MAX_ATTEMPTS
    assert len(sleeps) == tmdb_importer.MAX_ATTEMPTS - 1
    assert tmdb_importer.MAX_ATTEMPTS == 4 and tmdb_importer.REQUEST_TIMEOUT == 10.0


def test_public_server_error_is_not_retried(monkeypatch, tmdb_key):
    sleeps = _no_sleep(monkeypatch)

    def always_500():
        raise urllib.error.HTTPError("http://x", 500, "erreur", {}, None)

    calls = _count_calls(monkeypatch, always_500)
    assert els.get_imdb_id("movie", 603) is None
    assert len(calls) == 1 and sleeps == []


def test_normal_response_still_returns_the_imdb_link(env, monkeypatch, tmdb_key):
    client, _ = env
    calls = _count_calls(monkeypatch, lambda: _Resp(b'{"imdb_id": "tt0133093"}'))
    res = client.get("/api/movies/603/external-links")
    assert res.json() == {"imdb_id": "tt0133093", "imdb_url": "https://www.imdb.com/title/tt0133093/"}
    assert len(calls) == 1


# ── Disjoncteur global ────────────────────────────────────────────────────────

def test_circuit_opens_after_consecutive_failures_across_titles(monkeypatch):
    calls = []

    def failing(path, params=None, not_found="x"):
        calls.append(path)
        raise TmdbIntegrationError("panne", status_code=502)

    monkeypatch.setattr(els, "_tmdb_get_json", failing)
    for tmdb_id in range(1, els.CIRCUIT_THRESHOLD + 1):
        assert els.get_imdb_id("movie", tmdb_id) is None
    assert len(calls) == els.CIRCUIT_THRESHOLD
    # Un titre encore jamais demandé n'appelle plus TMDb tant que le disjoncteur est ouvert.
    assert els.get_imdb_id("movie", 999) is None
    assert len(calls) == els.CIRCUIT_THRESHOLD


def test_circuit_closes_after_the_pause_and_a_success_resets_the_count(monkeypatch):
    state = {"fail": True, "calls": 0}

    def tmdb(path, params=None, not_found="x"):
        state["calls"] += 1
        if state["fail"]:
            raise TmdbIntegrationError("panne", status_code=502)
        return {"imdb_id": "tt0133093"}

    monkeypatch.setattr(els, "_tmdb_get_json", tmdb)
    for tmdb_id in range(1, els.CIRCUIT_THRESHOLD + 1):
        els.get_imdb_id("movie", tmdb_id)
    assert els.get_imdb_id("movie", 50) is None and state["calls"] == els.CIRCUIT_THRESHOLD

    els._circuit_open_until = time.monotonic() - 1  # la pause est écoulée
    state["fail"] = False
    assert els.get_imdb_id("movie", 50) == "tt0133093"
    # Le succès a remis le compteur à zéro : deux échecs ne rouvrent pas le disjoncteur.
    state["fail"] = True
    els.get_imdb_id("movie", 61)
    els.get_imdb_id("movie", 62)
    state["fail"] = False
    assert els.get_imdb_id("movie", 63) == "tt0133093"


def test_two_failures_do_not_open_the_circuit(monkeypatch):
    def failing(path, params=None, not_found="x"):
        raise TmdbIntegrationError("panne", status_code=502)

    monkeypatch.setattr(els, "_tmdb_get_json", failing)
    for tmdb_id in range(1, els.CIRCUIT_THRESHOLD):
        els.get_imdb_id("movie", tmdb_id)
    assert time.monotonic() >= els._circuit_open_until


def test_unknown_title_404_never_opens_the_circuit(monkeypatch):
    def not_found(path, params=None, not_found="x"):
        raise TmdbIntegrationError("absent", status_code=404)

    monkeypatch.setattr(els, "_tmdb_get_json", not_found)
    for tmdb_id in range(1, els.CIRCUIT_THRESHOLD * 3):
        assert els.get_imdb_id("movie", tmdb_id) is None
    assert time.monotonic() >= els._circuit_open_until


# ── Concurrence : la route publique ne monopolise pas les threads ────────────

def test_slow_tmdb_cannot_occupy_more_than_the_allowed_slots(env, monkeypatch):
    client, _ = env
    release = threading.Event()
    started = threading.Semaphore(0)
    in_flight = []

    def slow(path, params=None, not_found="x"):
        in_flight.append(path)
        started.release()
        release.wait(timeout=10)
        return {"imdb_id": "tt0133093"}

    monkeypatch.setattr(els, "_tmdb_get_json", slow)
    threads = [
        threading.Thread(target=els.get_imdb_id, args=("movie", 1000 + i))
        for i in range(els.MAX_CONCURRENT_CALLS)
    ]
    for t in threads:
        t.start()
    for _ in threads:
        assert started.acquire(timeout=5)

    try:
        # Tous les créneaux sont pris : la route publique répond tout de suite « pas de lien ».
        t0 = time.monotonic()
        res = client.get("/api/movies/603/external-links")
        assert res.status_code == 200
        assert res.json() == {"imdb_id": None, "imdb_url": None}
        assert time.monotonic() - t0 < 1.0
        assert len(in_flight) == els.MAX_CONCURRENT_CALLS  # aucun appel de plus vers TMDb

        # Et les autres routes de l'API ne sont pas bloquées.
        t0 = time.monotonic()
        assert client.get("/api/movies/603").status_code == 200
        assert time.monotonic() - t0 < 1.0
    finally:
        release.set()
        for t in threads:
            t.join(timeout=5)

    # Une fois les créneaux libérés, la route fonctionne de nouveau.
    assert client.get("/api/movies/603/external-links").json()["imdb_id"] == "tt0133093"


def test_slot_is_released_after_an_error(monkeypatch):
    def failing(path, params=None, not_found="x"):
        raise TmdbIntegrationError("panne", status_code=502)

    monkeypatch.setattr(els, "_tmdb_get_json", failing)
    monkeypatch.setattr(els, "CIRCUIT_THRESHOLD", 10_000)
    for tmdb_id in range(1, els.MAX_CONCURRENT_CALLS * 3):
        els.get_imdb_id("movie", tmdb_id)
    for _ in range(els.MAX_CONCURRENT_CALLS):
        assert els._slots.acquire(blocking=False)
    for _ in range(els.MAX_CONCURRENT_CALLS):
        els._slots.release()
