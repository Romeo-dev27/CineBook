"""
selection.py — Sélection équilibrée par quotas.

Principe (glouton, déterministe) :
  1. Les 142 films actuels sont « verrouillés » : ils sont toujours gardés et
     comptent dans les quotas.
  2. On écarte les candidats qui échouent aux critères de qualité, les doublons
     et ceux qui dépasseraient la limite par saga.
  3. On choisit les films un par un. Priorité = qualité × (1 + besoin), où le
     « besoin » mesure à quel point les cases du film (genre, décennie, langue,
     pays) sont encore sous leur minimum. Un film qui remplit des cases vides
     passe donc avant un film de qualité équivalente qui remplit des cases pleines.
  4. Un film n'est jamais choisi si l'une de ses cases a atteint son maximum.
"""

import math
from collections import Counter
from typing import Any, Callable, Dict, List, Optional, Tuple

from . import settings as S
from .rules import (bayesian_score, country_bucket, decade_label, exclusion_reason,
                    language_bucket, normalize_title, primary_genre, year_of)

DIMENSIONS = {
    "genre": S.GENRE_QUOTAS, "decade": S.DECADE_QUOTAS,
    "language": S.LANGUAGE_QUOTAS, "country": S.COUNTRY_QUOTAS,
}


def cells_of(movie: Dict[str, Any]) -> Dict[str, str]:
    """Les 4 « cases » (une par dimension) d'un film enrichi."""
    countries = movie.get("countries") or []
    return {
        "genre": primary_genre(movie.get("genres") or []) or "unknown",
        "decade": decade_label(year_of(movie.get("release_date"))),
        "language": language_bucket(movie.get("original_language")),
        "country": country_bucket(countries[0] if countries else None),
    }


def _bounds(target: int) -> Dict[str, Dict[str, Tuple[int, int]]]:
    return {
        dim: {cell: (math.ceil(lo * target), math.floor(hi * target)) for cell, (lo, hi) in quotas.items()}
        for dim, quotas in DIMENSIONS.items()
    }


def _blocking_cell(cells: Dict[str, str], counts: Dict[str, Counter],
                   bounds: Dict[str, Dict[str, Tuple[int, int]]]) -> Optional[str]:
    for dim, cell in cells.items():
        _, hi = bounds[dim].get(cell, (0, 0))
        if counts[dim][cell] >= hi:
            return f"{dim}={cell}"
    return None


def _need(cells: Dict[str, str], counts: Dict[str, Counter],
          bounds: Dict[str, Dict[str, Tuple[int, int]]]) -> float:
    total = 0.0
    for dim, cell in cells.items():
        lo, _ = bounds[dim].get(cell, (0, 0))
        if lo > 0:
            total += max(0, lo - counts[dim][cell]) / lo
    return total


def _swap_is_safe(cand_cells: Dict[str, str], out_cells: Dict[str, str], counts: Dict[str, Counter],
                  bounds: Dict[str, Dict[str, Tuple[int, int]]]) -> bool:
    """Après l'échange : aucune case au-dessus de son max, aucune nouvelle case sous son min."""
    for d, c in cand_cells.items():
        if counts[d][c] + 1 - (1 if out_cells[d] == c else 0) > bounds[d].get(c, (0, 0))[1]:
            return False
    for d, c in out_cells.items():
        if c != cand_cells[d] and counts[d][c] - 1 < bounds[d].get(c, (0, 0))[0]:
            return False
    return True


def _find_removable(cand: Dict[str, Any], dim: str, cell: str, selected: List[Dict[str, Any]],
                    counts: Dict[str, Counter], bounds: Dict[str, Dict[str, Tuple[int, int]]],
                    c_cells: Dict[str, str]) -> Optional[Dict[str, Any]]:
    """Le NOUVEAU film le moins bien noté qu'on peut retirer au profit de `cand`, ou None."""
    cand_score = round(bayesian_score(cand), 3)
    removable = sorted((m for m in selected if not m["existing"]), key=lambda m: (m["score"], m["id"]))
    for out in removable:
        if out["cells"][dim] == cell or out["score"] > cand_score:
            continue      # jamais un film mieux noté remplacé par un moins bon
        if _swap_is_safe(c_cells, out["cells"], counts, bounds):
            return out
    return None


