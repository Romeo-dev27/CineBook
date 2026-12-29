"""
bench_api.py — Mesure du temps de réponse de l'API sur une copie jetable des données.

Usage (depuis la racine du dépôt) :
    python backend/benchmarks/bench_api.py --movies 1000 --repeat 15
    python backend/benchmarks/bench_api.py --backend /autre/copie/backend   # comparer deux versions

Ce que le script fait :
  1. crée une base SQLite TEMPORAIRE (jamais cinebook.db) et la remplit avec les 142 films
     du dépôt (fichiers JSON locaux, aucun appel TMDb) ;
  2. si --movies dépasse 142, ajoute des films SYNTHÉTIQUES (copies des vrais films, avec
     un identifiant et un titre différents) pour simuler un catalogue plus gros ;
  3. appelle l'API en mémoire (TestClient, sans réseau) et affiche la médiane de chaque appel.
Le dossier temporaire est supprimé à la fin.
"""

import argparse
import os
import random
import shutil
import statistics
import sys
import tempfile
import time
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("--backend", default=str(Path(__file__).resolve().parent.parent))
parser.add_argument("--movies", type=int, default=142)
parser.add_argument("--repeat", type=int, default=15)
args = parser.parse_args()

TMP = Path(tempfile.mkdtemp(prefix="cinebook_bench_"))
os.environ["DATABASE_URL"] = f"sqlite:///{(TMP / 'bench.db').as_posix()}"
os.environ["RATE_LIMIT_DB_PATH"] = str(TMP / "rate_limit.sqlite3")
os.environ["TMDB_API_KEY"] = ""  # aucun appel TMDb possible
sys.path.insert(0, args.backend)

try:
    import main  # crée les tables et insère les 142 films dans la base temporaire
    from database import SessionLocal
    from auth import create_user_token
    from models import ROLE_ADMIN, AtmosphereTag, Genre, Movie, MovieColorPalette, MovieVector, User
    from watch_providers_service import watch_providers_service
    from fastapi.testclient import TestClient

    SYNTHETIC_START = 10_000_000
    PLATFORMS = [
        {"id": 8, "name": "Netflix", "logo_path": "/n.png"},
        {"id": 119, "name": "Amazon Prime Video", "logo_path": "/p.png"},
        {"id": 337, "name": "Disney Plus", "logo_path": "/d.png"},
    ]

    def add_synthetic_movies(total: int) -> None:
        db = SessionLocal()
        try:
            real = db.query(Movie).order_by(Movie.id).all()
            rng = random.Random(42)
            for i in range(total - len(real)):
                src = real[i % len(real)]
                mid = SYNTHETIC_START + i
                vec = src.feature_vector
                db.add(Movie(
                    id=mid, title=f"Écho synthétique {i} — {src.title}", original_title=src.title,
                    year=src.year, overview=src.overview, poster_path=src.poster_path,
                    backdrop_path=src.backdrop_path, vote_average=src.vote_average,
                    vote_count=rng.randint(50, 20000), popularity=rng.random() * 100,
                    pacing=src.pacing,
                    genres=list(src.genres), atmosphere_tags=list(src.atmosphere_tags),
                    feature_vector=MovieVector(
                        genre_vec=vec.genre_vec, atmosphere_vec=vec.atmosphere_vec,
                        visual_vec=[max(0.0, v + rng.uniform(-0.05, 0.05)) for v in vec.visual_vec],
                        era_scalar=vec.era_scalar, pacing_scalar=vec.pacing_scalar,
                    ),
                    color_palette=MovieColorPalette(
                        **{c: getattr(src.color_palette, c) for c in (
                            "warmth", "coolness", "avg_brightness", "avg_saturation", "contrast",
                            "colorfulness", "darkness_ratio", "vividness_ratio", "teal_ratio", "orange_ratio")}
                    ) if src.color_palette else None,
                ))
                # Plateformes des films synthétiques : même mécanisme que les vrais films.
                watch_providers_service._cache[str(mid)] = {"FR": [PLATFORMS[i % 3]]}
            db.commit()
        finally:
            db.close()

    add_synthetic_movies(args.movies)
    client = TestClient(main.app)
    ref_ids = [r[0] for r in SessionLocal().query(Movie.id).order_by(Movie.id).limit(3).all()]

    # Compte administrateur de la base temporaire (mot de passe inutilisable : seul le jeton sert).
    with SessionLocal() as session:
        admin = User(email="bench@example.com", hashed_password="!", role=ROLE_ADMIN)
        session.add(admin)
        session.commit()
        admin_headers = {"headers": {"Authorization": f"Bearer {create_user_token(admin)}"}}

    def median_ms(method: str, url: str, **kwargs) -> float:
        client.request(method, url, **kwargs)  # échauffement
        times = []
        for _ in range(args.repeat):
            start = time.perf_counter()
            response = client.request(method, url, **kwargs)
            times.append((time.perf_counter() - start) * 1000)
            assert response.status_code == 200, (url, response.status_code, response.text[:200])
        return statistics.median(times)

    scenarios = [
        ("GET /api/movies (page 1, 24 films)", "GET", "/api/movies?limit=24", {}),
        ("GET /api/movies (tri année, page 3)", "GET", "/api/movies?sort=year&skip=48&limit=24", {}),
        ("GET /api/movies?query=echo (sans accent)", "GET", "/api/movies?query=echo&limit=24", {}),
        ("GET /api/movies?genre=Drama", "GET", "/api/movies?genre=Drama&limit=24", {}),
        ("GET /api/movies?provider=Netflix", "GET", "/api/movies?provider=Netflix&limit=24", {}),
        ("GET /api/movies/count", "GET", "/api/movies/count", {}),
        ("GET /api/movies/count?genre=Drama", "GET", "/api/movies/count?genre=Drama", {}),
        ("POST /api/recommend (1 film, top 5)", "POST", "/api/recommend",
         {"json": {"movie_ids": ref_ids[:1], "top_n": 5}}),
        ("POST /api/recommend (3 films, top 5)", "POST", "/api/recommend",
         {"json": {"movie_ids": ref_ids, "top_n": 5}}),
        ("GET /api/admin/movies (250 fiches)", "GET", "/api/admin/movies?limit=250", admin_headers),
        ("GET /api/admin/movies?query=blade", "GET", "/api/admin/movies?query=blade", admin_headers),
    ]

    total = SessionLocal().query(Movie).count()
    print(f"Catalogue mesuré : {total} films ({args.repeat} appels par ligne, médiane en ms)\n")
    print(f"{'Appel':<46}{'Médiane (ms)':>14}")
    print("-" * 60)
    for label, method, url, kwargs in scenarios:
        print(f"{label:<46}{median_ms(method, url, **kwargs):>14.1f}")
finally:
    try:
        import database
        database.engine.dispose()
    except Exception:
        pass
    shutil.rmtree(TMP, ignore_errors=True)
