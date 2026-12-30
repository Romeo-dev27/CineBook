"""
models.py — Modèles relationnels SQLAlchemy 2.0 pour CineBook

Schéma :
  - Movie (films avec métadonnées TMDb)
  - Genre (genres normalisés en relation Many-to-Many)
  - AtmosphereTag (les 20 tags d'ambiance en relation Many-to-Many)
  - MovieColorPalette (les 10 caractéristiques de palette visuelle en One-to-One)
  - MovieVector (les 5 sous-vecteurs précalculés normalisés en One-to-One)
"""

from datetime import datetime, timezone
from sqlalchemy import (
    Column, Integer, String, Float, Text, Boolean, ForeignKey, Table, JSON, DateTime, UniqueConstraint, Index, event
)
from sqlalchemy.orm import relationship
from database import Base
from search_utils import normalize_text


# ── Rôles ──────────────────────────────────────────────────────────────────────

ROLE_USER = "USER"
ROLE_ADMIN = "ADMIN"
ROLES = (ROLE_USER, ROLE_ADMIN)


# ── Types de contenu : films et séries partagent la table « movies » ───────────
#
# Les favoris, l'historique, les vecteurs de recommandation et les palettes pointent
# déjà vers movies.id. Garder une seule table évite de dupliquer toute cette mécanique.
# Les films gardent id = identifiant TMDb (rien ne change pour eux). Les identifiants
# TMDb des films et des séries se recoupent (« 1396 » existe dans les deux), donc une
# série reçoit l'identifiant interne TV_ID_OFFSET + son identifiant TMDb ; son vrai
# identifiant TMDb est conservé dans la colonne tmdb_id.
MEDIA_MOVIE = "movie"
MEDIA_TV = "tv"
MEDIA_TYPES = (MEDIA_MOVIE, MEDIA_TV)
TV_ID_OFFSET = 100_000_000


def internal_id(media_type: str, tmdb_id: int) -> int:
    """Identifiant interne (movies.id) d'un contenu TMDb."""
    return TV_ID_OFFSET + int(tmdb_id) if media_type == MEDIA_TV else int(tmdb_id)


# ── Tables d'association Many-to-Many ──────────────────────────────────────────

movie_genres = Table(
    "movie_genres",
    Base.metadata,
    Column("movie_id", Integer, ForeignKey("movies.id", ondelete="CASCADE"), primary_key=True),
    Column("genre_id", Integer, ForeignKey("genres.id", ondelete="CASCADE"), primary_key=True),
)

movie_atmosphere_tags = Table(
    "movie_atmosphere_tags",
    Base.metadata,
    Column("movie_id", Integer, ForeignKey("movies.id", ondelete="CASCADE"), primary_key=True),
    Column("tag_id", Integer, ForeignKey("atmosphere_tags.id", ondelete="CASCADE"), primary_key=True),
)


# ── Modèles principaux ─────────────────────────────────────────────────────────

class Genre(Base):
    __tablename__ = "genres"

    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(50), unique=True, nullable=False, index=True)

    movies = relationship("Movie", secondary=movie_genres, back_populates="genres")

    def __repr__(self) -> str:
        return f"<Genre(id={self.id}, name='{self.name}')>"


class AtmosphereTag(Base):
    __tablename__ = "atmosphere_tags"

    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(50), unique=True, nullable=False, index=True)

    movies = relationship("Movie", secondary=movie_atmosphere_tags, back_populates="atmosphere_tags")

    def __repr__(self) -> str:
        return f"<AtmosphereTag(id={self.id}, name='{self.name}')>"


