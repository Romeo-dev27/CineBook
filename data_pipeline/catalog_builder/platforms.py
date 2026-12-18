"""
platforms.py — Règles d'affichage des plateformes (décisions de Romeo, 18/12/2026).

1. Le badge « Disponible sur » regroupe l'abonnement ET le gratuit (avec ou sans publicité).
2. Un même service vendu sous plusieurs formes (direct, Amazon Channel, formule avec pub
   ou premium) n'est affiché qu'une fois, sous son nom canonique (table CANONICAL ci-dessous).
3. « Apple TV » désigne uniquement l'abonnement Apple TV+ (ids TMDb 350 et 2243).
   Apple TV Store (id 2) est une boutique de location/achat : jamais un badge.
4. Location et achat sont conservés dans les données (fichier des offres), séparés par type,
   mais ne sont pas affichés comme disponibilité (fonction « Aussi en location » reportée).

Les mêmes fonctions servent aux 142 films actuels et aux 1 000 candidats.
"""

from typing import Any, Dict, List, Tuple

# id TMDb → nom canonique. Chaque ligne a été vérifiée dans les données TMDb du 18/12/2026 :
# seules les variantes d'un MÊME service sont regroupées.
CANONICAL: Dict[int, str] = {
    8: "Netflix", 1796: "Netflix",                                   # 1796 = formule avec pub
    119: "Amazon Prime Video", 2100: "Amazon Prime Video",           # 2100 = formule avec pub
    531: "Paramount+", 582: "Paramount+", 2303: "Paramount+",        # direct, Amazon Channel, Premium
    337: "Disney+",                                                  # TMDb écrit « Disney Plus »
    1899: "HBO Max", 1825: "HBO Max",
    11: "MUBI", 201: "MUBI",
    283: "Crunchyroll", 1968: "Crunchyroll",
    513: "Shadowz", 1736: "Shadowz",
    310: "LaCinetek", 2883: "LaCinetek",
    2744: "INA madelen", 1737: "INA madelen",                        # 1737 : nom TMDb avec deux espaces
    415: "ADN", 2173: "ADN",                                         # Animation / Anime Digital Network : même service renommé
    350: "Apple TV", 2243: "Apple TV",                               # abonnement Apple TV+ (renommé « Apple TV » par Apple)
    685: "Ciné+ OCS",                                                # nom TMDb avec une espace finale
}

# Boutiques de location/achat dont le nom ressemble à un abonnement : jamais de badge.
STORE_ONLY_IDS = {2}           # Apple TV Store
STORE_NAMES = {2: "Apple TV Store"}

DISPLAY_KINDS = ("flatrate", "free", "ads")          # affichés : abonnement, gratuit, gratuit avec pub
ALL_KINDS = ("flatrate", "free", "ads", "rent", "buy")
ACCESS = {"flatrate": "abonnement", "free": "gratuit", "ads": "gratuit avec pub"}
_SUFFIXES = (" Amazon Channel", " Apple TV Channel", " Standard with Ads", " with Ads")


def canonical_name(provider_id: int, raw_name: str) -> str:
    """Nom affiché : table canonique, sinon nom TMDb sans suffixe de distribution ni espaces parasites."""
    if provider_id in CANONICAL:
        return CANONICAL[provider_id]
    if provider_id in STORE_NAMES:
        return STORE_NAMES[provider_id]
    name = raw_name
    for suffix in _SUFFIXES:
        name = name.replace(suffix, "")
    return " ".join(name.split())


def _canonical_id(provider_id: int) -> int:
    """Identifiant de référence d'un service : le plus petit id portant le même nom canonique."""
    name = CANONICAL.get(provider_id)
    if name is None:
        return provider_id
    return min(i for i, n in CANONICAL.items() if n == name)


def display_providers(by_kind: Dict[str, List[Dict[str, Any]]]) -> List[Dict[str, Any]]:
    """
    Badges « Disponible sur » d'un film : abonnement puis gratuit, sans doublon.
    Format compatible avec backend/data/watch_providers.json ({id, name, logo_path}),
    plus « access » (abonnement / gratuit / gratuit avec pub), ignoré par l'API actuelle.
    """
    out: List[Dict[str, Any]] = []
    index: Dict[str, int] = {}
    for kind in DISPLAY_KINDS:
        for p in by_kind.get(kind) or []:
            if p["id"] in STORE_ONLY_IDS:
                continue
            name = canonical_name(p["id"], p["name"])
            ref = _canonical_id(p["id"])
            if name in index:
                # même service déjà présent : on garde le logo de l'offre « de référence » si elle existe
                if p["id"] == ref and out[index[name]]["access"] == ACCESS[kind]:
                    out[index[name]]["logo_path"] = p.get("logo_path")
                continue
            index[name] = len(out)
            out.append({"id": ref, "name": name, "logo_path": p.get("logo_path"), "access": ACCESS[kind]})
    return out


def all_offers(by_kind: Dict[str, List[Dict[str, Any]]]) -> Dict[str, List[Dict[str, Any]]]:
    """Toutes les offres, séparées par type et normalisées (rien n'est supprimé, doublons de nom fusionnés)."""
    result: Dict[str, List[Dict[str, Any]]] = {}
    for kind in ALL_KINDS:
        seen = set()
        entries = []
        for p in by_kind.get(kind) or []:
            name = canonical_name(p["id"], p["name"])
            if name in seen:
                continue
            seen.add(name)
            entries.append({"id": _canonical_id(p["id"]), "name": name,
                            "tmdb_ids": sorted({q["id"] for q in by_kind.get(kind) or []
                                                if canonical_name(q["id"], q["name"]) == name}),
                            "logo_path": p.get("logo_path")})
        result[kind] = entries
    return result


def summary(offers_by_film: Dict[str, Dict[str, List[Any]]]) -> Tuple[Dict[str, int], int]:
    """(nombre de films par type d'offre, nombre de films sans aucune offre)."""
    films = {kind: sum(1 for o in offers_by_film.values() if o.get(kind)) for kind in ALL_KINDS}
    none = sum(1 for o in offers_by_film.values() if not any(o.get(k) for k in ALL_KINDS))
    return films, none
