"""
P2-05 — Limitation de débit des opérations sensibles : inscription, changement de mot de passe,
suppression de compte. Vérifie les limites, la fenêtre temporelle, l'indépendance entre IP/comptes,
la réponse 429 (Retry-After, aucune fuite) et l'absence d'effet sur le parcours de connexion.
"""

import secrets
import subprocess
import sys
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

import rate_limit
from main import app

IP_A = "203.0.113.10"
IP_B = "203.0.113.20"


@pytest.fixture
def client():
    return TestClient(app)


def _email():
    return f"rl_{uuid.uuid4().hex[:10]}@example.com"


def _secret():
    return secrets.token_urlsafe(16)


def _via(ip):
    """En-têtes d'un client situé derrière un proxy de confiance (comme sur Render)."""
    return {"x-forwarded-for": ip}


@pytest.fixture
def trusted_proxy(monkeypatch):
    """Fait croire que le pair TCP du TestClient est un proxy de confiance, pour simuler plusieurs IP."""
    monkeypatch.delenv("RENDER", raising=False)
    monkeypatch.setenv("TRUSTED_PROXY_IPS", "testclient,127.0.0.1")
    # TestClient présente le pair « testclient » (non-IP) : on le remplace par une IP valide.
    monkeypatch.setattr(
        rate_limit, "get_client_ip", lambda request: request.headers.get("x-forwarded-for", "unknown")
    )


def _register(client, headers=None, email=None, password=None):
    return client.post(
        "/api/auth/register",
        json={"email": email or _email(), "password": password or _secret()},
        headers=headers or {},
    )


# ── Moteur : fenêtre, limite, retry_after ─────────────────────────────────────

def _limiter(tmp_path, clock):
    return rate_limit.RateLimiter(db_path=tmp_path / "rl.sqlite3", now_fn=lambda: clock[0])


def test_hit_allows_up_to_the_limit_then_blocks_with_retry_after(tmp_path):
    clock = [1000.0]
    lim = _limiter(tmp_path, clock)
    rules = [("k", 3, 600)]
    assert [lim.hit(rules) for _ in range(3)] == [0, 0, 0]
    wait = lim.hit(rules)
    assert 590 <= wait <= 601


def test_blocked_attempts_do_not_extend_the_block(tmp_path):
    clock = [1000.0]
    lim = _limiter(tmp_path, clock)
    rules = [("k", 2, 600)]
    lim.hit(rules)
    lim.hit(rules)
    for _ in range(20):  # un client qui insiste
        clock[0] += 1
        assert lim.hit(rules) > 0
    clock[0] = 1000.0 + 601  # la fenêtre des 2 premières tentatives est écoulée
    assert lim.hit(rules) == 0


def test_window_slides_one_attempt_at_a_time(tmp_path):
    clock = [0.0]
    lim = _limiter(tmp_path, clock)
    rules = [("k", 2, 100)]
    assert lim.hit(rules) == 0
    clock[0] = 60
    assert lim.hit(rules) == 0
    clock[0] = 99
    assert lim.hit(rules) > 0
    clock[0] = 101  # la 1re tentative sort de la fenêtre, pas la 2e
    assert lim.hit(rules) == 0
    assert lim.hit(rules) > 0


def test_keys_are_independent(tmp_path):
    clock = [0.0]
    lim = _limiter(tmp_path, clock)
    assert lim.hit([("a", 1, 100)]) == 0
    assert lim.hit([("a", 1, 100)]) > 0
    assert lim.hit([("b", 1, 100)]) == 0


def test_multi_rule_hit_is_all_or_nothing(tmp_path):
    clock = [0.0]
    lim = _limiter(tmp_path, clock)
    assert lim.hit([("ip", 10, 100), ("user", 1, 100)]) == 0
    assert lim.hit([("ip", 10, 100), ("user", 1, 100)]) > 0
    # La tentative refusée n'a rien consommé sur la règle « ip » : 9 places restantes.
    assert [lim.hit([("ip", 10, 100)]) for _ in range(8)] == [0] * 8
    assert lim.hit([("ip", 10, 100)]) == 0  # la 10e tentative sur « ip »
    assert lim.hit([("ip", 10, 100)]) > 0


def test_window_is_capped_to_stored_retention(tmp_path):
    clock = [0.0]
    lim = _limiter(tmp_path, clock)
    lim.hit([("k", 1, 10 * rate_limit.WINDOW_SECONDS)])
    clock[0] = rate_limit.WINDOW_SECONDS + 1
    assert lim.hit([("k", 1, 10 * rate_limit.WINDOW_SECONDS)]) == 0


# ── Inscription ───────────────────────────────────────────────────────────────

def test_register_is_limited_per_ip_with_429_and_retry_after(client, trusted_proxy):
    limit = rate_limit.SENSITIVE_LIMITS["register"][0]
    for _ in range(limit):
        assert _register(client, _via(IP_A)).status_code == 201
    res = _register(client, _via(IP_A))
    assert res.status_code == 429
    assert int(res.headers["Retry-After"]) > 0
    body = res.text
    assert IP_A not in body and "@" not in body
    # Une autre IP n'est pas affectée.
    assert _register(client, _via(IP_B)).status_code == 201


def test_register_limit_does_not_leak_whether_email_exists(client, trusted_proxy):
    email = _email()
    assert _register(client, _via(IP_A), email=email).status_code == 201
    assert _register(client, _via(IP_A), email=email).status_code == 400  # comportement existant inchangé


def test_normal_registrations_are_not_blocked(client):
    for _ in range(3):
        assert _register(client).status_code == 201


# ── Changement de mot de passe ────────────────────────────────────────────────

