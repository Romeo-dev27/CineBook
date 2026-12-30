"""
schemas.py — Schémas Pydantic pour la validation et la sérialisation des API REST FastAPI

Définit les formats d'entrée et de sortie pour les films, les filtres,
les palettes de couleurs et le moteur de recommandation.
"""

from typing import Annotated, List, Dict, Literal, Optional
from datetime import datetime
from pydantic import BaseModel, Field, ConfigDict, field_validator, model_validator

# Politique de mot de passe (NIST SP 800-63B : longueur, sans règle de composition forcée)
PASSWORD_MIN_LENGTH = 8
PASSWORD_MAX_LENGTH = 128

# Bornes des champs libres enregistrés en base (évite de saturer SQLite avec un seul compte)
EMAIL_MAX_LENGTH = 254
NOTES_MAX_LENGTH = 2000
WatchlistStatus = Literal["to_watch", "watched", "favorite"]
PreferenceLabel = Annotated[str, Field(max_length=100)]
MediaType = Literal["movie", "tv"]
MediaFilter = Literal["movie", "tv", "all"]




# ── Genres et Tags ─────────────────────────────────────────────────────────────

class GenreOut(BaseModel):
    id: int
    name: str

    model_config = ConfigDict(from_attributes=True)


class AtmosphereTagOut(BaseModel):
    id: int
    name: str

    model_config = ConfigDict(from_attributes=True)


# ── Palette Colorimétrique ─────────────────────────────────────────────────────

class ColorPaletteOut(BaseModel):
    warmth: float
    coolness: float
    avg_brightness: float
    avg_saturation: float
    contrast: float
    colorfulness: float
    darkness_ratio: float
    vividness_ratio: float
    teal_ratio: float
    orange_ratio: float

    model_config = ConfigDict(from_attributes=True)


# ── Plateformes de Streaming (Watch Providers) ─────────────────────────────────

class WatchProviderOut(BaseModel):
    id: int = Field(description="ID TMDb de la plateforme de streaming")
    name: str = Field(description="Nom de la plateforme (ex: Netflix, Amazon Prime Video, Disney+)")
    logo_path: Optional[str] = Field(default=None, description="Chemin d'icône/logo TMDb")
    access: Optional[str] = Field(
        default=None,
        description="Type d'offre : abonnement, gratuit, gratuit avec pub, location ou achat (absent : abonnement)",
    )
    url: Optional[str] = Field(
        default=None,
        description="Lien direct https vers la fiche du titre chez la plateforme, uniquement s'il est fourni par les données "
        "(TMDb n'en fournit pas aujourd'hui : absent dans ce cas)",
    )

    model_config = ConfigDict(from_attributes=True)


# ── Films ──────────────────────────────────────────────────────────────────────

class MovieBriefOut(BaseModel):
    id: int
    media_type: MediaType = Field(default="movie", description="« movie » (film) ou « tv » (série)")
    tmdb_id: Optional[int] = Field(default=None, description="Identifiant TMDb réel (l'id interne d'une série est décalé)")
    title: str
    year: int
    poster_path: Optional[str] = None
    backdrop_path: Optional[str] = None
    vote_average: float
    vote_count: int
    pacing: float
    genres: List[str] = Field(default_factory=list)
    atmosphere_tags: List[str] = Field(default_factory=list)
    streaming_providers: List[WatchProviderOut] = Field(default_factory=list)
    streaming_by_country: Dict[str, List[WatchProviderOut]] = Field(
        default_factory=dict,
        description="Plateformes par pays pris en charge (DZ, FR) : l'application choisit le pays sans nouvel appel",
    )

    model_config = ConfigDict(from_attributes=True)


class ExternalLinksOut(BaseModel):
    imdb_id: Optional[str] = Field(default=None, description="Identifiant IMDb exact (ex. tt0133093), absent si inconnu")
    imdb_url: Optional[str] = Field(default=None, description="Lien vers la fiche IMDb exacte du titre, absent si inconnu")


class MovieCountOut(BaseModel):
    total: int = Field(description="Nombre total de films dans le catalogue")
    filtered: int = Field(description="Nombre de films correspondant aux filtres appliqués")


class SeasonOut(BaseModel):
    season_number: int
    name: str
    episode_count: int = 0
    air_date: Optional[str] = None


class MovieDetailOut(MovieBriefOut):
    original_title: Optional[str] = None
    overview: Optional[str] = None
    popularity: float
    color_palette: Optional[ColorPaletteOut] = None
    # Séries uniquement (None pour un film)
    original_language: Optional[str] = None
    first_air_date: Optional[str] = None
    number_of_seasons: Optional[int] = None
    number_of_episodes: Optional[int] = None
    status: Optional[str] = None
    seasons: List[SeasonOut] = Field(default_factory=list)

    model_config = ConfigDict(from_attributes=True)


