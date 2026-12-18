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
    Column, Integer, String, Float, Text, Boolean, ForeignKey, Table, JSON, DateTime, UniqueConstraint, event
)
from sqlalchemy.orm import relationship
from database import Base
from search_utils import normalize_text


# ── Rôles ──────────────────────────────────────────────────────────────────────

ROLE_USER = "USER"
ROLE_ADMIN = "ADMIN"
ROLES = (ROLE_USER, ROLE_ADMIN)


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
    __tablename__ = "movies"

    id = Column(Integer, primary_key=True, index=True)  # ID TMDb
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

    def __repr__(self) -> str:
        return f"<Movie(id={self.id}, title='{self.title}', year={self.year})>"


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

