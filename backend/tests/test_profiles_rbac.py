"""
test_profiles_rbac.py — Tests complets pour les profils USER/ADMIN, RBAC,
historique, préférences, gestion catalogue TMDb et migrations sûres.

Utilise une base SQLite temporaire isolée afin de ne jamais altérer cinebook.db.
"""

import secrets
import sqlite3
import tempfile
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, event
from sqlalchemy.orm import sessionmaker

# Mots de passe de test générés à chaque exécution : aucun secret en dur (CWE-798).
ADMIN_PASSWORD = secrets.token_urlsafe(16)
USER_PASSWORD = secrets.token_urlsafe(16)
ALICE_PASSWORD = secrets.token_urlsafe(16)
ALICE_NEW_PASSWORD = secrets.token_urlsafe(16)
BOB_PASSWORD = secrets.token_urlsafe(16)
CAROL_PASSWORD = secrets.token_urlsafe(16)
DAVE_PASSWORD = secrets.token_urlsafe(16)

try:
    from main import app
    from database import get_db
    from auth import hash_password
    from migrations import run_safe_migrations
    from models import (
        AtmosphereTag,
        Genre,
        Movie,
        MovieColorPalette,
        MovieVector,
        User,
    )
    from movie_utils import ATMOSPHERE_TAGS, compute_movie_vectors
    import catalog_service
    import routes.admin as admin_routes
except ImportError:
    from backend.main import app
    from backend.database import get_db
    from backend.auth import hash_password
    from backend.migrations import run_safe_migrations
    from backend.models import (
        AtmosphereTag,
        Genre,
        Movie,
        MovieColorPalette,
        MovieVector,
        User,
    )
    from backend.movie_utils import ATMOSPHERE_TAGS, compute_movie_vectors
    import backend.catalog_service as catalog_service
    import backend.routes.admin as admin_routes


@pytest.fixture(scope="module")
def isolated_env():
    with tempfile.TemporaryDirectory() as tmpdir:
        db_path = Path(tmpdir) / "test_cinebook.db"
        test_engine = create_engine(
            f"sqlite:///{db_path}",
            connect_args={"check_same_thread": False},
        )

        @event.listens_for(test_engine, "connect")
        def _fk_on(dbapi_conn, _):
            cur = dbapi_conn.cursor()
            cur.execute("PRAGMA foreign_keys=ON")
            cur.close()

        run_safe_migrations(test_engine)
        TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=test_engine)

        # Peupler les données minimales (tags, genres, 3 films avec vecteurs)
        db = TestingSessionLocal()
        try:
            for tag_name in ATMOSPHERE_TAGS:
                db.add(AtmosphereTag(name=tag_name))
            drama = Genre(name="Drama")
            scifi = Genre(name="Science Fiction")
            action = Genre(name="Action")
            db.add_all([drama, scifi, action])
            db.flush()

            tag_objs = {t.name: t for t in db.query(AtmosphereTag).all()}
            palette = {
                "warmth": 0.2,
                "coolness": 0.6,
                "avg_brightness": 0.35,
                "avg_saturation": 0.5,
                "contrast": 0.25,
                "colorfulness": 0.2,
                "darkness_ratio": 0.45,
                "vividness_ratio": 0.3,
                "teal_ratio": 0.4,
                "orange_ratio": 0.2,
            }

            movies_spec = [
                (335984, "Blade Runner 2049", 2017, 8.1, 13000, 0.3, [scifi, drama], ["melancholic", "cold", "dreamlike"]),
                (603, "The Matrix", 1999, 8.2, 24000, 0.85, [action, scifi], ["tense", "kinetic", "dark"]),
                (152601, "Her", 2013, 8.0, 14000, 0.25, [drama, scifi], ["melancholic", "intimate", "warm"]),
            ]
            for mid, title, year, rating, votes, pacing, g_list, t_names in movies_spec:
                vecs = compute_movie_vectors(
                    genres=[g.name for g in g_list],
                    atmosphere_tags=t_names,
                    year=year,
                    pacing=pacing,
                    palette=palette,
                )
                db.add(
                    Movie(
                        id=mid,
                        title=title,
                        year=year,
                        overview=f"Synopsis of {title}",
                        vote_average=rating,
                        vote_count=votes,
                        popularity=50.0,
                        pacing=pacing,
                        genres=g_list,
                        atmosphere_tags=[tag_objs[n] for n in t_names],
                        color_palette=MovieColorPalette(**palette),
                        feature_vector=MovieVector(**vecs),
                    )
                )

            # Créer le premier administrateur directement en base (jamais via inscription publique)
            admin_user = User(
                email="admin@cinebook.test",
                hashed_password=hash_password(ADMIN_PASSWORD),
                display_name="Chef Opérateur",
                role="ADMIN",
                is_active=True,
                preferred_genres=[],
                preferred_moods=[],
                preferred_atmospheres=[],
            )
            db.add(admin_user)
            db.commit()
        finally:
            db.close()

        def override_get_db():
            session = TestingSessionLocal()
            try:
                yield session
            finally:
                session.close()

        app.dependency_overrides[get_db] = override_get_db
        try:
            yield TestClient(app), TestingSessionLocal
        finally:
            app.dependency_overrides.pop(get_db, None)
            test_engine.dispose()