class Movie(Base):
    """Un titre du catalogue : un film (media_type « movie ») ou une série (« tv »)."""

    __tablename__ = "movies"
    __table_args__ = (
        # Un même identifiant TMDb peut exister une fois comme film ET une fois comme série.
        Index("uq_movies_media_type_tmdb_id", "media_type", "tmdb_id", unique=True),
    )

    id = Column(Integer, primary_key=True, index=True)  # Film : ID TMDb. Série : TV_ID_OFFSET + ID TMDb.
    media_type = Column(String(10), nullable=False, default=MEDIA_MOVIE, server_default=MEDIA_MOVIE, index=True)
    tmdb_id = Column(Integer, nullable=True)  # Vrai identifiant TMDb (= id pour les films)
    title = Column(String(255), nullable=False, index=True)
    # Titre sans accents ni majuscules, tenu à jour automatiquement (voir plus bas) :
    # permet une recherche « amelie » -> « Amélie » faite par SQL et non en Python.
    title_search = Column(String(255), nullable=True)
    original_title = Column(String(255), nullable=True)
    year = Column(Integer, nullable=False, index=True)
    overview = Column(Text, nullable=True)
    poster_path = Column(String(255), nullable=True)
    backdrop_path = Column(String(255), nullable=True)
    vote_average = Column(Float, default=0.0, index=True)
    vote_count = Column(Integer, default=0, index=True)
    popularity = Column(Float, default=0.0, index=True)
    pacing = Column(Float, default=0.5)  # 0.0 (lent) à 1.0 (rapide)

    # Séries, et films importés depuis TMDb (NULL pour les films plus anciens : voir anime_affinity.py)
    original_language = Column(String(10), nullable=True)

    # Champs propres aux séries (NULL pour les films)
    first_air_date = Column(String(10), nullable=True)  # « AAAA-MM-JJ »
    number_of_seasons = Column(Integer, nullable=True)
    number_of_episodes = Column(Integer, nullable=True)
    status = Column(String(50), nullable=True)  # ex. « Returning Series », « Ended »
    seasons = Column(JSON, nullable=True)  # [{season_number, name, episode_count, air_date}]

    # Relations
    # order_by : sans tri explicite, SQLite renvoie les genres/tags par identifiant croissant
    # mais PostgreSQL dans un ordre quelconque. On fige l'ordre actuel pour que l'API affiche
    # exactement les mêmes listes avec les deux bases.
    genres = relationship(
        "Genre", secondary=movie_genres, back_populates="movies", lazy="joined", order_by="Genre.id"
    )
    atmosphere_tags = relationship(
        "AtmosphereTag", secondary=movie_atmosphere_tags, back_populates="movies", lazy="joined",
        order_by="AtmosphereTag.id",
    )
    
    color_palette = relationship(
        "MovieColorPalette",
        back_populates="movie",
        uselist=False,
        cascade="all, delete-orphan",
        lazy="joined"
    )
    feature_vector = relationship(
        "MovieVector",
        back_populates="movie",
        uselist=False,
        cascade="all, delete-orphan",
        lazy="joined"
    )

    def __init__(self, **kwargs):
        # Valeurs par défaut posées dès la création de l'objet (et non à l'enregistrement) :
        # un film créé sans media_type est un film, et tmdb_id suit son id.
        kwargs.setdefault("media_type", MEDIA_MOVIE)
        if kwargs.get("tmdb_id") is None and kwargs["media_type"] == MEDIA_MOVIE and kwargs.get("id") is not None:
            kwargs["tmdb_id"] = kwargs["id"]
        super().__init__(**kwargs)

    @property
    def is_series(self) -> bool:
        return self.media_type == MEDIA_TV

    def __repr__(self) -> str:
        return f"<Movie(id={self.id}, type={self.media_type}, title='{self.title}', year={self.year})>"


@event.listens_for(Movie.title, "set")
def _keep_title_search_in_sync(target, value, oldvalue, initiator):
    """À chaque changement de titre (import, seed, admin), recalcule le titre normalisé."""
    target.title_search = normalize_text(value) if value else None


class MovieColorPalette(Base):
    __tablename__ = "movie_color_palettes"

    id = Column(Integer, primary_key=True, autoincrement=True)
    movie_id = Column(Integer, ForeignKey("movies.id", ondelete="CASCADE"), unique=True, nullable=False)

    warmth = Column(Float, default=0.0)
    coolness = Column(Float, default=0.0)
    avg_brightness = Column(Float, default=0.0)
    avg_saturation = Column(Float, default=0.0)
    contrast = Column(Float, default=0.0)
    colorfulness = Column(Float, default=0.0)
    darkness_ratio = Column(Float, default=0.0)
    vividness_ratio = Column(Float, default=0.0)
    teal_ratio = Column(Float, default=0.0)
    orange_ratio = Column(Float, default=0.0)

    movie = relationship("Movie", back_populates="color_palette")

    def __repr__(self) -> str:
        return f"<MovieColorPalette(movie_id={self.movie_id}, warmth={self.warmth:.2f}, coolness={self.coolness:.2f})>"


class MovieVector(Base):
    __tablename__ = "movie_vectors"

    id = Column(Integer, primary_key=True, autoincrement=True)
    movie_id = Column(Integer, ForeignKey("movies.id", ondelete="CASCADE"), unique=True, nullable=False)

    genre_vec = Column(JSON, nullable=False)        # 19D
    atmosphere_vec = Column(JSON, nullable=False)   # 20D
    visual_vec = Column(JSON, nullable=False)       # 10D
    era_scalar = Column(Float, nullable=False)      # 1D
    pacing_scalar = Column(Float, nullable=False)   # 1D

    movie = relationship("Movie", back_populates="feature_vector")

    def __repr__(self) -> str:
        return f"<MovieVector(movie_id={self.movie_id})>"


# ── Jalon 5 : Comptes Utilisateurs & Watchlists ────────────────────────────────