# ── Requête & Réponse de Recommandation ────────────────────────────────────────

class RecommendationWeights(BaseModel):
    atmosphere: float = Field(default=1.5, ge=0.0, le=5.0, description="Poids de l'ambiance et des émotions")
    visual: float = Field(default=1.2, ge=0.0, le=5.0, description="Poids de l'esthétique et de la palette")
    genre: float = Field(default=1.0, ge=0.0, le=5.0, description="Poids des genres cinématographiques")
    era: float = Field(default=0.5, ge=0.0, le=5.0, description="Poids de la proximité temporelle")
    pacing: float = Field(default=0.8, ge=0.0, le=5.0, description="Poids de la cadence/rythme")


class RecommendRequest(BaseModel):
    movie_id: Optional[int] = Field(default=None, description="ID TMDb d'un film de référence unique (legacy)")
    movie_ids: Optional[List[int]] = Field(default=None, description="Liste d'IDs TMDb des films de référence (multi-seeds)")
    top_n: int = Field(default=5, ge=1, le=20, description="Nombre de recommandations souhaitées")
    weights: Optional[RecommendationWeights] = Field(default_factory=RecommendationWeights)
    discovery_slider: float = Field(default=0.3, ge=0.0, le=1.0, description="0.0: blockbusters tolérés, 1.0: boost maximal aux pépites méconnues")
    provider: Optional[str] = Field(default=None, description="Filtre optionnel par plateforme de streaming (ex: Netflix, Amazon Prime Video, Apple TV)")
    exclude_ids: Optional[List[int]] = Field(default=None, description="IDs supplémentaires à exclure des recommandations (ex: films déjà dans la Watchlist)")
    media_type: Optional[MediaFilter] = Field(default=None, description="Restreint les suggestions aux films (« movie »), aux séries (« tv ») ; absent ou « all » : les deux")
    from_watchlist: bool = Field(default=False, description="Les titres de référence sont la liste de l'utilisateur : la part d'anime suit sa composition")

    def get_movie_ids(self) -> List[int]:
        if self.movie_ids and len(self.movie_ids) > 0:
            return list(dict.fromkeys(self.movie_ids))
        if self.movie_id is not None:
            return [self.movie_id]
        return []

    @model_validator(mode="after")
    def validate_reference_seeds(self):
        ids = self.get_movie_ids()
        if not ids:
            raise ValueError("Au moins un film de référence doit être spécifié (movie_id ou movie_ids).")
        return self


class RecommendationItem(BaseModel):
    id: int
    media_type: MediaType = "movie"
    title: str
    year: int
    poster_path: Optional[str] = None
    backdrop_path: Optional[str] = None
    vote_average: float
    vote_count: int
    genres: List[str]
    atmosphere_tags: List[str]
    pacing: float
    score: float
    base_similarity: float
    discovery_factor: float
    sub_scores: Dict[str, float]
    explanation: str
    streaming_providers: List[WatchProviderOut] = Field(default_factory=list)
    streaming_by_country: Dict[str, List[WatchProviderOut]] = Field(default_factory=dict)


class RecommendResponse(BaseModel):
    reference_movie: MovieBriefOut
    reference_movies: List[MovieBriefOut] = Field(default_factory=list)
    recommendations: List[RecommendationItem]


# ── Jalon 5 : Authentification & Watchlist ────────────────────────────────────

class UserRegister(BaseModel):
    email: str = Field(max_length=EMAIL_MAX_LENGTH, description="Adresse email de l'utilisateur")
    password: str = Field(min_length=PASSWORD_MIN_LENGTH, max_length=PASSWORD_MAX_LENGTH, description="Mot de passe (8 à 128 caractères)")
    display_name: Optional[str] = Field(default=None, max_length=100, description="Nom d'affichage optionnel")

    model_config = ConfigDict(extra="ignore")

    @field_validator("email")
    @classmethod
    def validate_email(cls, v: str) -> str:
        clean = v.strip().lower()
        if "@" not in clean or "." not in clean.split("@")[-1]:
            raise ValueError("Format d'adresse email invalide.")
        return clean

    @field_validator("display_name")
    @classmethod
    def validate_display_name(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        return cleaned if cleaned else None


class UserLogin(BaseModel):
    email: str = Field(description="Adresse email")
    password: str = Field(description="Mot de passe")


class UserOut(BaseModel):
    id: int
    email: str
    display_name: Optional[str] = None
    avatar_url: Optional[str] = None
    role: str = "USER"
    is_active: bool = True
    preferred_genres: List[str] = Field(default_factory=list)
    preferred_moods: List[str] = Field(default_factory=list)
    preferred_atmospheres: List[str] = Field(default_factory=list)
    created_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)