def _register_and_headers(client: TestClient, email: str, password: str = USER_PASSWORD, extra: dict | None = None):
    payload = {"email": email, "password": password}
    if extra:
        payload.update(extra)
    res = client.post("/api/auth/register", json=payload)
    assert res.status_code == 201
    token = res.json()["access_token"]
    return res.json(), {"Authorization": f"Bearer {token}"}


def _login_headers(client: TestClient, email: str, password: str):
    res = client.post("/api/auth/login", json={"email": email, "password": password})
    assert res.status_code == 200
    token = res.json()["access_token"]
    return res.json(), {"Authorization": f"Bearer {token}"}


def test_user_profile_preferences_history_and_account_lifecycle(isolated_env):
    client, _ = isolated_env

    # 1. Inscription publique -> toujours USER même si role='ADMIN' est injecté
    reg_data, headers = _register_and_headers(
        client,
        "alice@example.com",
        ALICE_PASSWORD,
        extra={"role": "ADMIN", "display_name": "Alice Ciné"},
    )
    assert reg_data["user"]["role"] == "USER"
    assert reg_data["user"]["display_name"] == "Alice Ciné"
    assert "hashed_password" not in reg_data["user"]

    # 2. Accès profil + modification infos personnelles (tenter aussi d'injecter role=ADMIN)
    prof_res = client.get("/api/profile", headers=headers)
    assert prof_res.status_code == 200
    assert prof_res.json()["email"] == "alice@example.com"
    assert prof_res.json()["role"] == "USER"

    upd_res = client.patch(
        "/api/profile",
        headers=headers,
        json={"display_name": "Alice N.", "avatar_url": "avatar:cinema_2", "role": "ADMIN"},
    )
    assert upd_res.status_code == 200
    assert upd_res.json()["display_name"] == "Alice N."
    assert upd_res.json()["avatar_url"] == "avatar:cinema_2"
    assert upd_res.json()["role"] == "USER"

    # 3. Préférences cinématographiques + recommandations intégrées
    pref_res = client.put(
        "/api/profile/preferences",
        headers=headers,
        json={
            "preferred_genres": ["Science Fiction", "Drama"],
            "preferred_moods": ["Contemplatif"],
            "preferred_atmospheres": ["melancholic", "cold"],
        },
    )
    assert pref_res.status_code == 200
    assert pref_res.json()["preferred_genres"] == ["Science Fiction", "Drama"]

    rec_res = client.get("/api/profile/preferences/recommendations", headers=headers)
    assert rec_res.status_code == 200
    assert rec_res.json()["has_preferences"] is True
    assert isinstance(rec_res.json()["recommendations"], list)

    # 4. Historique de consultation (fiches vues)
    h1 = client.post("/api/profile/history/335984", headers=headers)
    assert h1.status_code == 201
    h2 = client.post("/api/profile/history/603", headers=headers)
    assert h2.status_code == 201
    # Re-consulter 335984 le fait remonter en tête sans doublon
    client.post("/api/profile/history/335984", headers=headers)

    hist_list = client.get("/api/profile/history", headers=headers)
    assert hist_list.status_code == 200
    hist_ids = [item["movie_id"] for item in hist_list.json()]
    assert hist_ids == [335984, 603]

    clear_res = client.delete("/api/profile/history", headers=headers)
    assert clear_res.status_code == 200
    assert client.get("/api/profile/history", headers=headers).json() == []

    # 5. Changement de mot de passe
    pwd_res = client.post(
        "/api/profile/change-password",
        headers=headers,
        json={"current_password": ALICE_PASSWORD, "new_password": ALICE_NEW_PASSWORD},
    )
    assert pwd_res.status_code == 200

    old_login = client.post(
        "/api/auth/login",
        json={"email": "alice@example.com", "password": ALICE_PASSWORD},
    )
    assert old_login.status_code == 401
    _, new_headers = _login_headers(client, "alice@example.com", ALICE_NEW_PASSWORD)

    # 6. Suppression de compte avec confirmation du mot de passe
    bad_del = client.request("DELETE", "/api/profile", headers=new_headers, json={"password": "wrong"})
    assert bad_del.status_code == 400
    ok_del = client.request("DELETE", "/api/profile", headers=new_headers, json={"password": ALICE_NEW_PASSWORD})
    assert ok_del.status_code == 200
    assert client.get("/api/profile", headers=new_headers).status_code == 401


