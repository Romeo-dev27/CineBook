"""
serializers.py — Conversion Movie -> MovieBriefOut partagée par les routeurs, et paramètre « pays ».

La conversion est définie une seule fois dans movie_utils.
"""

from typing import Optional

from fastapi import HTTPException, Query, status

from movie_utils import to_movie_brief_out as movie_to_brief
from watch_providers_service import SUPPORTED_COUNTRIES, normalize_country


def watch_country(
    country: Optional[str] = Query(
        None,
        description=f"Pays des disponibilités de streaming : {', '.join(SUPPORTED_COUNTRIES)} (défaut : FR)",
    ),
) -> str:
    """Dépendance FastAPI : code pays validé pour les plateformes (422 si non pris en charge)."""
    try:
        return normalize_country(country)
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail=str(exc))


__all__ = ["movie_to_brief", "watch_country"]