def _apply_swap(cand: Dict[str, Any], out: Dict[str, Any], dim: str, cell: str,
                selected: List[Dict[str, Any]], pool: List[Dict[str, Any]],
                pool_cells: Dict[int, Dict[str, str]], counts: Dict[str, Counter],
                collections: Counter) -> Dict[str, Any]:
    """Remplace `out` par `cand` dans la sélection et met à jour les compteurs ; retourne la ligne du rapport."""
    c_cells, o_cells = pool_cells[cand["id"]], out["cells"]
    selected.remove(out)
    for d, c in o_cells.items():
        counts[d][c] -= 1
    if out.get("collection_id"):
        collections[out["collection_id"]] -= 1
    pool.remove(cand)
    for d, c in c_cells.items():
        counts[d][c] += 1
    if cand.get("collection_id"):
        collections[cand["collection_id"]] += 1
    selected.append({**cand, "cells": c_cells, "existing": False, "score": round(bayesian_score(cand), 3)})
    restored = {k: v for k, v in out.items() if k not in ("cells", "existing", "score")}
    pool.append(restored)
    pool_cells[restored["id"]] = o_cells
    return {"added": cand["id"], "added_title": cand.get("title"),
            "removed": out["id"], "removed_title": out.get("title"),
            "reason": f"{dim}={cell} sous son minimum"}


def _repair_cell(dim: str, cell: str, selected: List[Dict[str, Any]], pool: List[Dict[str, Any]],
                 pool_cells: Dict[int, Dict[str, str]], counts: Dict[str, Counter],
                 bounds: Dict[str, Dict[str, Tuple[int, int]]], collections: Counter) -> Optional[Dict[str, Any]]:
    """Tente UN échange pour combler la case (dim, cell) ; None si aucun échange n'est possible."""
    for cand in [m for m in pool if pool_cells[m["id"]][dim] == cell]:   # pool trié : meilleurs d'abord
        cid = cand.get("collection_id")
        if cid and collections[cid] >= S.MAX_PER_COLLECTION:
            continue
        out = _find_removable(cand, dim, cell, selected, counts, bounds, pool_cells[cand["id"]])
        if out is not None:
            return _apply_swap(cand, out, dim, cell, selected, pool, pool_cells, counts, collections)
    return None


def _repair_minimums(selected: List[Dict[str, Any]], pool: List[Dict[str, Any]],
                     pool_cells: Dict[int, Dict[str, str]], counts: Dict[str, Counter],
                     bounds: Dict[str, Dict[str, Tuple[int, int]]], collections: Counter) -> List[Dict[str, Any]]:
    """
    Étape de réparation, après la sélection gloutonne : quand une case reste sous son
    minimum alors qu'un bon candidat existe, on échange ce candidat contre le NOUVEAU
    film le moins bien noté dont le retrait ne crée aucun autre manque, et seulement si
    ce film retiré n'est pas mieux noté que le candidat (pas de perte de qualité). Les films
    actuels ne sont jamais retirés. Chaque échange est noté dans le rapport.
    """
    swaps: List[Dict[str, Any]] = []
    for dim, cells in bounds.items():
        for cell, (lo, _) in cells.items():
            while counts[dim][cell] < lo:
                swap = _repair_cell(dim, cell, selected, pool, pool_cells, counts, bounds, collections)
                if swap is None:
                    break        # aucun échange possible : le manque sera signalé dans le rapport
                swaps.append(swap)
    return swaps


def _build_pool(enriched: Dict[str, Dict[str, Any]], locked: set, seen_titles: Dict[Tuple[str, int], int],
                exclude: Callable[[Dict[str, Any], str], None]) -> List[Dict[str, Any]]:
    """Candidats : filtres de qualité + doublons (les meilleurs d'abord, donc on garde le meilleur exemplaire)."""
    pool: List[Dict[str, Any]] = []
    pool_titles: set = set()
    candidates = sorted((m for k, m in enriched.items() if int(k) not in locked),
                        key=lambda m: (-bayesian_score(m), m["id"]))
    for movie in candidates:
        if movie.get("not_found"):
            exclude(movie, "introuvable sur TMDb (erreur 404)")
            continue
        reason = exclusion_reason(movie)
        key = (normalize_title(movie.get("title") or ""), year_of(movie.get("release_date")) or 0)
        if reason is None and key in seen_titles:
            reason = f"doublon (même titre et année que le film {seen_titles[key]})"
        if reason is None and key in pool_titles:
            reason = "doublon (même titre et année qu'un autre candidat)"
        if reason:
            exclude(movie, reason)
        else:
            pool.append(movie)
            pool_titles.add(key)
    return pool


