# Rapport technique — catalogue candidat CineBook (phase 2)

Collecte TMDb réelle exécutée le 18 décembre 2026 sur le PC de Romeo, branche `feature/catalog-phase2`,
puis finalisation hors ligne le même jour (aucune nouvelle collecte).
Les chiffres viennent de `run_log.json` (écrit automatiquement par l'outil) et des fichiers finaux.

## 1. Exécutions réseau

| Exécution (UTC) | Étape | Requêtes TMDb | Nouvelles tentatives | Codes non-200 | Durée | Résultat |
|---|---|---:|---:|---|---:|---|
| 13:12:19 | `all` : discover (405 requêtes logiques, 1 ou 2 pages) | 554 | 0 | aucun | 267 s | discover terminé ; arrêt ensuite sur un bug d'affichage (« → » non imprimable dans la console Windows), corrigé |
| 13:16:58 | `all` (reprise) : discover depuis le cache, détails, sélection, validation | 1 800 | 0 | aucun | 789 s | terminé |
| hors outil | contrôle ponctuel Algérie / arabe (2 requêtes discover) | 2 | 0 | aucun | < 5 s | informatif, rien n'est écrit |

- **Total : 2 356 requêtes par l'outil (+ 2 de contrôle = 2 358).**
- **Durée réelle de collecte : 1 057 s, soit environ 17 min 40 s.**
- **Reprise démontrée** : la 2ᵉ exécution a affiché « 405 requêtes prévues, 0 à faire ».
- Aucune erreur 429, 5xx, 404 ni réseau.
- La finalisation n'a fait **aucune** requête : `select` et `validate` travaillent sur le cache.

## 2. Entonnoir (version finale)

| Étape | Films |
|---|---:|
| Résultats discover bruts | 7 099 |
| Après dédoublonnage par id TMDb | 3 730 (3 369 doublons d'id écartés) |
| Présélection enrichie (142 actuels inclus) | 1 800 |
| Exclus pour qualité : téléfilm 4, émission spéciale TV 2, durée < 60 min 2, synopsis trop court 1 | 9 |
| Doublons titre normalisé + année | 0 |
| Écartés car leur case de quota était pleine | 700 |
| Écartés car l'objectif de 1 000 était atteint | 90 |
| Remplacé pour combler le minimum Animation | 1 |
| **Catalogue candidat** | **1 000** (142 actuels + 858 nouveaux) |

## 3. Finalisation du 18/12/2026 (hors ligne)

1. **Quota Action recalibré (6 % → 3 % minimum).** Avec la règle du « genre principal = genre le plus rare »,
   un film n'est « Action » que si ses autres genres sont Comédie ou Drame. Toute la collecte n'en contenait que 38 ;
   pour approcher le minimum de 60, l'algorithme prenait des films d'action faibles (*Superwho?*, *Don't Die Too Hard!*,
   *The Last Mercenary*…). Le minimum ramené à 30 supprime cette sélection artificielle. Le genre Action reste présent
   dans **235 films**.
2. **Réparation des minimums** (`selection._repair_minimums`) : si une case reste sous son minimum, un candidat écarté
   peut remplacer le nouveau film le moins bien noté, **seulement si ce dernier n'est pas mieux noté** et si aucun autre
   quota n'est cassé. Un seul échange : *Kingsglaive: Final Fantasy XV* (Animation, score 6,61) remplace *Matador*
   (score 6,55). Animation passe à 60/60.
3. **Deux émissions TV retirées** : *Friends: The Reunion* et *Harry Potter 20th Anniversary: Return to Hogwarts*,
   classées « Documentary » par TMDb sans le genre « TV Movie » (liste `EXCLUDED_IDS` dans `settings.py`).
4. **Catégories proposées** : 2 règles erronées corrigées (voir le § 5).
5. **Plateformes** : la règle de production a été ajoutée, mais elle ne peut pas encore s'appliquer (voir le § 6).

Effet net par rapport à la version du commit `cfe16c6` : 20 films entrent et 20 sortent. Note moyenne pondérée des
entrants 6,96 contre 6,83 pour les sortants ; moyenne du catalogue 7,384 (contre 7,382). Parmi les sortants :
8 films d'action faibles, *Friends: The Reunion*, mais aussi, par effet de chaîne de l'algorithme glouton,
*Toy Story 2*, *Lost Highway*, *Tampopo* et *Blazing Saddles* (remplacés notamment par *Shrek*, *Le Nom de la rose*,
*The Artist*, *Star Trek II*, *Wadjda*, *No Other Land*).

## 4. Intégrité vérifiée

| Contrôle | Résultat |
|---|---|
| Nombre de films | 1 000 |
| 142 films actuels présents | oui ; les 142 premières entrées de `movies_seed.candidate.json` sont identiques à `movies_seed.json` |
| Doublons d'id TMDb | 0 |
| Doublons titre normalisé + année | 0 ; 2 titres partagés par des films différents : *Metropolis* (1927, 2001) et *Miracle in Cell No. 7* (Corée 2013, remake turc 2019) |
| Dates | toutes au format AAAA-MM-JJ, aucune dans le futur |
| Langues / pays | codes ISO valides (24 langues, 50 pays) |
| Affiches et images de fond | présentes et au bon format pour les 1 000 films |
| Statut TMDb | « Released » pour les 1 000 ; aucun contenu adulte |
| Correspondance des fichiers | mêmes ids dans `selection.json`, `movies_seed.candidate.json` et `watch_providers.candidate.json` ; aucun film à la fois sélectionné et exclu (1 000 + 800 = 1 800) |
| Secrets | vraie clé absente de tous les fichiers générés ; aucun motif de jeton |
| Fichiers de production | `movies_seed.json` et `backend/data/watch_providers.json` : empreintes SHA-256 identiques à celles d'avant la collecte |
| Cache | `cache/` ignoré par Git (vérifié avec `git check-ignore`) |
| Rapport | toutes les lignes des tableaux de répartition de `RAPPORT_SELECTION.md` recalculées depuis `selection.json` : 0 écart |

Film actuel conservé bien qu'il ne passe pas un critère : *Under the Skin* (note TMDb sous 6,3). Il fait partie
des 142 films verrouillés et n'est jamais retiré automatiquement.

## 5. Catégories CineBook proposées

Le champ `category` n'est lu par aucun code (backend ou pipeline) : c'est une étiquette éditoriale, une erreur ne casse
rien. Il est contrôlé contre les 142 catégories choisies à la main :

- **Animation** : 11 des 15 films d'animation actuels sont classés `animation`, quel que soit leur genre principal.
  L'ancienne règle mettait 39 nouveaux films d'animation ailleurs (par exemple un film Famille + Animation en
  `comedy_quirky`). Désormais, tout film qui a le genre Animation est proposé en `animation`.
- **Western** : aucun western actuel n'est en `war_historical` (ils sont en `crime_noir` ou `world_cinema_classic`).
  Les 23 westerns nouveaux sont désormais proposés en `world_cinema_classic`.
- Accord avec les choix manuels sur les 142 films : 64/142 avant correction, **73/142 après**. Le reste des écarts
  relève du jugement éditorial (catégories d'ambiance comme `dreamlike_surreal`), qu'aucune règle automatique ne
  peut deviner : les nouvelles catégories restent marquées `category_auto: true`.

## 6. Plateformes en France (phase 3, 18/12/2026)

`refresh-providers` a été exécuté le 18/12/2026 à 14:13 UTC : **1 000 requêtes, 0 nouvelle tentative, 0 erreur, 422 s**.
Offres brutes (cache `cache/providers_raw.json`, non versionné) par type, avant filtrage :

| Type d'offre | Films concernés | Offres |
|---|---:|---:|
| abonnement (flatrate) | 599 | 1 615 |
| location (rent) | 818 | 6 732 |
| achat (buy) | 822 | 6 746 |
| avec pub (ads) | 48 | 56 |
| gratuit (free) | 27 | 28 |

- **Règles d'affichage validées par Romeo le 18/12/2026** (code : `catalog_builder/platforms.py`) :
  1. badge « Disponible sur » = abonnement **+ gratuit (avec ou sans pub)** ;
  2. noms canoniques, un seul badge par service (ex. Paramount Plus, Paramount+ Amazon Channel et Paramount Plus
     Premium → « Paramount+ ») ;
  3. « Apple TV » = abonnement Apple TV+ uniquement (ids 350, 2243) ; Apple TV Store (id 2) n'est jamais un badge
     (garde-fou aussi dans `backend/watch_providers_service.py`) ;
  4. location et achat **conservés** dans `watch_offers.candidate.json` (toutes les offres, séparées par type,
     avec leurs ids TMDb d'origine), mais non affichés.
- Résultat (`watch_providers.candidate.json`) : **614 films sur 1 000** ont au moins un badge (599 par abonnement,
  15 seulement en gratuit) ; **386** n'en ont aucun et sont conservés. 1 194 badges au total.
- Les 142 films actuels sont recalculés avec exactement la même logique : 103 ont un badge (contre 135 dans
  `backend/data/watch_providers.json` du 04/11, dont 125 badges « Apple TV » qui étaient en réalité Apple TV Store).
- `selection.json`, `exclusions.json` et `movies_seed.candidate.json` sont inchangés (contenu identique).

## 7. Fichiers (ce dossier)

| Fichier | Contenu | Versionné |
|---|---|---|
| `selection.json` | 1 000 films : id TMDb, titres, date, genres, langue, pays, affiche, fond, synopsis, notes, cases de quota | oui |
| `movies_seed.candidate.json` | format de `data_pipeline/movies_seed.json` : 142 entrées actuelles à l'identique, puis 858 nouvelles (`category_auto: true`) | oui |
| `watch_providers.candidate.json` | badges « Disponible sur » au format de `backend/data/watch_providers.json` (+ champ `access`), voir le § 6 | oui |
| `watch_offers.candidate.json` | toutes les offres FR par type (abonnement, gratuit, pub, location, achat), noms canoniques | oui |
| `exclusions.json` | 800 films écartés et leur motif | oui |
| `RAPPORT_SELECTION.md` | répartitions, présence réelle des genres, pays et langues en détail, plateformes, catégories, nouveaux films | oui |
| `run_log.json` | journal des exécutions réseau | oui |
| `cache/` | réponses TMDb brutes (point de reprise) | **non** (`.gitignore`) |

## 8. Valider, relancer ou reprendre

```powershell
cd C:\Projets_ESST\CineBook
.venv\Scripts\python.exe -m data_pipeline.catalog_builder select             # hors ligne, ~2 s
.venv\Scripts\python.exe -m data_pipeline.catalog_builder validate           # hors ligne
.venv\Scripts\python.exe -m pytest data_pipeline/tests -q
.venv\Scripts\python.exe -m data_pipeline.catalog_builder refresh-providers  # réseau, à lancer avant intégration
.venv\Scripts\python.exe -m data_pipeline.catalog_builder all                # reprend là où le cache s'arrête
```

- La clé est lue dans `TMDB_API_KEY` ou le `.env` local ; elle n'est jamais affichée ni écrite.
- Deux collectes ne peuvent pas tourner en même temps (verrou `cache/collect.lock`). Après un arrêt brutal,
  supprimer ce fichier avant de relancer.
- Changer un quota : `data_pipeline/catalog_builder/settings.py`, puis `select` + `validate` (aucune requête).
- Tout recollecter de zéro : supprimer `cache/` (environ 2 350 requêtes, 18 min).
