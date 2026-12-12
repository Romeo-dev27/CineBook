"""
rate_limit.py — Limitation des tentatives d'authentification (anti brute-force, CWE-307)

Compteur d'échecs en mémoire par clé (adresse IP et email). Au-delà de MAX_FAILURES
échecs dans la fenêtre WINDOW_SECONDS, la clé est bloquée jusqu'à expiration de la fenêtre.
Limite connue : le compteur est local à chaque processus (uvicorn --workers 2 sur Render).
"""

import threading
import time
from typing import Dict, List

MAX_FAILURES = 5
WINDOW_SECONDS = 15 * 60

_lock = threading.Lock()
_failures: Dict[str, List[float]] = {}


def _prune(key: str, now: float) -> List[float]:
    recent = [t for t in _failures.get(key, []) if now - t < WINDOW_SECONDS]
    if recent:
        _failures[key] = recent
    else:
        _failures.pop(key, None)
    return recent


def is_blocked(*keys: str) -> bool:
    """Vrai si l'une des clés a atteint le nombre maximal d'échecs récents."""
    now = time.monotonic()
    with _lock:
        return any(len(_prune(key, now)) >= MAX_FAILURES for key in keys)


def record_failure(*keys: str) -> None:
    now = time.monotonic()
    with _lock:
        for key in keys:
            _prune(key, now)
            _failures.setdefault(key, []).append(now)


def reset(*keys: str) -> None:
    with _lock:
        for key in keys:
            _failures.pop(key, None)
