"""
Tests de la configuration : la clé TMDb n'est exigée que par le code qui interroge TMDb.
"""

import pytest

from data_pipeline import config


def test_missing_key_is_reported_only_when_required(monkeypatch):
    monkeypatch.setattr(config, "TMDB_API_KEY", "")
    with pytest.raises(EnvironmentError, match="TMDB_API_KEY manquante"):
        config.require_tmdb_api_key()


def test_configured_key_is_returned(monkeypatch):
    monkeypatch.setattr(config, "TMDB_API_KEY", "cle-factice")
    assert config.require_tmdb_api_key() == "cle-factice"


def test_local_env_key_is_never_used_by_tests():
    assert config.TMDB_API_KEY == ""
    assert config.GEMINI_API_KEY == ""
