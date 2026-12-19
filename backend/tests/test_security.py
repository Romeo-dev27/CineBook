"""
test_security.py — Tests de sécurité : hachage Argon2id et migration PBKDF2, anti brute-force,
révocation des jetons après changement de mot de passe, politique de mot de passe.

Les mots de passe sont générés à l'exécution (jamais écrits en dur, CWE-798).
"""

import hashlib
import secrets
import uuid
from datetime import datetime, timedelta, timezone

import jwt
import pytest
from argon2 import PasswordHasher
from fastapi.testclient import TestClient

try:
    from main import app
    import auth
    import rate_limit
    from database import SessionLocal
    from models import User
    from promote_admin import promote_or_create_admin
except ImportError:
    from backend.main import app
    from backend import auth, rate_limit
    from backend.database import SessionLocal
    from backend.models import User
    from backend.promote_admin import promote_or_create_admin

client = TestClient(app)


@pytest.fixture(autouse=True)
def _reset_rate_limit():
    rate_limit.clear_all()
    yield
    rate_limit.clear_all()


def _email():
    return f"secu_{uuid.uuid4().hex[:10]}@example.com"


def _secret():
    return secrets.token_urlsafe(16)


def _legacy_pbkdf2(password: str) -> str:
    """Produit un hachage au format historique de CineBook (PBKDF2-SHA256)."""
    salt = secrets.token_bytes(16)
    iterations = 100_000
    derived = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations)
    return f"pbkdf2:sha256:{iterations}${salt.hex()}${derived.hex()}"


def _register(email, password):
    res = client.post("/api/auth/register", json={"email": email, "password": password})
    assert res.status_code == 201, res.text
    return res.json()


def test_new_passwords_are_hashed_with_argon2id():
    email = _email()
    _register(email, _secret())
    db = SessionLocal()
    try:
        user = db.query(User).filter(User.email == email.lower()).one()
        assert user.hashed_password.startswith("$argon2id$")
    finally:
        db.close()


def test_legacy_pbkdf2_account_is_migrated_on_login():
    email = _email()
    password = _secret()
    db = SessionLocal()
    try:
        user = User(email=email.lower(), hashed_password=_legacy_pbkdf2(password), is_active=True, role="user")
        db.add(user)
        db.commit()
    finally:
        db.close()

    res = client.post("/api/auth/login", json={"email": email, "password": password})
    assert res.status_code == 200, res.text

    db = SessionLocal()
    try:
        user = db.query(User).filter(User.email == email.lower()).one()
        assert user.hashed_password.startswith("$argon2id$")
        PasswordHasher().verify(user.hashed_password, password)
    finally:
        db.close()


def test_wrong_password_is_rejected_for_legacy_account():
    email = _email()
    db = SessionLocal()
    try:
        db.add(User(email=email.lower(), hashed_password=_legacy_pbkdf2(_secret()), is_active=True, role="user"))
        db.commit()
    finally:
        db.close()
    res = client.post("/api/auth/login", json={"email": email, "password": _secret()})
    assert res.status_code == 401


def test_login_is_blocked_after_repeated_failures():
    email = _email()
    _register(email, _secret())
    for _ in range(rate_limit.MAX_FAILURES):
        res = client.post("/api/auth/login", json={"email": email, "password": _secret()})
        assert res.status_code == 401
    # Même avec le bon mot de passe, le compte est temporairement bloqué
    blocked = client.post("/api/auth/login", json={"email": email, "password": _secret()})
    assert blocked.status_code == 429


def test_successful_login_resets_failure_counter():
    email = _email()
    password = _secret()
    _register(email, password)
    for _ in range(rate_limit.MAX_FAILURES - 1):
        client.post("/api/auth/login", json={"email": email, "password": _secret()})
    ok = client.post("/api/auth/login", json={"email": email, "password": password})
    assert ok.status_code == 200
    # Compteur remis à zéro : un nouvel échec ne suffit pas à bloquer le compte
    client.post("/api/auth/login", json={"email": email, "password": _secret()})
    ok = client.post("/api/auth/login", json={"email": email, "password": password})
    assert ok.status_code == 200


def test_change_password_revokes_previous_tokens():
    email = _email()
    old_password = _secret()
    old_token = _register(email, old_password)["access_token"]
    headers = {"Authorization": f"Bearer {old_token}"}

    new_password = _secret()
    res = client.post(
        "/api/profile/change-password",
        headers=headers,
        json={"current_password": old_password, "new_password": new_password},
    )
    assert res.status_code == 200, res.text
    new_token = res.json()["access_token"]

    # L'ancien jeton n'est plus accepté, le nouveau reste valide pour la session courante
    assert client.get("/api/auth/me", headers=headers).status_code == 401
    assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {new_token}"}).status_code == 200


