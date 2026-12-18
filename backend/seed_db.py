"""
seed_db.py — Jalon 2 : Peuplement de la base de données (SQLite ou PostgreSQL)

Lit feature_matrix.json et color_features.json pour insérer
tous les films du catalogue (1 000) avec leurs genres, tags, palettes et vecteurs
dans la base désignée par DATABASE_URL (SQLite locale cinebook.db par défaut).

Usage :
  python seed_db.py  (depuis le dossier backend)
  ou : python -m backend.seed_db
"""

import io
import json
import sys
from pathlib import Path

# Fix encodage Windows
if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")

_backend_dir = str(Path(__file__).resolve().parent)
if _backend_dir not in sys.path:
    sys.path.insert(0, _backend_dir)

from database import engine, SessionLocal, Base, startup_lock
from migrations import run_safe_migrations
from models import Movie, Genre, AtmosphereTag, MovieColorPalette, MovieVector

ROOT_DIR = Path(__file__).resolve().parent.parent
DATA_DIR = ROOT_DIR / "data_pipeline" / "data"
MATRIX_FILE = DATA_DIR / "feature_matrix.json"
COLOR_FILE  = DATA_DIR / "color_features.json"

COLOR_PALETTE_ATTRIBUTES = (
    "warmth",
    "coolness",
    "avg_brightness",
    "avg_saturation",
    "contrast",
    "colorfulness",
    "darkness_ratio",
    "vividness_ratio",
    "teal_ratio",
    "orange_ratio",
)


def _copy_color_palette_attributes(target, source) -> None:
    """Copie les attributs de palette sans imbriquer la logique de mise à jour."""
    for attribute in COLOR_PALETTE_ATTRIBUTES:
        setattr(target, attribute, getattr(source, attribute))


def init_db():
    """Crée les tables et applique les migrations sûres dans la base."""
    print("🔨 Création/migration des tables...")
    run_safe_migrations(engine)


def _resolve_genres(db, names, genre_cache):
    """Retourne les objets Genre pour une liste de noms, en créant les manquants."""
    resolved = []
    for name in names:
        if name not in genre_cache:
            new_genre = Genre(name=name)
            db.add(new_genre)
            db.flush()
            genre_cache[name] = new_genre
        resolved.append(genre_cache[name])
    return resolved


def _resolve_tags(db, names, tag_cache):
    """Retourne les objets AtmosphereTag pour une liste de noms, en créant les manquants."""
    resolved = []
    for name in names:
        if name not in tag_cache:
            new_tag = AtmosphereTag(name=name)
            db.add(new_tag)
            db.flush()
            tag_cache[name] = new_tag
        resolved.append(tag_cache[name])
    return resolved


def _build_color_palette(col_info):
    """Construit la palette HSV (10 features) d'un film à partir des données extraites."""
    return MovieColorPalette(
        warmth=float(col_info.get("warmth", 0.0)),
        coolness=float(col_info.get("coolness", 0.0)),
        avg_brightness=float(col_info.get("avg_brightness", 0.0)),
        avg_saturation=float(col_info.get("avg_saturation", 0.0)),
        contrast=float(col_info.get("contrast", 0.0)),
        colorfulness=float(col_info.get("colorfulness", 0.0)),
        darkness_ratio=float(col_info.get("darkness_ratio", 0.0)),
        vividness_ratio=float(col_info.get("vividness_ratio", 0.0)),
        teal_ratio=float(col_info.get("teal_ratio", 0.0)),
        orange_ratio=float(col_info.get("orange_ratio", 0.0)),
    )


def _build_feature_vector(vecs):
    """Construit le vecteur de features précalculé d'un film."""
    return MovieVector(
        genre_vec=vecs["genre"],
        atmosphere_vec=vecs["atmosphere"],
        visual_vec=vecs["visual"],
        era_scalar=float(vecs["era"][0]),
        pacing_scalar=float(vecs["pacing"][0]),
    )


def _update_existing_movie(existing, data, movie_genres, movie_tags, palette_obj, vector_obj):
    """Met à jour de façon idempotente un film déjà présent en base."""
    existing.title = data["title"]
    existing.original_title = data.get("original_title", "")
    existing.year = data["year"]
    existing.overview = data.get("overview", "")
    existing.poster_path = data.get("poster_path", "")
    existing.backdrop_path = data.get("backdrop_path", "")
    existing.vote_average = data.get("vote_average", 0.0)
    existing.vote_count = data.get("vote_count", 0)
    existing.popularity = data.get("popularity", 0.0)
    existing.pacing = data.get("pacing", 0.5)
    existing.genres = movie_genres
    existing.atmosphere_tags = movie_tags

    if existing.color_palette:
        _copy_color_palette_attributes(existing.color_palette, palette_obj)
    else:
        existing.color_palette = palette_obj

    if existing.feature_vector:
        existing.feature_vector.genre_vec = vector_obj.genre_vec
        existing.feature_vector.atmosphere_vec = vector_obj.atmosphere_vec
        existing.feature_vector.visual_vec = vector_obj.visual_vec
        existing.feature_vector.era_scalar = vector_obj.era_scalar
        existing.feature_vector.pacing_scalar = vector_obj.pacing_scalar
    else:
        existing.feature_vector = vector_obj


