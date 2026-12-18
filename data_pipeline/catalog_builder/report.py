"""report.py — Répartitions, rapport Markdown et fichier watch_providers."""

from collections import Counter
from typing import Any, Dict, List

from . import settings as S
from .rules import decade_label, primary_genre
from .selection import DIMENSIONS, _bounds, shortfalls

DIM_TITLES = {"genre": "Genres (genre principal)", "decade": "Décennies",
              "language": "Langues d'origine", "country": "Pays (premier pays de production)"}


def distribution(selected: List[Dict[str, Any]]) -> Dict[str, Dict[str, int]]:
    result: Dict[str, Counter] = {dim: Counter() for dim in DIMENSIONS}
    for movie in selected:
        for dim, cell in movie["cells"].items():
            result[dim][cell] += 1
    return {dim: dict(sorted(c.items(), key=lambda kv: -kv[1])) for dim, c in result.items()}


def build_watch_providers(selected: List[Dict[str, Any]]) -> Dict[str, List[Dict[str, Any]]]:
    """Même format que backend/data/watch_providers.json : id du film → plateformes (région FR)."""
    return {str(m["id"]): m.get("providers", []) for m in sorted(selected, key=lambda m: m["id"])}


def _table(dim: str, counts: Dict[str, int], target: int, total: int) -> List[str]:
    bounds = _bounds(target)[dim]
    lines = [f"| {dim} | Films | Part | Min | Max | État |", "|---|---:|---:|---:|---:|---|"]
    for cell in list(bounds) + [c for c in counts if c not in bounds]:
        n = counts.get(cell, 0)
        lo, hi = bounds.get(cell, (0, 0))
        state = "sous le minimum" if n < lo else ("au-dessus du maximum" if n > hi else "OK")
        lines.append(f"| {cell} | {n} | {n / total:.1%} | {lo} | {hi} | {state} |" if total else f"| {cell} | 0 | 0% | {lo} | {hi} | {state} |")
    return lines


def selection_report(result: Dict[str, Any]) -> str:
    selected, excluded, target = result["selected"], result["excluded"], result["target"]
    new = [m for m in selected if not m["existing"]]
    dist = distribution(selected)
    reasons = Counter(e["reason"].split(" (")[0] for e in excluded)
    out = [
        "# Rapport de sélection — catalogue CineBook (phase 2)", "",
        f"- Objectif : **{target}** films. Sélectionnés : **{len(selected)}** "
        f"(dont {len(selected) - len(new)} films actuels conservés et {len(new)} nouveaux).",
        f"- Films examinés puis exclus : **{len(excluded)}**.", "",
        "## Répartition finale", "",
    ]
    for dim in DIMENSIONS:
        out += _table(dim, dist[dim], target, len(selected)) + [""]
    problems = shortfalls(selected, target)
    out += ["## Quotas non atteints", ""]
    out += [f"- {p}" for p in problems] if problems else ["Aucun : tous les minimums sont atteints."]
    out += ["", "## Motifs d'exclusion", "", "| Motif | Films |", "|---|---:|"]
    out += [f"| {reason} | {n} |" for reason, n in reasons.most_common()]
    out += ["", "## Nouveaux films retenus", "",
            "| ID | Titre | Année | Genre | Langue | Pays | Score |", "|---:|---|---:|---|---|---|---:|"]
    for m in sorted(new, key=lambda m: (-m["score"], m["id"])):
        c = m["cells"]
        out.append(f"| {m['id']} | {m['title'].replace('|', '/')} | {m['release_date'][:4]} | "
                   f"{c['genre']} | {c['language']} | {c['country']} | {m['score']} |")
    out += ["", "La liste complète des exclusions avec leur motif est dans `exclusions.json`."]
    return "\n".join(out) + "\n"


def current_catalog_audit(snapshot: List[Dict[str, Any]], target: int = S.TARGET_SIZE) -> str:
    """Déséquilibres du catalogue actuel, calculés hors ligne à partir de l'instantané."""
    n = len(snapshot)
    genres = Counter(primary_genre(m["genres"]) or "unknown" for m in snapshot)
    decades = Counter(decade_label(m["year"]) for m in snapshot)
    out = [f"# Audit du catalogue actuel ({n} films)", "",
           "Langues et pays ne sont pas dans la base actuelle : ils seront mesurés par l'étape `enrich`.", ""]
    for dim, counts in (("genre", genres), ("decade", decades)):
        out += [f"## {DIM_TITLES[dim]}", "", f"| {dim} | Films | Part actuelle | Part cible (min–max) |", "|---|---:|---:|---|"]
        for cell, (lo, hi) in DIMENSIONS[dim].items():
            c = counts.get(cell, 0)
            out.append(f"| {cell} | {c} | {c / n:.1%} | {lo:.1%} – {hi:.1%} |")
        out.append("")
    return "\n".join(out) + "\n"

