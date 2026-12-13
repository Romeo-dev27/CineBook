"""
serializers.py — Conversion Movie -> MovieBriefOut partagée par les routeurs.

La conversion est définie une seule fois dans movie_utils.
"""

from movie_utils import to_movie_brief_out as movie_to_brief

__all__ = ["movie_to_brief"]