class UserProfileOut(UserOut):
    watchlist_count: int = 0
    history_count: int = 0


class UserProfileUpdate(BaseModel):
    display_name: Optional[str] = Field(default=None, max_length=100)
    avatar_url: Optional[str] = Field(default=None, max_length=500)

    @field_validator("display_name")
    @classmethod
    def clean_display_name(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        return cleaned if cleaned else None

    @field_validator("avatar_url")
    @classmethod
    def clean_avatar_url(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            return None
        if cleaned.startswith("avatar:") or cleaned.startswith("https://") or cleaned.startswith("http://"):
            return cleaned
        raise ValueError("L'avatar doit être un identifiant d'avatar prédéfini ou une URL http(s) valide.")


class UserPreferencesUpdate(BaseModel):
    preferred_genres: List[PreferenceLabel] = Field(default_factory=list)
    preferred_moods: List[PreferenceLabel] = Field(default_factory=list)
    preferred_atmospheres: List[PreferenceLabel] = Field(default_factory=list)


class ChangePasswordRequest(BaseModel):
    current_password: str = Field(min_length=1)
    new_password: str = Field(min_length=PASSWORD_MIN_LENGTH, max_length=PASSWORD_MAX_LENGTH)


class DeleteAccountRequest(BaseModel):
    password: str = Field(min_length=1)


class ViewingHistoryItemOut(BaseModel):
    id: int
    movie_id: int
    viewed_at: datetime
    movie: MovieBriefOut

    model_config = ConfigDict(from_attributes=True)


class MediaBreakdownOut(BaseModel):
    """Répartition exacte entre films et séries."""
    movies: int = 0
    series: int = 0


class ProfileGenreOut(BaseModel):
    name: str
    count: int = Field(description="Nombre de favoris qui portent ce genre")
    percent: float = Field(description="Part des favoris qui portent ce genre (0-100). Un titre peut avoir plusieurs genres.")


class CinemaProfileOut(BaseModel):
    """Statistiques personnelles calculées à partir des favoris, de la watchlist et de l'historique."""
    watchlist_total: int = 0
    library: MediaBreakdownOut = Field(default_factory=MediaBreakdownOut, description="Films / séries de toute la bibliothèque")
    favorites: MediaBreakdownOut = Field(default_factory=MediaBreakdownOut)
    watched: MediaBreakdownOut = Field(default_factory=MediaBreakdownOut)
    to_watch: MediaBreakdownOut = Field(default_factory=MediaBreakdownOut)
    history: MediaBreakdownOut = Field(default_factory=MediaBreakdownOut, description="Fiches consultées (films / séries)")
    favorite_genres: List[ProfileGenreOut] = Field(default_factory=list)
    favorites_preview: List[MovieBriefOut] = Field(default_factory=list)
    recent_history: List[ViewingHistoryItemOut] = Field(default_factory=list)


class PreferenceRecommendationsOut(BaseModel):
    has_preferences: bool
    recommendations: List[RecommendationItem] = Field(default_factory=list)


class TokenOut(BaseModel):
    access_token: str
    token_type: str = "bearer"
    user: UserOut


class WatchlistAddRequest(BaseModel):
    movie_id: int = Field(description="ID TMDb du film à ajouter")
    status: WatchlistStatus = Field(default="to_watch", description="Statut : 'to_watch', 'watched', ou 'favorite'")
    notes: Optional[str] = Field(default=None, max_length=NOTES_MAX_LENGTH, description="Notes personnelles facultatives")


class WatchlistUpdateRequest(BaseModel):
    status: Optional[WatchlistStatus] = Field(default=None, description="Nouveau statut : 'to_watch', 'watched', 'favorite'")
    notes: Optional[str] = Field(default=None, max_length=NOTES_MAX_LENGTH, description="Notes personnelles")


class WatchlistItemOut(BaseModel):
    id: int
    movie_id: int
    status: str
    notes: Optional[str] = None
    created_at: Optional[datetime] = None
    movie: MovieBriefOut

    model_config = ConfigDict(from_attributes=True)


# ── Administration (RBAC ADMIN) ───────────────────────────────────────────────

class AdminUserOut(BaseModel):
    id: int
    email: str
    display_name: Optional[str] = None
    avatar_url: Optional[str] = None
    role: str
    is_active: bool
    created_at: Optional[datetime] = None
    watchlist_count: int = 0

    model_config = ConfigDict(from_attributes=True)


class AdminUserStatusUpdate(BaseModel):
    is_active: bool


class AdminUserRoleUpdate(BaseModel):
    role: str

    @field_validator("role")
    @classmethod
    def validate_role(cls, v: str) -> str:
        upper = v.strip().upper()
        if upper not in ("USER", "ADMIN"):
            raise ValueError("Rôle invalide. Valeurs autorisées : USER, ADMIN.")
        return upper


class GenreCountOut(BaseModel):
    name: str
    count: int


class AdminOverviewOut(BaseModel):
    total_users: int
    active_users: int
    admin_count: int
    total_movies: int
    total_series: int = 0
    total_watchlist_items: int
    total_history_items: int
    avg_movie_rating: float
    recent_users: List[AdminUserOut] = Field(default_factory=list)
    top_genres: List[GenreCountOut] = Field(default_factory=list)
    top_atmosphere_tags: List[GenreCountOut] = Field(default_factory=list)


class StatsUsersOut(BaseModel):
    total: int = 0
    active: int = 0
    inactive: int = 0
    users: int = Field(default=0, description="Comptes de rôle USER")
    admins: int = Field(default=0, description="Comptes de rôle ADMIN")


class StatsCatalogOut(BaseModel):
    movies: int = 0
    series: int = 0
    total: int = 0


class StatsEngagementOut(BaseModel):
    watchlist_total: int = 0
    favorites: int = 0
    watched: int = 0
    to_watch: int = 0
    history_total: int = Field(default=0, description="Fiches consultées (une ligne par utilisateur et par titre)")


class DailyCountOut(BaseModel):
    date: str = Field(description="Jour au format AAAA-MM-JJ (UTC)")
    count: int = 0


class RankedTitleOut(BaseModel):
    movie_id: int
    title: str
    media_type: str = "movie"
    year: Optional[int] = None
    count: int


class AdminStatisticsOut(BaseModel):
    """Statistiques administrateur : uniquement des valeurs mesurées en base."""
    generated_at: datetime
    users: StatsUsersOut
    catalog: StatsCatalogOut
    engagement: StatsEngagementOut
    signups_by_day: List[DailyCountOut] = Field(default_factory=list)
    signups_last_7_days: int = 0
    signups_last_30_days: int = 0
    views_by_day: List[DailyCountOut] = Field(
        default_factory=list,
        description="Fiches dont la dernière consultation (par utilisateur et titre) date de ce jour",
    )
    watchlist_adds_by_day: List[DailyCountOut] = Field(default_factory=list)
    most_consulted: List[RankedTitleOut] = Field(default_factory=list)
    most_favorited: List[RankedTitleOut] = Field(default_factory=list)


class TmdbSearchResultOut(BaseModel):
    tmdb_id: int
    title: str
    original_title: Optional[str] = None
    year: int
    overview: Optional[str] = None
    poster_path: Optional[str] = None
    backdrop_path: Optional[str] = None
    vote_average: float = 0.0
    vote_count: int = 0
    already_in_catalog: bool = False


class AdminTmdbImportRequest(BaseModel):
    tmdb_id: int = Field(ge=1)
    media_type: MediaType = "movie"
    atmosphere_tags: Optional[List[str]] = None
    pacing: Optional[float] = Field(default=None, ge=0.0, le=1.0)


class AdminMovieUpdateRequest(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=255)
    original_title: Optional[str] = Field(default=None, max_length=255)
    year: Optional[int] = Field(default=None, ge=1888, le=2100)
    overview: Optional[str] = None
    vote_average: Optional[float] = Field(default=None, ge=0.0, le=10.0)
    pacing: Optional[float] = Field(default=None, ge=0.0, le=1.0)
    genres: Optional[List[str]] = None
    atmosphere_tags: Optional[List[str]] = None



class SeriesImportRequest(BaseModel):
    target: int = Field(default=1000, ge=1, le=2000, description="Nombre total de séries visé dans le catalogue")
    with_palette: bool = Field(default=True, description="Analyser les couleurs des images (plus lent)")


# Par opération, pas au total : on relance ensuite. Même valeur dans catalog_import_panel.dart.
MAX_IMPORT_QUANTITY = 500


class CatalogImportRequest(BaseModel):
    """Ajout d'une quantité de nouveaux titres. Bornes vérifiées ici, donc côté serveur."""
    media_type: MediaType
    quantity: int = Field(strict=True, ge=1, le=MAX_IMPORT_QUANTITY, description="Nouveaux titres à ajouter par opération")
    with_palette: bool = Field(default=True, description="Analyser les couleurs des images (plus lent)")


class ImportJobOut(BaseModel):
    id: int
    media_type: str
    status: str = Field(description="running, completed, failed ou interrupted")
    target: int
    quantity: Optional[int] = Field(default=None, description="Nouveaux titres demandés (null : ancien import « jusqu'à target »)")
    candidates: int
    imported: int
    skipped: int
    failed: int
    message: Optional[str] = None
    in_catalog: int = Field(default=0, description="Titres de ce type actuellement dans le catalogue")
    series_in_catalog: int = Field(default=0, description="Séries actuellement dans le catalogue")
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None
    finished_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)
