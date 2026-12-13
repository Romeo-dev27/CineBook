"""
Tests du service catalogue : palette extraite de vraies images, import et modification de films.

Le réseau est entièrement simulé : aucun appel à TMDb, aucune clé réelle.
"""

import io
import json
import urllib.error

import pytest
from fastapi.testclient import TestClient
from PIL import Image
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

try:
    import tmdb_importer
    import watch_providers_service as providers_module
    from auth import require_admin
    from database import get_db
    from main import app
    from migrations import run_safe_migrations
    from models import AtmosphereTag, Movie, User
    from movie_utils import ATMOSPHERE_TAGS, COLOR_KEYS
    from recommender_service import recommender_service
except ImportError:
    import backend.tmdb_importer as tmdb_importer
    import backend.watch_providers_service as providers_module
    from backend.auth import require_admin
    from backend.database import get_db
    from backend.main import app
    from backend.migrations import run_safe_migrations
    from backend.models import AtmosphereTag, Movie, User
    from backend.movie_utils import ATMOSPHERE_TAGS, COLOR_KEYS
    from backend.recommender_service import recommender_service

ORANGE = (255, 128, 0)
TEAL = (0, 200, 200)
IMPORT_URL = "/api/admin/movies/import-tmdb"


def _encode(image, image_format):
    buffer = io.BytesIO()
    image.save(buffer, image_format)
    return buffer.getvalue()


def _solid(color, image_format="PNG"):
    return _encode(Image.new("RGB", (200, 112), color), image_format)


@pytest.fixture
def orange_teal_png():
    """Vrai fichier PNG : moitié gauche orange, moitié droite bleu-vert."""
    image = Image.new("RGB", (200, 112), ORANGE)
    image.paste(TEAL, (100, 0, 200, 112))
    return _encode(image, "PNG")


@pytest.fixture
def fake_tmdb(monkeypatch):
    """Remplace urlopen : `images` associe un chemin d'image à ses octets ou à une exception."""
    images = {}

    def urlopen(request, timeout=None):
        url = request.full_url
        if url.startswith(tmdb_importer.TMDB_IMAGE_BASE_URL):
            content = images["/" + url.rsplit("/", 1)[1]]
            if isinstance(content, Exception):
                raise content
            return io.BytesIO(content)
        if "/watch/providers" in url:
            return io.BytesIO(b'{"results": {}}')
        movie_id = int(url.split("?")[0].rsplit("/", 1)[1])
        return io.BytesIO(json.dumps({
            "id": movie_id,
            "title": f"Film {movie_id}",
            "original_title": f"Film {movie_id}",
            "release_date": "2010-07-16",
            "overview": "Un film de test.",
            "vote_average": 7.5,
            "vote_count": 1200,
            "popularity": 12.0,
            "runtime": 120,
            "genres": [{"name": "Action"}, {"name": "Science Fiction"}],
            "keywords": {"keywords": [{"name": "dream"}]},
            "images": {"backdrops": [{"file_path": path} for path in images]},
        }).encode())

    monkeypatch.setenv("TMDB_API_KEY", "cle-factice")
    monkeypatch.setattr(tmdb_importer.urllib.request, "urlopen", urlopen)
    service = providers_module.watch_providers_service
    monkeypatch.setattr(service, "_cache", dict(service._cache))
    return images


@pytest.fixture
def db(tmp_path):
    """Base vide, propre à chaque test."""
    engine = create_engine(
        f"sqlite:///{(tmp_path / 'catalog.db').as_posix()}",
        connect_args={"check_same_thread": False},
    )
    run_safe_migrations(engine)
    session = sessionmaker(autoflush=False, bind=engine)()
    session.add_all(AtmosphereTag(name=name) for name in ATMOSPHERE_TAGS)
    session.commit()
    yield session
    session.close()
    engine.dispose()


@pytest.fixture
def admin_client(db, monkeypatch):
    monkeypatch.setitem(app.dependency_overrides, get_db, lambda: db)
    monkeypatch.setitem(
        app.dependency_overrides, require_admin, lambda: User(id=1, role="ADMIN", is_active=True)
    )
    return TestClient(app)


# --- Extraction de palette ---

def test_palette_measures_known_colors(orange_teal_png):
    palette = tmdb_importer.extract_palette_from_backdrop_bytes(orange_teal_png)

    assert set(palette) == set(COLOR_KEYS)
    for key in ("warmth", "orange_ratio", "coolness", "teal_ratio"):
        assert palette[key] == pytest.approx(0.5, abs=0.01)
    assert palette["avg_saturation"] == pytest.approx(1.0)
    assert palette["avg_brightness"] == pytest.approx((1.0 + 200 / 255) / 2, abs=0.01)
    assert palette["darkness_ratio"] == 0.0


def test_palette_reads_jpeg_like_tmdb():
    palette = tmdb_importer.extract_palette_from_backdrop_bytes(_solid(ORANGE, "JPEG"))
    assert palette["warmth"] == 1.0
    assert palette["coolness"] == 0.0


@pytest.mark.parametrize("content", [
    b"",
    b"<html>pas une image</html>",
    _solid(ORANGE)[:60],  # fichier tronqué
    _solid(ORANGE, "GIF"),  # format non servi par TMDb
], ids=["vide", "html", "tronquee", "gif"])
def test_unreadable_image_gives_no_palette(content):
    assert tmdb_importer.extract_palette_from_backdrop_bytes(content) is None


