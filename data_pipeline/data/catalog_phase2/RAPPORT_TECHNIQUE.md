# Rapport technique — collecte TMDb réelle (phase 2)

Collecte exécutée le 18 décembre 2026 sur le PC de Romeo, branche `feature/catalog-phase2`.
Chiffres tirés de `run_log.json` (écrit automatiquement par l'outil) et des fichiers générés.

## 1. Exécutions

| Exécution (UTC) | Étape | Requêtes TMDb | Nouvelles tentatives | Codes non-200 | Durée | Résultat |
|---|---|---:|---:|---|---:|---|
| 13:12:19 | `all` : discover (405 requêtes logiques, 1 ou 2 pages) | 554 | 0 | aucun | 267 s | discover terminé ; arrêt ensuite sur un bug d'affichage (« → » non imprimable dans la console Windows), corrigé |
| 13:16:58 | `all` (reprise) : discover depuis le cache, détails, sélection, validation | 1 800 | 0 | aucun | 789 s | terminé |
| hors outil | contrôle ponctuel Algérie / arabe (2 requêtes discover) | 2 | 0 | aucun | < 5 s | informatif, rien n'est écrit |

- **Total : 2 356 requêtes par l'outil (+ 2 de contrôle = 2 358)**, pour un budget annoncé d'environ 2 600.
- **Durée réelle de collecte : 1 057 s, soit environ 17 min 40 s** (267 s + 789 s).
- **Reprise démontrée** : la 2ᵉ exécution a affiché « 405 requêtes prévues, 0 à faire » ; aucune requête discover n'a été refaite.
- Aucune erreur 429, 5xx, 404 ni réseau : le délai de 0,28 s entre requêtes suffit.

## 2. Entonnoir

| Étape | Films |
|---|---:|
| Résultats discover bruts | 7 099 |
| Après dédoublonnage par id TMDb | 3 730 (3 369 doublons d'id écartés) |
| Présélection enrichie (142 actuels inclus) | 1 800 |
| Exclus pour qualité (téléfilm 4, durée < 60 min 2, synopsis trop court 1) | 7 |
| Doublons titre normalisé + année | 0 |
| Écartés car leur case de quota était pleine | 698 |
| Écartés car l'objectif de 1 000 était atteint | 95 |
| **Catalogue candidat** | **1 000** (142 actuels + 858 nouveaux) |

## 3. Validation (`python -m data_pipeline.catalog_builder validate`)

Résultat : **Validation réussie**, 0 erreur, 2 avertissements :

- `genre=Action sous son minimum (38 < 60)` : effet de la règle « genre principal = genre le plus rare ».
  Un film Action + Aventure + SF est compté en SF. **239 films ont le genre Action** parmi leurs genres.
- `genre=Animation sous son minimum (59 < 60)` : manque 1 film.

Contrôles effectués : ids uniques, aucun doublon titre/année, 142 films actuels présents,
champs obligatoires remplis, `watch_providers` au bon format, seed candidat dont les 142 premières
entrées sont identiques à `movies_seed.json`, aucune clé dans les fichiers générés
(recherche de la vraie clé de l'environnement + motifs de jetons).

Note : la première validation avait signalé une « clé possible ». C'était une fausse alerte : le motif
`Bearer` détectait le mot « ring-bearer » dans le synopsis du *Seigneur des anneaux*. Le motif exige
désormais un jeton derrière « Bearer », et la vraie clé est cherchée en plus telle quelle (test ajouté).

## 4. Fichiers produits (ce dossier)

| Fichier | Contenu | Versionné |
|---|---|---|
| `selection.json` | 1 000 films : id TMDb, titres, date, genres, langue, pays, affiche, fond, synopsis, notes, cases de quota | oui |
| `movies_seed.candidate.json` | même format que `data_pipeline/movies_seed.json` : 142 entrées actuelles recopiées à l'identique, puis 858 nouvelles (catégorie proposée automatiquement, `category_auto: true`) | oui |
| `watch_providers.candidate.json` | même format que `backend/data/watch_providers.json` (région FR) | oui |
| `exclusions.json` | 800 films écartés et leur motif | oui |
| `RAPPORT_SELECTION.md` | répartitions, quotas, pays et langues détaillés, liste des nouveaux films | oui |
| `run_log.json` | journal des exécutions réseau | oui |
| `cache/` | réponses TMDb brutes (point de reprise) | **non** (`.gitignore`) |

## 5. Relancer ou reprendre

```powershell
cd C:\Projets_ESST\CineBook
.venv\Scripts\python.exe -m data_pipeline.catalog_builder all       # reprend là où le cache s'arrête
.venv\Scripts\python.exe -m data_pipeline.catalog_builder select    # hors ligne : recalcule la sélection
.venv\Scripts\python.exe -m data_pipeline.catalog_builder validate  # hors ligne
.venv\Scripts\python.exe -m pytest data_pipeline/tests -q
```

- La clé est lue dans `TMDB_API_KEY` ou le `.env` local ; elle n'est jamais affichée ni écrite.
- Deux collectes ne peuvent pas tourner en même temps (verrou `cache/collect.lock`). Après un arrêt
  brutal, supprimer ce fichier avant de relancer.
- Changer un quota : `data_pipeline/catalog_builder/settings.py`, puis `select` + `validate` (aucune requête).
- Tout recollecter de zéro : supprimer `cache/` (environ 2 350 requêtes, 18 min).
