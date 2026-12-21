"""
admin_statistics.py — Statistiques du tableau de bord administrateur.

Tout est calculé par des agrégations SQL (GROUP BY / COUNT) sur les tables existantes : aucune
table ni migration en plus, et un nombre de requêtes constant quel que soit le volume de données.
Seules les choses réellement mesurées par CineBook sont exposées : l'application n'enregistre ni
connexions ni visionnages, donc aucune statistique de ce genre n'est fournie.
"""

from datetime import date, datetime, timedelta, timezone
from typing import Dict, List

from sqlalchemy import func
from sqlalchemy.orm import Session

from models import (
    MEDIA_MOVIE,
    MEDIA_TV,
    ROLE_ADMIN,
    ROLE_USER,
    Movie,
    User,
    ViewingHistoryItem,
    WatchlistItem,
)
from schemas import (
    AdminStatisticsOut,
    DailyCountOut,
    RankedTitleOut,
    StatsCatalogOut,
    StatsEngagementOut,
    StatsUsersOut,
)

SIGNUP_WINDOW_DAYS = 30
ACTIVITY_WINDOW_DAYS = 14
TOP_TITLES = 5


def _day_key(value) -> str:
    """SQLite renvoie « 2026-01-31 », PostgreSQL un objet date : on normalise en texte ISO."""
    return value.isoformat() if isinstance(value, date) else str(value)[:10]


def _daily_series(db: Session, column, days: int, today: date, *extra_filters) -> List[DailyCountOut]:
    """Nombre de lignes par jour sur les `days` derniers jours (jours sans donnée = 0)."""
    first = today - timedelta(days=days - 1)
    day = func.date(column)
    rows = (
        db.query(day, func.count())
        .filter(column >= datetime(first.year, first.month, first.day), *extra_filters)
        .group_by(day)
        .all()
    )
    counts: Dict[str, int] = {_day_key(d): int(c) for d, c in rows if d is not None}
    return [
        DailyCountOut(date=(first + timedelta(days=i)).isoformat(), count=counts.get((first + timedelta(days=i)).isoformat(), 0))
        for i in range(days)
    ]


def _top_titles(db: Session, counted_column, extra_filters=()) -> List[RankedTitleOut]:
    count = func.count()
    rows = (
        db.query(Movie.id, Movie.title, Movie.media_type, Movie.year, count)
        .select_from(counted_column.class_)
        .join(Movie, Movie.id == counted_column)
        .filter(*extra_filters)
        .group_by(Movie.id, Movie.title, Movie.media_type, Movie.year)
        .order_by(count.desc(), Movie.title.asc())
        .limit(TOP_TITLES)
        .all()
    )
    return [
        RankedTitleOut(movie_id=i, title=t, media_type=m or MEDIA_MOVIE, year=y, count=int(c))
        for i, t, m, y, c in rows
    ]


def compute_admin_statistics(db: Session) -> AdminStatisticsOut:
    now = datetime.now(timezone.utc)
    today = now.date()

    # Utilisateurs : un seul GROUP BY (rôle, actif).
    users = StatsUsersOut()
    for role, active, count in db.query(User.role, User.is_active, func.count(User.id)).group_by(User.role, User.is_active):
        users.total += count
        if active:
            users.active += count
        else:
            users.inactive += count
        if (role or ROLE_USER).upper() == ROLE_ADMIN:
            users.admins += count
        else:
            users.users += count

    # Catalogue : un seul GROUP BY (type de contenu).
    catalog = StatsCatalogOut()
    for media_type, count in db.query(Movie.media_type, func.count(Movie.id)).group_by(Movie.media_type):
        if media_type == MEDIA_TV:
            catalog.series += count
        else:
            catalog.movies += count
    catalog.total = catalog.movies + catalog.series

    # Watchlist : un seul GROUP BY (statut).
    engagement = StatsEngagementOut()
    by_status = dict(db.query(WatchlistItem.status, func.count(WatchlistItem.id)).group_by(WatchlistItem.status).all())
    engagement.favorites = int(by_status.get("favorite", 0))
    engagement.watched = int(by_status.get("watched", 0))
    engagement.to_watch = int(by_status.get("to_watch", 0))
    engagement.watchlist_total = sum(int(v) for v in by_status.values())
    engagement.history_total = db.query(func.count(ViewingHistoryItem.id)).scalar() or 0

    signups = _daily_series(db, User.created_at, SIGNUP_WINDOW_DAYS, today)

    return AdminStatisticsOut(
        generated_at=now,
        users=users,
        catalog=catalog,
        engagement=engagement,
        signups_by_day=signups,
        signups_last_7_days=sum(d.count for d in signups[-7:]),
        signups_last_30_days=sum(d.count for d in signups),
        views_by_day=_daily_series(db, ViewingHistoryItem.viewed_at, ACTIVITY_WINDOW_DAYS, today),
        watchlist_adds_by_day=_daily_series(db, WatchlistItem.created_at, ACTIVITY_WINDOW_DAYS, today),
        most_consulted=_top_titles(db, ViewingHistoryItem.movie_id),
        most_favorited=_top_titles(db, WatchlistItem.movie_id, (WatchlistItem.status == "favorite",)),
    )
