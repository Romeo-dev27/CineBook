# Disponibilités de streaming (films et séries)

CineBook affiche, pour chaque titre, où le regarder (badges « Disponible sur »), selon le **pays** choisi par
l'utilisateur : **Algérie (DZ) par défaut**, **France (FR)** en alternative.

## 1. D'où viennent les données

Les données viennent de TMDb (`/movie/{id}/watch/providers` et `/tv/{id}/watch/providers`). TMDb les reçoit de
**JustWatch** et exige que cette source soit citée dans l'application (documentation TMDb de l'endpoint :
« In order to use this data you must attribute the source of the data as JustWatch »). La mention est affichée :

- sur la fiche détaillée, sous les badges (« Disponibilités de streaming : source JustWatch. ») ;
- dans le pied de page des pages Accueil et Bibliothèque (avec la mention TMDB).

TMDb ne fournit **pas** de lien direct vers chaque plateforme (un seul lien par pays vers une page TMDb) :
CineBook n'invente donc aucun lien, les badges sont informatifs.

**Aucun appel TMDb n'est fait quand un utilisateur consulte le site** : les données sont lues dans des fichiers
locaux, rafraîchis hors ligne (voir §4). C'est rapide, indépendant de TMDb et respectueux de ses quotas.

## 2. Fichiers de données (`backend/data/`)

| Fichier | Contenu | Pays | Qui l'écrit |
|---|---|---|---|
| `watch_providers.json` | films (1 000 d'origine), liste à plat | FR | pipeline `data_pipeline` (**jamais modifié** par la synchronisation) |
| `watch_providers_movies_by_country.json` | films, par pays | DZ et FR ; pour la France, le fichier historique garde la priorité : ce fichier ne sert que pour les films qui n'y figurent pas (ex. films importés après coup) | `sync_watch_providers.py --media movie` |
| `watch_providers_tv.json` | séries | DZ, FR | `sync_watch_providers.py` |

Format des deux derniers (clés `tv:<id TMDb>` / `movie:<id TMDb>`) :

```json
{
  "_meta": {"schema": 1, "countries": ["DZ", "FR"], "generated_at": "...", "titles": 1000},
  "tv:1396": {
    "DZ": {"flatrate": [{"id": 8, "name": "Netflix", "logo_path": "/..."}], "free": [], "ads": [], "rent": [], "buy": []},
    "FR": {"flatrate": [...], "rent": [...], "buy": [...], "free": [], "ads": []}
  }
}
```

- **Clé par type** : un film et une série peuvent avoir le même numéro TMDb (ex. 1396). Les clés `tv:1396` et
  `1396`/`movie:1396` ne se confondent jamais, et la clé n'utilise jamais l'identifiant interne (une série a
  l'identifiant interne 100 000 000 + numéro TMDb).
- **Pays absent d'une entrée = pas de données** (TMDb ne liste aucune offre pour ce pays). Ce n'est pas une
  preuve d'indisponibilité, et on n'affiche alors aucun badge : jamais les offres d'un autre pays.
- Catégories TMDb conservées : `flatrate` (abonnement), `free` (gratuit), `ads` (gratuit avec publicité),
  `rent` (location), `buy` (achat).
- Noms de plateformes normalisés avec `data_pipeline/catalog_builder/platforms.py` (Netflix et
  « Netflix Standard with Ads » ne font qu'un ; Apple TV = abonnement Apple TV+ ; Apple TV Store = boutique).

## 3. API

Le paramètre `country` (`DZ` ou `FR`) est accepté par : `GET /api/movies`, `GET /api/movies/count`,
`GET /api/movies/{id}`, `GET /api/movies/{id}/providers`, `POST /api/recommend`, `GET /api/watchlist`
(et ses écritures), `GET /api/profile/history` (et son enregistrement), `GET /api/profile/preferences/recommendations`.
Un autre pays donne une erreur 422. **Sans paramètre : comportement historique (France)**, donc les anciens
clients ne changent pas.

- `streaming_providers` : plateformes du pays demandé. Sur les listes et cartes : abonnement et gratuit
  seulement. Sur la fiche détaillée : abonnement, gratuit, **location et achat** (champ `access`).
- `streaming_by_country` : la même chose pour chaque pays pris en charge, pour que l'application change de
  pays sans nouvel appel.
- Le filtre « plateforme » (`provider=Netflix`) tient compte du pays et couvre films et séries.
  Seuls abonnement et gratuit comptent ; location et achat ne sont jamais un résultat de filtre.

## 4. Synchronisation (hors ligne)

```powershell
# DATABASE_URL désigne la base dont on lit la liste des titres (lecture seule) ; TMDB_API_KEY dans le .env
python backend/sync_watch_providers.py --limit 20                 # essai sur 20 séries
python backend/sync_watch_providers.py                            # toutes les séries : DZ et FR
python backend/sync_watch_providers.py --media movie --countries DZ   # films, Algérie
python backend/sync_watch_providers.py --refresh                  # re-télécharge aussi les titres déjà faits

# Sans accès à la base : la liste des titres (vrais numéros TMDb) est lue dans l'API publique du backend
python backend/sync_watch_providers.py --from-api https://<backend>/api --media tv    --countries DZ,FR
python backend/sync_watch_providers.py --from-api https://<backend>/api --media movie --countries DZ,FR
```

- Un seul appel TMDb par titre et par exécution ; les titres déjà synchronisés sont ignorés (reprise, idempotence).
- Écriture atomique ; aucune entrée n'est jamais supprimée ; un titre en erreur garde son ancienne valeur.
- Limite : environ 35 requêtes par 10 secondes (TMDb tolère davantage ; aucune limite chiffrée n'est publiée
  dans les conditions que nous avons lues). 1 000 titres ≈ 5 minutes. Les erreurs 429 et 5xx sont retentées.
- Les séries importées plus tard (interface admin) n'ont pas de badge avant la prochaine synchronisation, comme
  les 2 films importés à la main : relancer le script après un import.
- **Mise en ligne** : les fichiers sont dans le dépôt ; un nouveau fichier demande un déploiement manuel de Render.
  Aucune migration de base n'est nécessaire.

## 5. Retour arrière

Supprimer (ou ne pas déployer) `watch_providers_tv.json` et `watch_providers_movies_by_country.json` : le service
les ignore s'ils sont absents, les films gardent leurs badges français. Aucune donnée de la base n'est concernée.

## Liens directs et lien IMDb (P1)

- **Plateformes** : TMDb ne fournit aucun lien direct vers la fiche d'un titre chez Netflix, Prime Video, etc. (seulement une page JustWatch/TMDb agrégée, qui n'est pas la plateforme). Le champ optionnel `url` des offres n'est donc renseigné que si les données le contiennent, en https. Sans lien valide, le badge reste non cliquable. Aucun lien n'est déduit ni fabriqué.
- **IMDb** : l'identifiant n'est pas stocké en base. `GET /api/movies/{id}/external-links` le demande à TMDb (`external_ids`, films et séries), le valide (`tt` + 7 à 10 chiffres) et le garde en mémoire. Sans identifiant fiable, aucun lien n'est affiché.
