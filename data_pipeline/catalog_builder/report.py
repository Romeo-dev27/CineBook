"""report.py — Répartitions, rapport Markdown et fichier watch_providers."""

from collections import Counter
from typing import Any, Dict, List, Optional

from . import settings as S
from .rules import decade_label, primary_genre
from .platforms import display_providers
from .selection import DIMENSIONS, _bounds, shortfalls

DIM_TITLES = {"genre": "Genres (genre principal)", "decade": "Décennies",
              "language": "Langues d'origine", "country": "Pays (premier pays de production)"}


def distribution(selected: List[Dict[str, Any]]) -> Dict[str, Dict[str, int]]:
    result: Dict[str, Counter] = {dim: Counter() for dim in DIMENSIONS}
    for movie in selected:
        for dim, cell in movie["cells"].items():
            result[dim][cell] += 1
    return {dim: dict(sorted(c.items(), key=lambda kv: -kv[1])) for dim, c in result.items()}


PROVIDER_NAME_SUFFIXES = (" Standard with Ads", " with Ads", " Amazon Channel", " Apple TV Channel")


def production_providers(by_kind: Dict[str, List[Dict[str, Any]]]) -> List[Dict[str, Any]]:
    """
    (Conservée pour comparaison, non utilisée pour le fichier candidat.)
    Même règle que celle qui a produit backend/data/watch_providers.json :
    abonnement (flatrate) d'abord ; sinon gratuit / avec pub ; noms sans suffixe
    (« with Ads », « Amazon Channel »…) et sans doublon ; Apple TV ajouté depuis
    la location/l'achat s'il n'est pas déjà présent. La simple location ou l'achat
    (Orange VOD, YouTube…) ne compte PAS comme une disponibilité.
    """
    raw = list(by_kind.get("flatrate") or []) or list(by_kind.get("free") or by_kind.get("ads") or [])
    out: List[Dict[str, Any]] = []
    seen = set()
    for p in raw:
        name = p["name"]
        for suffix in PROVIDER_NAME_SUFFIXES:
            name = name.replace(suffix, "")
        if name not in seen:
            seen.add(name)
            out.append({"id": p["id"], "name": name, "logo_path": p.get("logo_path")})
    if not any("apple" in n.lower() for n in seen):
        for p in (by_kind.get("buy") or []) + (by_kind.get("rent") or []):
            if "Apple TV" in p["name"]:
                out.append({"id": p["id"], "name": "Apple TV", "logo_path": p.get("logo_path")})
                break
    return out


def subscription_providers(by_kind: Dict[str, List[Dict[str, Any]]]) -> List[Dict[str, Any]]:
    """
    Règle retenue pour la phase 3 (décision de Romeo, 18/12/2026) : UNIQUEMENT les offres
    par abonnement (flatrate). Gratuit/pub, location et achat sont ignorés. Noms
    normalisés (sans « with Ads », « Amazon Channel »…) et sans doublon.
    """
    out: List[Dict[str, Any]] = []
    seen = set()
    for p in by_kind.get("flatrate") or []:
        name = p["name"]
        for suffix in PROVIDER_NAME_SUFFIXES:
            name = name.replace(suffix, "")
        if name not in seen:
            seen.add(name)
            out.append({"id": p["id"], "name": name, "logo_path": p.get("logo_path")})
    return out


def build_watch_providers(selected: List[Dict[str, Any]],
                          by_kind_cache: Optional[Dict[str, Any]] = None) -> Dict[str, List[Dict[str, Any]]]:
    """
    Même format que backend/data/watch_providers.json : id du film → plateformes (région FR).
    Si les offres par type sont connues (providers_by_kind ou cache « refresh-providers »),
    on applique les règles de platforms.py (abonnement + gratuit, noms canoniques, jamais
    Apple TV Store) ; sinon on garde l'ancienne liste (provisoire).
    """
    by_kind_cache = by_kind_cache or {}
    result = {}
    for m in sorted(selected, key=lambda m: m["id"]):
        kinds = by_kind_cache.get(str(m["id"])) or m.get("providers_by_kind")
        result[str(m["id"])] = display_providers(kinds) if kinds is not None else m.get("providers", [])
    return result


def _table(dim: str, counts: Dict[str, int], target: int, total: int) -> List[str]:
    bounds = _bounds(target)[dim]
    lines = [f"| {dim} | Films | Part | Min | Max | État |", "|---|---:|---:|---:|---:|---|"]
    for cell in list(bounds) + [c for c in counts if c not in bounds]:
        n = counts.get(cell, 0)
        lo, hi = bounds.get(cell, (0, 0))
        state = "sous le minimum" if n < lo else ("au-dessus du maximum" if n > hi else "OK")
        lines.append(f"| {cell} | {n} | {n / total:.1%} | {lo} | {hi} | {state} |" if total else f"| {cell} | 0 | 0% | {lo} | {hi} | {state} |")
    return lines


REQUIRED_FIELDS = ("title", "release_date", "overview", "poster_path", "backdrop_path",
                   "genres", "original_language", "countries")

