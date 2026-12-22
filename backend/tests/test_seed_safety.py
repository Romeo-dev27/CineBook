"""
Garanties du seeding : ni le build ni un redémarrage ne doivent écraser le catalogue.

Chaque test travaille sur la base SQLite temporaire des tests (jamais sur la production)
et remet les films modifiés dans leur état d'origine.
"""

import re
from pathlib import Path

import pytest

import seed_db
from database import SessionLocal
from models import Movie

ROOT = Path(__file__).resolve().parents[2]


@pytest.fixture
def film():
    """Un film du catalogue de test, restauré après le test."""
    with SessionLocal() as db:
        m = db.query(Movie).order_by(Movie.id).first()
        movie_id, title, overview = m.id, m.title, m.overview
    yield movie_id
    with SessionLocal() as db:
        if db.get(Movie, movie_id) is None:
            seed_db.seed_database()  # réinsère le film supprimé
        else:
            m = db.get(Movie, movie_id)
            m.title, m.overview = title, overview
            db.commit()


def _edit(movie_id, **fields):
    with SessionLocal() as db:
        m = db.get(Movie, movie_id)
        for k, v in fields.items():
            setattr(m, k, v)
        db.commit()


def _read(movie_id):
    with SessionLocal() as db:
        m = db.get(Movie, movie_id)
        return (m.title, m.overview) if m else None


def test_redemarrage_ne_reecrit_pas_un_film_modifie(film):
    _edit(film, title="Titre admin", overview="Résumé admin")
    seed_db.seed_if_empty()
    seed_db.seed_if_empty()
    assert _read(film) == ("Titre admin", "Résumé admin")


def test_redemarrage_ne_recree_pas_un_film_supprime_par_l_admin(film):
    with SessionLocal() as db:
        before = db.query(Movie).count()
        db.delete(db.get(Movie, film))
        db.commit()
    seed_db.seed_if_empty()
    with SessionLocal() as db:
        assert db.get(Movie, film) is None
        assert db.query(Movie).count() == before - 1


def test_seed_manuel_par_defaut_n_ecrase_pas(film):
    _edit(film, title="Titre admin")
    seed_db.seed_database()
    assert _read(film)[0] == "Titre admin"


def test_seed_manuel_par_defaut_ajoute_les_films_manquants(film):
    with SessionLocal() as db:
        db.delete(db.get(Movie, film))
        db.commit()
    seed_db.seed_database()
    with SessionLocal() as db:
        assert db.get(Movie, film) is not None


def test_mise_a_jour_forcee_est_explicite(film):
    _edit(film, title="Titre admin")
    seed_db.seed_database(update_existing=True)
    assert _read(film)[0] != "Titre admin"


def test_option_en_ligne_de_commande_requise_pour_ecraser(film, monkeypatch):
    calls = []
    monkeypatch.setattr(seed_db, "init_db", lambda: None)
    monkeypatch.setattr(seed_db, "seed_database", lambda update_existing=False: calls.append(update_existing))
    seed_db._main([])
    seed_db._main(["--update-existing"])
    assert calls == [False, True]


def test_import_admin_tmdb_fonctionne_toujours(film, monkeypatch):
    """L'import volontaire d'un film depuis le dashboard admin reste possible après le seed."""
    seed_db.seed_if_empty()
    with SessionLocal() as db:
        new_id = 987654
        db.add(Movie(id=new_id, title="Import admin", year=2024))
        db.commit()
    seed_db.seed_if_empty()
    seed_db.seed_database()
    try:
        assert _read(new_id)[0] == "Import admin"
    finally:
        with SessionLocal() as db:
            db.delete(db.get(Movie, new_id))
            db.commit()


@pytest.mark.parametrize("script", ["build.sh", "backend/build.sh", "Dockerfile", "render.yaml"])
def test_build_ne_lance_aucun_seed(script):
    """Le build (script Render, image Docker) ne doit contenir aucune commande de seeding."""
    lines = [
        l for l in (ROOT / script).read_text(encoding="utf-8").splitlines()
        if not l.lstrip().startswith("#")
    ]
    assert not [l for l in lines if re.search(r"seed", l, re.I)]