def test_rbac_and_user_isolation_security(isolated_env):
    client, _ = isolated_env

    _, bob_headers = _register_and_headers(client, "bob@example.com", BOB_PASSWORD)
    _, carol_headers = _register_and_headers(client, "carol@example.com", CAROL_PASSWORD)

    # Watchlist isolation
    assert client.post("/api/watchlist", headers=bob_headers, json={"movie_id": 335984}).status_code == 201
    assert len(client.get("/api/watchlist", headers=carol_headers).json()) == 0
    # Carol cannot delete Bob's watchlist entry
    assert client.delete("/api/watchlist/335984", headers=carol_headers).status_code == 404
    assert len(client.get("/api/watchlist", headers=bob_headers).json()) == 1

    # Unauthenticated calls -> 401
    assert client.get("/api/profile").status_code == 401
    assert client.get("/api/admin/overview").status_code == 401
    assert client.get("/api/admin/users").status_code == 401

    # Regular USER accessing ADMIN endpoints -> 403
    assert client.get("/api/admin/overview", headers=bob_headers).status_code == 403
    assert client.get("/api/admin/users", headers=bob_headers).status_code == 403
    assert client.get("/api/admin/movies", headers=bob_headers).status_code == 403
    assert client.patch("/api/admin/users/1/role", headers=bob_headers, json={"role": "ADMIN"}).status_code == 403
    assert client.delete("/api/admin/movies/335984", headers=bob_headers).status_code == 403