def _greedy_fill(pool: List[Dict[str, Any]], pool_cells: Dict[int, Dict[str, str]],
                 selected: List[Dict[str, Any]], counts: Dict[str, Counter],
                 bounds: Dict[str, Dict[str, Tuple[int, int]]], collections: Counter, target: int,
                 take: Callable[[Dict[str, Any], bool], None]) -> None:
    """Sélection gloutonne : ajoute le film de plus haute priorité jusqu'à atteindre l'objectif."""
    while len(selected) < target and pool:
        best, best_priority = None, -1.0
        for movie in pool:
            cells = pool_cells[movie["id"]]
            if _blocking_cell(cells, counts, bounds):
                continue
            cid = movie.get("collection_id")
            if cid and collections[cid] >= S.MAX_PER_COLLECTION:
                continue
            priority = bayesian_score(movie) * (1 + _need(cells, counts, bounds))
            if priority > best_priority:
                best, best_priority = movie, priority
        if best is None:
            break
        pool.remove(best)
        take(best, False)


def select_catalog(enriched: Dict[str, Dict[str, Any]], locked_ids: List[int],
                   target: int = S.TARGET_SIZE) -> Dict[str, Any]:
    """
    enriched   : id (texte) → film enrichi (voir collect._flatten_details)
    locked_ids : ids du catalogue actuel (toujours conservés)
    Retourne {"selected": [...], "excluded": [...], "target": n}.
    """
    bounds = _bounds(target)
    counts: Dict[str, Counter] = {dim: Counter() for dim in DIMENSIONS}
    collections: Counter = Counter()
    seen_titles: Dict[Tuple[str, int], int] = {}
    selected: List[Dict[str, Any]] = []
    excluded: List[Dict[str, Any]] = []

    def take(movie: Dict[str, Any], existing: bool) -> None:
        cells = cells_of(movie)
        for dim, cell in cells.items():
            counts[dim][cell] += 1
        if movie.get("collection_id"):
            collections[movie["collection_id"]] += 1
        year = year_of(movie.get("release_date")) or 0
        seen_titles[(normalize_title(movie["title"]), year)] = movie["id"]
        selected.append({**movie, "cells": cells, "existing": existing,
                         "score": round(bayesian_score(movie), 3)})

    def exclude(movie: Dict[str, Any], reason: str) -> None:
        excluded.append({"id": movie["id"], "title": movie.get("title"),
                         "year": year_of(movie.get("release_date")), "reason": reason})

    locked = set(locked_ids)
    for movie_id in sorted(locked):
        movie = enriched.get(str(movie_id))
        if movie and not movie.get("not_found"):
            take(movie, existing=True)
        elif movie:
            exclude(movie, "film ACTUEL introuvable sur TMDb (404) : à vérifier à la main")

    pool = _build_pool(enriched, locked, seen_titles, exclude)
    pool_cells = {m["id"]: cells_of(m) for m in pool}
    _greedy_fill(pool, pool_cells, selected, counts, bounds, collections, target, take)

    swaps = _repair_minimums(selected, pool, pool_cells, counts, bounds, collections)

    swapped_out = {s["removed"]: s for s in swaps}
    for movie in pool:
        cells = pool_cells[movie["id"]]
        block = _blocking_cell(cells, counts, bounds)
        cid = movie.get("collection_id")
        if movie["id"] in swapped_out:
            exclude(movie, f"remplacé pour combler un quota ({swapped_out[movie['id']]['reason']})")
        elif block:
            exclude(movie, f"quota atteint ({block})")
        elif cid and collections[cid] >= S.MAX_PER_COLLECTION:
            exclude(movie, f"saga limitée à {S.MAX_PER_COLLECTION} films")
        else:
            exclude(movie, "surplus : objectif atteint")

    selected.sort(key=lambda m: m["id"])
    excluded.sort(key=lambda e: (e["reason"], e["id"]))
    return {"target": target, "selected": selected, "excluded": excluded, "swaps": swaps}


def shortfalls(selected: List[Dict[str, Any]], target: int = S.TARGET_SIZE) -> List[str]:
    """Cases qui n'atteignent pas leur minimum (à signaler dans le rapport)."""
    bounds = _bounds(target)
    counts: Dict[str, Counter] = {dim: Counter() for dim in DIMENSIONS}
    for movie in selected:
        for dim, cell in movie["cells"].items():
            counts[dim][cell] += 1
    problems = []
    for dim, cells in bounds.items():
        for cell, (lo, _) in cells.items():
            if counts[dim][cell] < lo:
                problems.append(f"{dim}={cell} : {counts[dim][cell]} films pour un minimum de {lo}")
    return problems
