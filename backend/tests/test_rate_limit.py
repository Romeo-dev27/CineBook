"""
Tests de la limitation des connexions (AUD-01) : adresse IP du client derrière le proxy
de Render et compteur d'échecs partagé entre plusieurs processus (2 workers Uvicorn).
"""

import secrets
import subprocess
import sys
import uuid
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from starlette.requests import Request

try:
    from main import app
    import rate_limit
except ImportError:
    from backend.main import app
    from backend import rate_limit

BACKEND_DIR = Path(rate_limit.__file__).resolve().parent

RENDER_PEER = "10.29.113.134"
CLOUDFLARE_EDGE = "104.23.237.34"
CLIENT_IP = "203.0.113.9"
SPOOFED_IP = "198.51.100.7"


@pytest.fixture(autouse=True)
def _clean_environment(monkeypatch):
    monkeypatch.delenv("RENDER", raising=False)
    monkeypatch.delenv("TRUSTED_PROXY_IPS", raising=False)
    rate_limit.clear_all()
    yield
    rate_limit.clear_all()


def _request(peer, *headers):
    raw = [(name.encode(), value.encode()) for name, value in headers]
    return Request({"type": "http", "client": (peer, 1234), "headers": raw})


def _xff(*hops):
    return ("x-forwarded-for", ", ".join(hops))


# --- Adresse IP du client ---

def test_proxy_headers_are_ignored_outside_render():
    request = _request(RENDER_PEER, _xff(SPOOFED_IP), ("cf-connecting-ip", SPOOFED_IP))
    assert rate_limit.get_client_ip(request) == RENDER_PEER


@pytest.mark.parametrize(
    "hops",
    [
        (CLIENT_IP, CLOUDFLARE_EDGE, RENDER_PEER),
        (SPOOFED_IP, CLIENT_IP, CLOUDFLARE_EDGE, RENDER_PEER),
    ],
)
def test_render_uses_cloudflare_client_ip_not_forwarded_for(monkeypatch, hops):
    monkeypatch.setenv("RENDER", "true")
    request = _request(RENDER_PEER, _xff(*hops), ("cf-connecting-ip", CLIENT_IP))
    assert rate_limit.get_client_ip(request) == CLIENT_IP


@pytest.mark.parametrize(
    "headers",
    [
        (),
        (("cf-connecting-ip", "pas-une-ip"),),
        (("cf-connecting-ip", f"{SPOOFED_IP}, {CLIENT_IP}"),),
        (("cf-connecting-ip", SPOOFED_IP), ("cf-connecting-ip", CLIENT_IP)),
    ],
)
def test_render_falls_back_to_peer_without_a_valid_cloudflare_ip(monkeypatch, headers):
    monkeypatch.setenv("RENDER", "true")
    request = _request(RENDER_PEER, _xff(SPOOFED_IP, CLOUDFLARE_EDGE), *headers)
    assert rate_limit.get_client_ip(request) == RENDER_PEER


def test_render_ignores_headers_from_an_untrusted_peer(monkeypatch):
    monkeypatch.setenv("RENDER", "true")
    request = _request(CLIENT_IP, ("cf-connecting-ip", SPOOFED_IP))
    assert rate_limit.get_client_ip(request) == CLIENT_IP


def test_explicit_trusted_proxy_reads_forwarded_for_from_the_right(monkeypatch):
    monkeypatch.setenv("TRUSTED_PROXY_IPS", "192.0.2.0/24")
    request = _request(
        "192.0.2.1", _xff(SPOOFED_IP, CLIENT_IP, "192.0.2.2"), ("cf-connecting-ip", SPOOFED_IP)
    )
    assert rate_limit.get_client_ip(request) == CLIENT_IP


# --- Connexion via l'API, dans les conditions de Render ---

def test_login_limit_behind_render(monkeypatch):
    monkeypatch.setenv("RENDER", "true")
    client = TestClient(app, client=(RENDER_PEER, 1234))
    email = f"limite_{uuid.uuid4().hex[:10]}@example.com"
    password = secrets.token_urlsafe(16)
    assert client.post(
        "/api/auth/register", json={"email": email, "password": password}
    ).status_code == 201

    def login(pwd, client_ip, index=0):
        # X-Forwarded-For et l'edge Cloudflare changent à chaque requête.
        chain = f"198.51.100.{index}, {client_ip}, 104.23.237.{index}, {RENDER_PEER}"
        return client.post(
            "/api/auth/login",
            json={"email": email, "password": pwd},
            headers={"X-Forwarded-For": chain, "CF-Connecting-IP": client_ip},
        ).status_code

    for index in range(rate_limit.MAX_FAILURES):
        assert login(secrets.token_urlsafe(16), CLIENT_IP, index) == 401
    assert login(password, CLIENT_IP, 99) == 429
    # Le titulaire du compte, depuis une autre adresse, n'est pas bloqué.
    assert login(password, "203.0.113.50", 100) == 200


# --- Compteur partagé ---

def test_failures_are_shared_between_concurrent_processes(tmp_path):
    db_path = tmp_path / "partage.sqlite3"
    processes, writes = 4, 10
    code = (
        "import sys; from pathlib import Path; from rate_limit import RateLimiter\n"
        "limiter = RateLimiter(db_path=Path(sys.argv[1]))\n"
        "sys.stdin.readline()\n"
        f"for _ in range({writes}): limiter.record_failure('cle')\n"
    )
    workers = [
        subprocess.Popen(
            [sys.executable, "-B", "-c", code, str(db_path)],
            cwd=BACKEND_DIR, stdin=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        for _ in range(processes)
    ]
    for worker in workers:  # départ simultané, y compris la création de la base
        worker.stdin.write("go\n")
        worker.stdin.flush()
    for worker in workers:
        _, stderr = worker.communicate(timeout=60)
        assert worker.returncode == 0, stderr

    total = processes * writes
    assert rate_limit.RateLimiter(db_path=db_path, max_failures=total).is_blocked("cle")
    assert not rate_limit.RateLimiter(db_path=db_path, max_failures=total + 1).is_blocked("cle")


def test_failures_expire_after_the_window(tmp_path):
    now = [1000.0]
    limiter = rate_limit.RateLimiter(
        db_path=tmp_path / "fenetre.sqlite3", max_failures=2, window_seconds=60, now_fn=lambda: now[0]
    )
    limiter.record_failure("cle")
    limiter.record_failure("cle")
    assert limiter.is_blocked("cle")
    now[0] += 61
    assert not limiter.is_blocked("cle")