def test_palette_uses_remaining_image_when_one_is_unavailable(fake_tmdb):
    fake_tmdb["/ko.jpg"] = urllib.error.URLError("indisponible")
    fake_tmdb["/ok.png"] = _solid(TEAL)
    movie_data = {"images": {"backdrops": [{"file_path": "/ko.jpg"}, {"file_path": "/ok.png"}]}}

    assert tmdb_importer.extract_movie_palette(movie_data)["teal_ratio"] == 1.0


# --- Import par l'API ---

def test_import_stores_the_extracted_palette(admin_client, db, fake_tmdb, orange_teal_png):
    fake_tmdb["/affiche.png"] = orange_teal_png

    response = admin_client.post(IMPORT_URL, json={"tmdb_id": 900001})

    assert response.status_code == 201
    body = response.json()
    assert body["title"] == "Film 900001"
    assert body["year"] == 2010
    assert set(body["genres"]) == {"Action", "Science Fiction"}
    assert body["color_palette"]["orange_ratio"] == pytest.approx(0.5, abs=0.01)
    assert body["color_palette"]["teal_ratio"] == pytest.approx(0.5, abs=0.01)
    assert any(db.get(Movie, 900001).feature_vector.visual_vec)

    duplicate = admin_client.post(IMPORT_URL, json={"tmdb_id": 900001})
    assert duplicate.status_code == 409
    assert duplicate.json()["detail"] == "Le film 'Film 900001' (ID TMDb 900001) est déjà dans le catalogue."


@pytest.mark.parametrize("images", [
    {},
    {"/a.jpg": urllib.error.URLError("indisponible")},
    {"/a.jpg": b"pas une image"},
], ids=["aucune-image", "inaccessible", "illisible"])
def test_import_without_usable_image_does_not_invent_a_palette(
    admin_client, db, fake_tmdb, images, caplog
):
    fake_tmdb.update(images)

    response = admin_client.post(IMPORT_URL, json={"tmdb_id": 900002})

    assert response.status_code == 201
    assert response.json()["color_palette"] is None
    assert db.get(Movie, 900002).feature_vector.visual_vec == [0.0] * len(COLOR_KEYS)
    assert "aucune palette extraite" in caplog.text
    assert "cle-factice" not in caplog.text

    # Une modification ultérieure ne doit pas non plus inventer de couleurs.
    edited = admin_client.patch("/api/admin/movies/900002", json={"pacing": 0.9})
    assert edited.status_code == 200
    assert edited.json()["color_palette"] is None
    vector = db.get(Movie, 900002).feature_vector
    assert vector.pacing_scalar == 0.9
    assert vector.visual_vec == [0.0] * len(COLOR_KEYS)


def test_imported_palettes_drive_visual_recommendations(admin_client, db, fake_tmdb):
    """Des films identiques sauf par leurs images : le plus proche visuellement passe en tête."""
    for movie_id, content in [
        (1, _solid(ORANGE)),
        (2, _solid(TEAL)),
        (3, _solid((250, 120, 10))),
        (4, b"pas une image"),
    ]:
        fake_tmdb.clear()
        fake_tmdb["/image.png"] = content
        assert admin_client.post(IMPORT_URL, json={"tmdb_id": movie_id}).status_code == 201

    results = recommender_service.recommend(db, reference_id=1, discovery_slider=0.0)

    assert [item["id"] for item in results] == [3, 2, 4]
    assert results[-1]["sub_scores"]["Esthétique Visuelle"] == 0.0


def test_update_keeps_palette_and_refreshes_vectors(admin_client, db, fake_tmdb, orange_teal_png):
    fake_tmdb["/affiche.png"] = orange_teal_png
    admin_client.post(IMPORT_URL, json={"tmdb_id": 900003})
    before = db.get(Movie, 900003).feature_vector
    visual, genre = list(before.visual_vec), list(before.genre_vec)

    response = admin_client.patch(
        "/api/admin/movies/900003",
        json={"genres": ["Drama", " Drama "], "atmosphere_tags": ["Tense", "inconnu"], "year": 1999},
    )

    assert response.status_code == 200
    body = response.json()
    assert (body["genres"], body["atmosphere_tags"], body["year"]) == (["Drama"], ["tense"], 1999)
    after = db.get(Movie, 900003).feature_vector
    assert after.visual_vec == visual
    assert after.genre_vec != genre


def test_update_unknown_movie_returns_404(admin_client):
    response = admin_client.patch("/api/admin/movies/999999", json={"title": "X"})
    assert response.status_code == 404
    assert response.json()["detail"] == "Film introuvable."


def test_tmdb_error_is_reported_and_nothing_is_saved(admin_client, db, fake_tmdb, monkeypatch):
    def not_found(request, timeout=None):
        raise urllib.error.HTTPError(request.full_url, 404, "Not Found", {}, None)

    monkeypatch.setattr(tmdb_importer.urllib.request, "urlopen", not_found)

    response = admin_client.post(IMPORT_URL, json={"tmdb_id": 900004})

    assert response.status_code == 404
    assert response.json()["detail"] == "Film introuvable sur TMDb."
    assert db.query(Movie).count() == 0
