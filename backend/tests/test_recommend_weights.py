"""
Tests des pondérations de recommandation (AUD-02).

Une somme de pondérations nulle ou négative doit être refusée proprement
(exception dans le service, HTTP 422 dans l'API) au lieu de provoquer une division par zéro.
"""

import pytest
from fastapi.testclient import TestClient

try:
    from main import app
    from database import SessionLocal
    from recommender_service import InvalidRecommendationWeightsError, recommender_service
except ImportError:
    from backend.main import app
    from backend.database import SessionLocal
    from backend.recommender_service import InvalidRecommendationWeightsError, recommender_service

client = TestClient(app)

REFERENCE_ID = 335984  # Blade Runner 2049
KEYS = ["atmosphere", "visual", "genre", "era", "pacing"]


def _weights(**overrides):
    values = {key: 0.0 for key in KEYS}
    values.update(overrides)
    return values


@pytest.fixture
def db():
    session = SessionLocal()
    yield session
    session.close()


# --- Service (appel Python direct) ---

@pytest.mark.parametrize(
    "weights",
    [
        _weights(),
        _weights(genre=-1.0, visual=1.0),  # somme nulle
        {"atmosphere": 0.0, "visual": 0.0, "genre": -2.0, "era": 0.0, "pacing": 0.0},
    ],
)
def test_service_rejects_non_positive_total(db, weights):
    with pytest.raises(InvalidRecommendationWeightsError):
        recommender_service.recommend(db=db, reference_ids=[REFERENCE_ID], top_n=5, weights=weights)


def test_service_rejects_zero_weights_even_without_candidates(db):
    with pytest.raises(ValueError):
        recommender_service.recommend(db=db, reference_ids=[REFERENCE_ID], top_n=5, weights=_weights())


def test_service_accepts_single_positive_weight(db):
    results = recommender_service.recommend(
        db=db, reference_ids=[REFERENCE_ID], top_n=5, weights=_weights(genre=1.0)
    )
    assert results
    assert all(0.0 <= item["score"] <= 1.0 for item in results)


def test_service_accepts_normal_positive_weights(db):
    weights = {"atmosphere": 1.5, "visual": 1.0, "genre": 1.0, "era": 0.3, "pacing": 0.7}
    results = recommender_service.recommend(db=db, reference_ids=[REFERENCE_ID], top_n=5, weights=weights)
    assert 0 < len(results) <= 5
    assert all(0.0 <= item["score"] <= 1.0 for item in results)


# --- API ---

def test_api_returns_422_for_zero_weights():
    response = client.post(
        "/api/recommend",
        json={"movie_ids": [REFERENCE_ID], "top_n": 5, "weights": _weights()},
    )
    assert response.status_code == 422
    assert "strictement positive" in response.json()["detail"]


def test_api_accepts_single_positive_weight():
    response = client.post(
        "/api/recommend",
        json={"movie_ids": [REFERENCE_ID], "top_n": 5, "weights": _weights(genre=1.0)},
    )
    assert response.status_code == 200


def test_api_accepts_normal_positive_weights():
    response = client.post(
        "/api/recommend",
        json={"movie_ids": [REFERENCE_ID], "top_n": 5},
    )
    assert response.status_code == 200