def test_admin_dashboard_users_roles_and_tmdb_movies(isolated_env, monkeypatch):
    client, TestingSessionLocal = isolated_env

    _, admin_headers = _login_headers(client, "admin@cinebook.test", ADMIN_PASSWORD)
    _, dave_data_headers = _register_and_headers(client, "dave@example.com", DAVE_PASSWORD, extra={"display_name": "Dave Tester"})
    dave_id = _register_user_id_from_me(client, dave_data_headers)

    # 1. Statistiques réelles
    ov = client.get("/api/admin/overview", headers=admin_headers)
    assert ov.status_code == 200
    ov_json = ov.json()
    assert ov_json["total_movies"] == 3
    assert ov_json["admin_count"] >= 1
    assert ov_json["total_users"] >= 2
    assert len(ov_json["recent_users"]) >= 2

    # 2. Recherche utilisateurs & vérification absence de secrets/hash
    users_res = client.get("/api/admin/users?query=dave", headers=admin_headers)
    assert users_res.status_code == 200
    users_list = users_res.json()
    assert len(users_list) == 1
    assert users_list[0]["email"] == "dave@example.com"
    for forbidden_key in ("hashed_password", "password", "jwt_secret"):
        assert forbidden_key not in users_list[0]

    # 3. Désactivation / réactivation utilisateur
    deact = client.patch(f"/api/admin/users/{dave_id}/status", headers=admin_headers, json={"is_active": False})
    assert deact.status_code == 200
    assert deact.json()["is_active"] is False

    # L'utilisateur désactivé ne peut plus ni se connecter ni utiliser son ancien token
    assert client.post("/api/auth/login", json={"email": "dave@example.com", "password": DAVE_PASSWORD}).status_code == 403
    assert client.get("/api/profile", headers=dave_data_headers).status_code == 403

    react = client.patch(f"/api/admin/users/{dave_id}/status", headers=admin_headers, json={"is_active": True})
    assert react.status_code == 200
    assert react.json()["is_active"] is True
    assert client.get("/api/profile", headers=dave_data_headers).status_code == 200

    # 4. Gestion des rôles + protection du dernier admin
    admin_me = client.get("/api/auth/me", headers=admin_headers).json()
    self_demote = client.patch(
        f"/api/admin/users/{admin_me['id']}/role",
        headers=admin_headers,
        json={"role": "USER"},
    )
    assert self_demote.status_code == 400

    promote_dave = client.patch(
        f"/api/admin/users/{dave_id}/role",
        headers=admin_headers,
        json={"role": "ADMIN"},
    )
    assert promote_dave.status_code == 200
    assert promote_dave.json()["role"] == "ADMIN"

    # Dave (ADMIN) peut accéder à l'overview puis être rétrogradé en USER
    assert client.get("/api/admin/overview", headers=dave_data_headers).status_code == 200
    demote_dave = client.patch(
        f"/api/admin/users/{dave_id}/role",
        headers=admin_headers,
        json={"role": "USER"},
    )
    assert demote_dave.status_code == 200
    assert client.get("/api/admin/overview", headers=dave_data_headers).status_code == 403

    # 5. Gestion des films & import TMDb (mocké pour déterminisme réseau)
    monkeypatch.setattr(
        admin_routes,
        "search_tmdb_movies",
        lambda query, year=None: [
            {
                "tmdb_id": 27205,
                "title": "Inception",
                "original_title": "Inception",
                "year": 2010,
                "overview": "A thief who steals corporate secrets through dream-sharing technology.",
                "poster_path": "/oYuLEt3zVCKq57qu2F8dT7NIa6f.jpg",
                "backdrop_path": "/s3TBrRGB1iav7gFOCNx3H31MoES.jpg",
                "vote_average": 8.4,
                "vote_count": 35000,
            }
        ],
    )
    monkeypatch.setattr(
        catalog_service,
        "fetch_tmdb_movie_details",
        lambda tmdb_id: {
            "id": tmdb_id,
            "title": "Inception",
            "original_title": "Inception",
            "release_date": "2010-07-16",
            "overview": "Dream heist thriller.",
            "poster_path": "/oYuLEt3zVCKq57qu2F8dT7NIa6f.jpg",
            "backdrop_path": "/s3TBrRGB1iav7gFOCNx3H31MoES.jpg",
            "vote_average": 8.4,
            "vote_count": 35000,
            "popularity": 95.0,
            "runtime": 148,
            "genres": [{"name": "Action"}, {"name": "Science Fiction"}],
            "keywords": {"keywords": [{"name": "dream"}, {"name": "thriller"}]},
            "images": {"backdrops": []},
        },
    )
    monkeypatch.setattr(
        catalog_service,
        "extract_movie_palette",
        lambda movie_data: {
            "warmth": 0.25,
            "coolness": 0.55,
            "avg_brightness": 0.4,
            "avg_saturation": 0.4,
            "contrast": 0.3,
            "colorfulness": 0.25,
            "darkness_ratio": 0.4,
            "vividness_ratio": 0.2,
            "teal_ratio": 0.35,
            "orange_ratio": 0.15,
        },
    )

    tmdb_search = client.get("/api/admin/tmdb/search?query=Inception", headers=admin_headers)
    assert tmdb_search.status_code == 200
    assert tmdb_search.json()[0]["tmdb_id"] == 27205
    assert tmdb_search.json()[0]["already_in_catalog"] is False

    imported = client.post("/api/admin/movies/import-tmdb", headers=admin_headers, json={"tmdb_id": 27205})
    assert imported.status_code == 201
    assert imported.json()["title"] == "Inception"
    assert "Science Fiction" in imported.json()["genres"]

    # Mise à jour métadonnées
    edited = client.patch(
        "/api/admin/movies/27205",
        headers=admin_headers,
        json={"title": "Inception (Edited)", "pacing": 0.72, "atmosphere_tags": ["dreamlike", "tense"]},
    )
    assert edited.status_code == 200
    assert edited.json()["title"] == "Inception (Edited)"
    assert edited.json()["pacing"] == 0.72

    # Suppression du catalogue local
    deleted = client.delete("/api/admin/movies/27205", headers=admin_headers)
    assert deleted.status_code == 200
    assert client.get("/api/movies/27205").status_code == 404


def test_safe_migration_preserves_legacy_users():
    with tempfile.TemporaryDirectory() as tmpdir:
        db_path = Path(tmpdir) / "legacy.db"
        raw_conn = sqlite3.connect(db_path)
        raw_conn.execute(
            "CREATE TABLE users (id INTEGER PRIMARY KEY AUTOINCREMENT, email VARCHAR(255) UNIQUE NOT NULL, hashed_password VARCHAR(255) NOT NULL, created_at DATETIME)"
        )
        raw_conn.execute(
            "INSERT INTO users (email, hashed_password) VALUES (?, ?)",
            ("legacy@example.com", "pbkdf2:sha256:100000$aa$bb"),
        )
        raw_conn.commit()
        raw_conn.close()

        legacy_engine = create_engine(f"sqlite:///{db_path}")
        run_safe_migrations(legacy_engine)

        check_conn = sqlite3.connect(db_path)
        row = check_conn.execute(
            "SELECT email, hashed_password, role, is_active FROM users WHERE email = 'legacy@example.com'"
        ).fetchone()
        tables = {r[0] for r in check_conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
        check_conn.close()
        legacy_engine.dispose()

        assert row == ("legacy@example.com", "pbkdf2:sha256:100000$aa$bb", "USER", 1)
        assert "viewing_history" in tables


def _register_user_id_from_me(client: TestClient, headers: dict) -> int:
    res = client.get("/api/auth/me", headers=headers)
    assert res.status_code == 200
    return res.json()["id"]