class User(Base):
    __tablename__ = "users"

    id = Column(Integer, primary_key=True, autoincrement=True)
    email = Column(String(255), unique=True, nullable=False, index=True)
    hashed_password = Column(String(255), nullable=False)
    display_name = Column(String(100), nullable=True)
    avatar_url = Column(String(500), nullable=True)
    role = Column(String(20), nullable=False, default="USER", server_default="USER", index=True)
    is_active = Column(Boolean, nullable=False, default=True, server_default="1")
    token_version = Column(Integer, nullable=False, default=0, server_default="0")
    preferred_genres = Column(JSON, nullable=False, default=list)
    preferred_moods = Column(JSON, nullable=False, default=list)
    preferred_atmospheres = Column(JSON, nullable=False, default=list)
    created_at = Column(DateTime, default=lambda: datetime.now(timezone.utc))
    updated_at = Column(
        DateTime,
        default=lambda: datetime.now(timezone.utc),
        onupdate=lambda: datetime.now(timezone.utc),
    )

    # Relations
    watchlist_items = relationship(
        "WatchlistItem",
        back_populates="user",
        cascade="all, delete-orphan",
        order_by="desc(WatchlistItem.created_at)"
    )
    viewing_history = relationship(
        "ViewingHistoryItem",
        back_populates="user",
        cascade="all, delete-orphan",
        order_by="desc(ViewingHistoryItem.viewed_at)"
    )

    def __repr__(self) -> str:
        return f"<User(id={self.id}, email='{self.email}', role='{self.role}')>"


class WatchlistItem(Base):
    __tablename__ = "watchlist_items"
    __table_args__ = (
        UniqueConstraint("user_id", "movie_id", name="uq_user_movie_watchlist"),
    )

    id = Column(Integer, primary_key=True, autoincrement=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    movie_id = Column(Integer, ForeignKey("movies.id", ondelete="CASCADE"), nullable=False, index=True)

    status = Column(String(30), default="to_watch", nullable=False)  # "to_watch", "watched", "favorite"
    notes = Column(Text, nullable=True)
    created_at = Column(DateTime, default=lambda: datetime.now(timezone.utc))

    # Relations
    user = relationship("User", back_populates="watchlist_items")
    movie = relationship("Movie", lazy="joined")

    def __repr__(self) -> str:
        return f"<WatchlistItem(id={self.id}, user_id={self.user_id}, movie_id={self.movie_id}, status='{self.status}')>"


class ViewingHistoryItem(Base):
    __tablename__ = "viewing_history"
    __table_args__ = (
        UniqueConstraint("user_id", "movie_id", name="uq_user_movie_history"),
    )

    id = Column(Integer, primary_key=True, autoincrement=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    movie_id = Column(Integer, ForeignKey("movies.id", ondelete="CASCADE"), nullable=False, index=True)
    viewed_at = Column(DateTime, nullable=False, default=lambda: datetime.now(timezone.utc), index=True)

    # Relations
    user = relationship("User", back_populates="viewing_history")
    movie = relationship("Movie", lazy="joined")

    def __repr__(self) -> str:
        return f"<ViewingHistoryItem(id={self.id}, user_id={self.user_id}, movie_id={self.movie_id})>"



# ── Suivi des importations en masse (films et séries) ─────────────────────────

IMPORT_RUNNING = "running"
IMPORT_COMPLETED = "completed"
IMPORT_FAILED = "failed"
IMPORT_INTERRUPTED = "interrupted"


class CatalogImportJob(Base):
    """Progression d'une importation en masse, lisible par tous les workers du serveur.

    Stockée en base (et non en mémoire) car uvicorn lance plusieurs processus : celui qui
    répond à « où en est l'import ? » n'est pas forcément celui qui l'exécute.
    """

    __tablename__ = "catalog_import_jobs"

    id = Column(Integer, primary_key=True, autoincrement=True)
    media_type = Column(String(10), nullable=False, default=MEDIA_TV)
    status = Column(String(20), nullable=False, default=IMPORT_RUNNING, index=True)
    target = Column(Integer, nullable=False)           # nombre de titres de ce type visé au total
    quantity = Column(Integer, nullable=True)          # nouveaux titres demandés (NULL : import « jusqu'à target »)
    candidates = Column(Integer, nullable=False, default=0)  # titres examinés sur TMDb
    imported = Column(Integer, nullable=False, default=0)    # nouveaux titres ajoutés
    skipped = Column(Integer, nullable=False, default=0)     # déjà présents dans le catalogue
    failed = Column(Integer, nullable=False, default=0)      # erreurs TMDb ou données inutilisables
    message = Column(String(500), nullable=True)
    created_at = Column(DateTime, nullable=False, default=lambda: datetime.now(timezone.utc))
    updated_at = Column(DateTime, nullable=False, default=lambda: datetime.now(timezone.utc))
    finished_at = Column(DateTime, nullable=True)