def test_password_policy_minimum_length_on_register():
    res = client.post("/api/auth/register", json={"email": _email(), "password": _secret()[:6]})
    assert res.status_code == 422


def test_password_policy_maximum_length_on_register():
    res = client.post("/api/auth/register", json={"email": _email(), "password": "x" * 129})
    assert res.status_code == 422


def test_cors_does_not_reflect_unknown_origin():
    res = client.get("/health", headers={"Origin": "https://evil.example"})
    assert res.headers.get("access-control-allow-origin") != "https://evil.example"
    assert res.headers.get("access-control-allow-origin") != "*"


def test_security_headers_present():
    res = client.get("/health")
    assert res.headers.get("x-content-type-options") == "nosniff"
    assert res.headers.get("x-frame-options") is not None


# --- Jetons liés au compte, pas seulement à son identifiant ---
# SQLite réattribue l'id d'un compte supprimé, et la base repart de zéro sur Render Free.

def _bearer(token):
    return {"Authorization": f"Bearer {token}"}


def test_token_of_deleted_account_cannot_open_the_account_reusing_its_id():
    password = _secret()
    old = _register(_email(), password)
    res = client.request(
        "DELETE", "/api/profile", headers=_bearer(old["access_token"]), json={"password": password}
    )
    assert res.status_code == 200

    new = _register(_email(), _secret())
    if SessionLocal.kw["bind"].dialect.name == "sqlite":  # condition de l'attaque ; PostgreSQL ne réattribue jamais un id
        assert new["user"]["id"] == old["user"]["id"]
    assert client.get("/api/auth/me", headers=_bearer(old["access_token"])).status_code == 401
    assert client.get("/api/auth/me", headers=_bearer(new["access_token"])).status_code == 200


def _signed_token(user, issued_at, **overrides):
    claims = {
        "sub": str(user["id"]), "email": user["email"], "tv": 0,
        "iat": issued_at, "exp": datetime.now(timezone.utc) + timedelta(days=1),
    }
    claims.update(overrides)
    return jwt.encode(
        {k: v for k, v in claims.items() if v is not None}, auth.JWT_SECRET, algorithm=auth.JWT_ALGORITHM
    )


def test_token_issued_before_account_creation_is_rejected():
    user = _register(_email(), _secret())["user"]
    now = datetime.now(timezone.utc)
    assert client.get("/api/auth/me", headers=_bearer(_signed_token(user, now))).status_code == 200
    before = _signed_token(user, now - timedelta(hours=1))
    assert client.get("/api/auth/me", headers=_bearer(before)).status_code == 401


@pytest.mark.parametrize("claim", ["email", "iat"])
def test_token_without_account_binding_claims_is_rejected(claim):
    user = _register(_email(), _secret())["user"]
    token = _signed_token(user, datetime.now(timezone.utc), **{claim: None})
    assert client.get("/api/auth/me", headers=_bearer(token)).status_code == 401


# --- Validation des entrées enregistrées en base ---

def test_watchlist_rejects_unknown_status_and_oversized_notes():
    headers = _bearer(_register(_email(), _secret())["access_token"])
    url, movie = "/api/watchlist", {"movie_id": 335984}
    assert client.post(url, headers=headers, json={**movie, "status": "inconnu"}).status_code == 422
    assert client.post(url, headers=headers, json={**movie, "notes": "a" * 2001}).status_code == 422
    for value in ("to_watch", "watched", "favorite"):
        res = client.post(url, headers=headers, json={**movie, "status": value, "notes": "a" * 2000})
        assert res.status_code == 201
    assert client.patch(f"{url}/335984", headers=headers, json={"status": "inconnu"}).status_code == 422
    assert client.patch(f"{url}/335984", headers=headers, json={"notes": "a" * 2001}).status_code == 422


def test_preferences_reject_oversized_values():
    headers = _bearer(_register(_email(), _secret())["access_token"])
    url = "/api/profile/preferences"
    assert client.put(url, headers=headers, json={"preferred_genres": ["a" * 101]}).status_code == 422
    assert client.put(url, headers=headers, json={"preferred_genres": ["Drama"]}).status_code == 200


def test_register_rejects_oversized_email():
    res = client.post(
        "/api/auth/register", json={"email": "a" * 250 + "@example.com", "password": _secret()}
    )
    assert res.status_code == 422


def test_admin_creation_follows_the_password_policy():
    with pytest.raises(ValueError):
        promote_or_create_admin(
            _email(), create_if_missing=True, password=_secret()[:7], require_postgres=False
        )