def _insert_new_movie(db, tmdb_id, data, movie_genres, movie_tags, palette_obj, vector_obj):
    """Insère un nouveau film en base."""
    db.add(
        Movie(
            id=tmdb_id,
            title=data["title"],
            original_title=data.get("original_title", ""),
            year=data["year"],
            overview=data.get("overview", ""),
            poster_path=data.get("poster_path", ""),
            backdrop_path=data.get("backdrop_path", ""),
            vote_average=data.get("vote_average", 0.0),
            vote_count=data.get("vote_count", 0),
            popularity=data.get("popularity", 0.0),
            pacing=data.get("pacing", 0.5),
            genres=movie_genres,
            atmosphere_tags=movie_tags,
            color_palette=palette_obj,
            feature_vector=vector_obj,
        )
    )


def _print_seed_summary(db, inserted_count, updated_count):
    """Affiche le bilan du peuplement."""
    total_movies = db.query(Movie).count()
    total_genres = db.query(Genre).count()
    total_tags = db.query(AtmosphereTag).count()

    print("✅ Succès du peuplement :")
    print(f"   • Films dans la base  : {total_movies} (nouveaux: {inserted_count}, maj: {updated_count})")
    print(f"   • Genres uniques      : {total_genres}")
    print(f"   • Tags d'atmosphère   : {total_tags}")
    print(f"{'═' * 62}\n")


def _print_seed_header(movies_count):
    """Affiche l'en-tête du peuplement."""
    print(f"\n{'═' * 62}")
    print("  🎬 CineBook — Peuplement du catalogue (Jalon 2)")
    print(f"  Base utilisée   : {engine.dialect.name}")
    print(f"  Films à insérer : {movies_count}")
    print(f"{'═' * 62}\n")


def seed_database():
    """Peuple la base ; verrou de démarrage pour que deux processus ne le fassent pas ensemble."""
    with startup_lock():
        _seed_database()


def _seed_database():
    if not MATRIX_FILE.exists():
        print(f"❌ Fichier introuvable : {MATRIX_FILE}")
        print("Exécute d'abord le pipeline du Jalon 1 : python -m data_pipeline.build_vectors")
        sys.exit(1)

    movies_data = json.loads(MATRIX_FILE.read_text(encoding="utf-8"))
    color_data = json.loads(COLOR_FILE.read_text(encoding="utf-8")) if COLOR_FILE.exists() else {}

    db = SessionLocal()
    try:
        _print_seed_header(len(movies_data))

        genre_cache = {g.name: g for g in db.query(Genre).all()}
        tag_cache = {t.name: t for t in db.query(AtmosphereTag).all()}

        inserted_count = 0
        updated_count = 0

        for mid_str, data in movies_data.items():
            tmdb_id = data["id"]
            existing = db.query(Movie).filter(Movie.id == tmdb_id).first()

            movie_genres = _resolve_genres(db, data.get("genres", []), genre_cache)
            movie_tags = _resolve_tags(db, data.get("atmosphere_tags", []), tag_cache)
            palette_obj = _build_color_palette(color_data.get(mid_str, {}))
            vector_obj = _build_feature_vector(data["vectors"])

            if existing:
                _update_existing_movie(existing, data, movie_genres, movie_tags, palette_obj, vector_obj)
                updated_count += 1
            else:
                _insert_new_movie(db, tmdb_id, data, movie_genres, movie_tags, palette_obj, vector_obj)
                inserted_count += 1

        db.commit()
        _print_seed_summary(db, inserted_count, updated_count)

    except Exception as e:
        db.rollback()
        print(f"❌ Erreur lors du peuplement : {e}")
        raise
    finally:
        db.close()


def _catalog_size() -> int:
    """Nombre de films du catalogue livré avec l'application (0 si le fichier est illisible)."""
    try:
        return len(json.loads(MATRIX_FILE.read_text(encoding="utf-8")))
    except (OSError, ValueError):
        return 0


def seed_if_empty():
    """Peuple la base si elle est vide OU s'il lui manque des films du catalogue livré.

    Appelé une fois au démarrage du service (start.sh), avant les workers uvicorn :
    sur Render free, le filesystem est éphémère et la base peut revenir vide après
    une mise en veille ou un redéploiement dont le build n'a pas lancé le seed.

    Une base ancienne (142 films) est complétée jusqu'à 1 000 films : le peuplement
    ne fait que des ajouts et des mises à jour, il ne supprime jamais de film ni de
    donnée utilisateur (comptes, favoris, listes de visionnage).
    """
    # Verrou pris pour toute la décision : le 2e worker attend, puis voit la base déjà
    # peuplée par le 1er et n'insère rien (pas de doublon, pas d'erreur d'unicité).
    with startup_lock():
        init_db()
        db = SessionLocal()
        try:
            count = db.query(Movie).count()
        finally:
            db.close()

        expected = _catalog_size()
        if count == 0:
            print("🌱 Base vide au démarrage : peuplement automatique...")
            seed_database()
        elif count < expected:
            print(f"🌱 Base incomplète ({count}/{expected} films) : mise à jour du catalogue...")
            seed_database()
        else:
            print(f"🎬 Base déjà peuplée : {count} films, seed ignoré.")


if __name__ == "__main__":
    init_db()
    seed_database()