# Catégorie éditoriale du seed proposée à partir du genre principal (à relire à la main).
# Contrôle sur les 142 films actuels (catégories choisies à la main) : 11 des 15 films
# d'animation sont classés « animation », quel que soit leur genre principal (Famille,
# Fantastique, Musique, Guerre…) ; les westerns sont classés crime_noir ou
# world_cinema_classic, jamais war_historical. D'où les deux règles corrigées ci-dessous.
CATEGORY_BY_GENRE = {
    "Crime": "crime_noir", "Science Fiction": "sci_fi_futuristic", "Drama": "drama_intimate",
    "Horror": "horror_disturbing", "Animation": "animation", "Action": "action_kinetic",
    "Adventure": "action_kinetic", "Romance": "romance_tender", "Fantasy": "dreamlike_surreal",
    "War": "war_historical", "History": "war_historical", "Western": "world_cinema_classic",
    "Thriller": "thriller_action", "Mystery": "thriller_action", "Comedy": "comedy_quirky",
    "Family": "comedy_quirky", "Music": "drama_intimate", "Documentary": "existential_contemplative",
}


def suggest_category(movie: Dict[str, Any]) -> str:
    """Catégorie CineBook proposée : tout film d'animation → « animation », sinon selon le genre principal."""
    if "Animation" in (movie.get("genres") or []):
        return "animation"
    return CATEGORY_BY_GENRE.get(movie["cells"]["genre"], "drama_intimate")


def missing_fields(movie: Dict[str, Any]) -> List[str]:
    return [f for f in REQUIRED_FIELDS if not movie.get(f)]


def build_seed_candidate(current_seed: List[Dict[str, Any]], selected: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """
    Catalogue candidat au format de data_pipeline/movies_seed.json.
    Les entrées actuelles sont recopiées À L'IDENTIQUE et dans le même ordre ;
    les nouveaux films suivent (meilleur score d'abord), avec une catégorie proposée
    automatiquement (category_auto = true) et sans atmosphere_seeds (facultatif).
    """
    current_ids = {m["tmdb_id"] for m in current_seed}
    new = sorted((m for m in selected if m["id"] not in current_ids), key=lambda m: (-m["score"], m["id"]))
    out = [dict(m) for m in current_seed]
    for m in new:
        out.append({
            "tmdb_id": m["id"], "title": m["title"], "year": int(m["release_date"][:4]),
            "category": suggest_category(m),
            "category_auto": True, "atmosphere_seeds": [],
        })
    return out


def selection_report(result: Dict[str, Any], providers: Optional[Dict[str, List[Dict[str, Any]]]] = None,
                     providers_rule: str = "") -> str:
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
    presence = Counter(g for m in selected for g in set(m.get("genres") or []))
    out += ["", "## Présence réelle des genres (tous les genres TMDb du film)", "",
            "Un film compte ici dans chacun de ses genres ; les quotas, eux, utilisent le seul genre principal.", "",
            "| Genre | Films | Genre principal |", "|---|---:|---:|"]
    out += [f"| {g} | {n} | {dist['genre'].get(g, 0)} |" for g, n in presence.most_common()]
    swaps = result.get("swaps") or []
    out += ["", "## Échanges de réparation des quotas", ""]
    out += ([f"- ajouté {s['added']} « {s['added_title']} » à la place de {s['removed']} « {s['removed_title']} » ({s['reason']})"
             for s in swaps] or ["Aucun."])
    if providers is not None:
        empty = sorted(int(k) for k, v in providers.items() if not v)
        out += ["", "## Plateformes en France", "",
                f"- Règle appliquée : {providers_rule}",
                f"- Films sans aucune plateforme : **{len(empty)}** sur {len(providers)}. Ils restent dans le catalogue : "
                "l'API renvoie alors une liste vide et l'application n'affiche simplement aucun badge.", ""]
    categories = Counter(suggest_category(m) for m in new)
    out += ["## Catégories proposées pour les nouveaux films", "",
            "| Catégorie | Films |", "|---|---:|"]
    out += [f"| {c} | {n} |" for c, n in categories.most_common()]
    out += ["", "## Pays de production (détail)", "",
            "Premier pays de production de chaque film (code ISO). La case « other » des quotas regroupe tout ce qui n'est pas listé dans settings.py.", "",
            "| Pays | Films |", "|---|---:|"]
    first_countries = Counter((m.get("countries") or ["??"])[0] for m in selected)
    out += [f"| {c} | {n} |" for c, n in first_countries.most_common()]
    any_countries = Counter(c for m in selected for c in set(m.get("countries") or []))
    out += ["", f"Pays présents au moins une fois (coproductions incluses) : **{len(any_countries)}**. "
            f"Algérie (DZ) : {any_countries.get('DZ', 0)} film(s) en coproduction, {first_countries.get('DZ', 0)} en premier pays.", ""]
    out += ["## Langues d'origine (détail)", "", "| Langue | Films |", "|---|---:|"]
    out += [f"| {lang} | {n} |" for lang, n in Counter(m.get("original_language") or "??" for m in selected).most_common()]
    incomplete = [m for m in selected if m["existing"] and missing_fields(m)]
    out += ["", "## Films actuels aux données incomplètes (conservés, à compléter à la main)", ""]
    out += ([f"- {m['id']} — {m.get('title')} : {', '.join(missing_fields(m))}" for m in incomplete]
            or ["Aucun."])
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