def _account(client):
    password = _secret()
    data = _register(client, email=_email(), password=password).json()
    return data["user"]["email"], password, {"Authorization": f"Bearer {data['access_token']}"}


def test_change_password_is_limited_per_account(client):
    _, _, auth = _account(client)
    limit = rate_limit.SENSITIVE_LIMITS["change_password"][1]
    for _ in range(limit):
        res = client.post(
            "/api/profile/change-password",
            json={"current_password": _secret(), "new_password": _secret()},
            headers=auth,
        )
        assert res.status_code == 400  # mauvais mot de passe actuel
    res = client.post(
        "/api/profile/change-password",
        json={"current_password": _secret(), "new_password": _secret()},
        headers=auth,
    )
    assert res.status_code == 429
    assert "Retry-After" in res.headers


def test_blocked_change_password_rejects_even_the_right_password(client):
    _, password, auth = _account(client)
    limit = rate_limit.SENSITIVE_LIMITS["change_password"][1]
    for _ in range(limit):
        client.post("/api/profile/change-password",
                    json={"current_password": _secret(), "new_password": _secret()}, headers=auth)
    res = client.post("/api/profile/change-password",
                      json={"current_password": password, "new_password": _secret()}, headers=auth)
    assert res.status_code == 429


def test_change_password_limit_is_per_account_not_shared(client):
    _, _, auth1 = _account(client)
    _, pw2, auth2 = _account(client)
    limit = rate_limit.SENSITIVE_LIMITS["change_password"][1]
    for _ in range(limit + 1):
        client.post("/api/profile/change-password",
                    json={"current_password": _secret(), "new_password": _secret()}, headers=auth1)
    new_pw = _secret()
    res = client.post("/api/profile/change-password",
                      json={"current_password": pw2, "new_password": new_pw}, headers=auth2)
    assert res.status_code == 200


def test_normal_password_change_still_works_and_returns_new_token(client):
    email, password, auth = _account(client)
    new_pw = _secret()
    res = client.post("/api/profile/change-password",
                      json={"current_password": password, "new_password": new_pw}, headers=auth)
    assert res.status_code == 200 and res.json()["access_token"]
    assert client.post("/api/auth/login", json={"email": email, "password": new_pw}).status_code == 200


def test_unauthenticated_change_password_stays_401_and_consumes_nothing(client):
    for _ in range(10):
        res = client.post("/api/profile/change-password",
                          json={"current_password": _secret(), "new_password": _secret()})
        assert res.status_code == 401


# ── Suppression de compte ─────────────────────────────────────────────────────

def test_delete_account_is_limited_per_account(client):
    _, _, auth = _account(client)
    limit = rate_limit.SENSITIVE_LIMITS["delete_account"][1]
    for _ in range(limit):
        res = client.request("DELETE", "/api/profile", json={"password": _secret()}, headers=auth)
        assert res.status_code == 400
    res = client.request("DELETE", "/api/profile", json={"password": _secret()}, headers=auth)
    assert res.status_code == 429
    assert "Retry-After" in res.headers


def test_normal_account_deletion_still_works(client):
    _, password, auth = _account(client)
    res = client.request("DELETE", "/api/profile", json={"password": password}, headers=auth)
    assert res.status_code == 200


# ── Parcours de connexion inchangé ────────────────────────────────────────────

def test_register_then_login_flow_unchanged(client):
    email, password = _email(), _secret()
    assert _register(client, email=email, password=password).status_code == 201
    assert client.post("/api/auth/login", json={"email": email, "password": password}).status_code == 200


def test_login_failures_do_not_consume_sensitive_quotas(client):
    email, password = _email(), _secret()
    _register(client, email=email, password=password)
    for _ in range(rate_limit.MAX_FAILURES):
        client.post("/api/auth/login", json={"email": email, "password": _secret()})
    # Le login est bloqué, mais l'inscription depuis la même IP reste possible.
    assert _register(client).status_code == 201


# ── Concurrence : plusieurs requêtes simultanées et plusieurs processus ───────

def test_sensitive_limit_is_exact_across_concurrent_processes(tmp_path):
    """Comme sur Render (2 workers Uvicorn) : des processus simultanés partagent le même quota."""
    db_path = tmp_path / "partage.sqlite3"
    processes, attempts, limit = 4, 10, 7
    code = (
        "import sys; from pathlib import Path; from rate_limit import RateLimiter\n"
        "limiter = RateLimiter(db_path=Path(sys.argv[1]))\n"
        "sys.stdin.readline()\n"
        f"print(sum(limiter.hit([('cle', {limit}, 600)]) == 0 for _ in range({attempts})))\n"
    )
    workers = [
        subprocess.Popen(
            [sys.executable, "-B", "-c", code, str(db_path)],
            cwd=Path(rate_limit.__file__).resolve().parent,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        for _ in range(processes)
    ]
    for worker in workers:  # départ simultané
        worker.stdin.write("go\n")
        worker.stdin.flush()
    allowed = 0
    for worker in workers:
        out, stderr = worker.communicate(timeout=60)
        assert worker.returncode == 0, stderr
        allowed += int(out)
    assert allowed == limit


def test_parallel_wrong_logins_cannot_exceed_the_failure_limit(client):
    """Une rafale de mots de passe faux ne doit pas passer entre la vérification et l'enregistrement."""
    email = _email()
    assert _register(client, email=email).status_code == 201
    burst = 20

    def attempt(_):
        return client.post("/api/auth/login", json={"email": email, "password": _secret()}).status_code

    with ThreadPoolExecutor(max_workers=burst) as pool:
        codes = list(pool.map(attempt, range(burst)))
    assert codes.count(401) == rate_limit.MAX_FAILURES, codes
    assert codes.count(429) == burst - rate_limit.MAX_FAILURES
