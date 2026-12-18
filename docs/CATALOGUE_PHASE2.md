# Phase 2 — Préparer le catalogue de 1 000 films

> État (18/12/2026) : **collecte réelle effectuée.** Catalogue candidat de **1 000 films** (142 actuels + 858 nouveaux), validé.
> Détails : `data_pipeline/data/catalog_phase2/RAPPORT_SELECTION.md` et `RAPPORT_TECHNIQUE.md`. Rien n'est intégré à la production.
> Le catalogue de production (142 films), Render et Vercel ne sont pas touchés.

## 1. Pourquoi cette phase ?

Le catalogue actuel (142 films) est bon mais déséquilibré (détail : `data_pipeline/data/catalog_phase2/AUDIT_CATALOGUE_ACTUEL.md`) :

| Constat | Chiffre |
|---|---|
| Films des années 2010 | 40 % (cible 20–26 %) |
| Films d'avant 1950 | 0 (cible 2–5 %) |
| Comédie / Thriller / Action (genre principal) | 3,5 % / 2 % / 1,4 % (cibles : 8 %, 7 %, 6 % minimum) |
| Crime / Science-fiction / Romance | 14 % / 13 % / 11 % (au-dessus des plafonds) |
| Documentaire | 0 |
| Langues et pays | non stockés dans la base : mesurés à l'étape `enrich` |

## 2. Stratégie de sélection

1. **Collecte** (`collect`) : 405 requêtes TMDb `/discover/movie` (≈ 810 requêtes avec 2 pages), classées par nombre de votes, découpées par **décennie × genre**, **décennie × langue** (18 langues) et **décennie × pays** (9 pays). Chaque case des quotas reçoit ainsi des candidats.
2. **Présélection** (au plus **1 800** films) : filtres rapides (note, votes, affiche, date), puis un **budget par genre** proportionnel au quota du genre, pour que les genres minoritaires (western, musique, documentaire…) aient leurs candidats. Dans chaque genre, on alterne entre les cases décennie × langue (le meilleur film de chaque case d'abord). Les places inutilisées sont redistribuées aux meilleurs films restants.
3. **Enrichissement** (`enrich`) : 1 requête `/movie/{id}` par film, avec les **plateformes de streaming dans la même réponse** (`append_to_response=watch/providers`). Les 142 films actuels sont aussi enrichis pour connaître leur langue et leur pays. Un film introuvable (erreur 404) est noté « introuvable » puis la collecte continue ; il apparaît dans `exclusions.json`.
4. **Sélection** (`select`) : algorithme glouton par quotas (section 4), puis génération des fichiers.
5. **Contrôle** (`validate`) : doublons, champs manquants, films actuels conservés, quotas, format de `watch_providers`, et absence de toute clé API dans les fichiers.

Budget de requêtes : au maximum ≈ 810 (collecte) + 1 800 (détails, 142 films actuels inclus) ≈ **2 600 requêtes**, soit ≈ 12 à 15 minutes.

## 3. Critères de qualité (éliminatoires)

Tous réglables dans `data_pipeline/catalog_builder/settings.py` :

- note TMDb ≥ 6,3 ;
- votes ≥ 1 000 (≥ 300 pour les films d'avant 1980 ou non anglophones, qui ont moins de votants) ;
- affiche **et** image de fond présentes, synopsis ≥ 40 caractères ;
- durée ≥ 60 min, statut « Released », date valide, année ≥ 1920 ;
- pas de contenu adulte, pas de téléfilm, au moins un genre et un pays connus ;
- **doublons** : même id TMDb, ou même titre normalisé (sans accents) + même année → on garde le meilleur ;
- **sagas** : 3 films maximum par collection TMDb.

Le **score de qualité** est une note bayésienne : `WR = v/(v+1000) × note + 1000/(v+1000) × 6,5`. Une note de 8,5 sur 20 votes compte moins que 8,0 sur 20 000 votes.

## 4. Quotas (part du catalogue final de 1 000 films)

Le *genre principal* d'un film est son genre le plus rare dans la liste de rareté (un film « Drame + Western » compte comme Western), sinon tout serait « Drame ». Le *pays* est le premier pays de production.

| Dimension | Quotas (min – max) |
|---|---|
| Genres | Drame 14–20 %, Comédie 8–13 %, Thriller 7–11 %, Action 6–10 %, SF 6–9 %, Animation 6–9 %, Horreur 5–8 %, Crime 4–7 %, Romance 4–7 %, Aventure 3–6 %, Fantastique 3–5 %, Mystère 2–4 %, Guerre 2–4 %, Histoire / Western / Musique 1,5–3 %, Famille 1–3 %, Documentaire 1–2,5 % |
| Décennies | avant 1950 : 2–5 %, 1950s 4–7 %, 1960s 5–8 %, 1970s 7–10 %, 1980s 8–11 %, 1990s 11–14 %, 2000s 14–18 %, 2010s 20–26 %, 2020s 8–13 % |
| Langues | anglais 38–55 %, français 8–14 %, japonais 5–9 %, espagnol 4–7 %, coréen 3–6 %, italien 3–6 %, allemand 2–5 %, hindi 2–4 %, chinois 2–5 %, autres 6–14 % |
| Pays | États-Unis 30–42 %, France 8–14 %, Royaume-Uni 6–10 %, Japon 5–9 %, Corée 3–6 %, Italie 3–6 %, Allemagne / Espagne 2–5 %, Inde 2–4 %, Canada 1–3 %, autres 8–18 % |

**Comment l'algorithme choisit** : les 142 films actuels sont gardés d'office. Ensuite, à chaque tour, on prend le film dont `qualité × (1 + besoin)` est le plus grand, où le *besoin* mesure à quel point ses cases (genre, décennie, langue, pays) sont encore sous leur minimum. Un film n'est jamais pris si l'une de ses cases a atteint son maximum. Le résultat est déterministe : mêmes données → même catalogue.

## 5. Sécurité et reprise

- La clé `TMDB_API_KEY` est lue **uniquement** dans l'environnement (ou le `.env` local, ignoré par Git). Elle n'est jamais écrite, affichée ni journalisée, et n'apparaît pas dans les messages d'erreur (testé).
- Tout est écrit dans `data_pipeline/data/catalog_phase2/` ; l'outil n'importe ni la base ni le backend et ne modifie ni `movies_seed.json` ni `backend/data/watch_providers.json`.
- Reprise : la collecte est enregistrée après chaque requête, les détails tous les 25 films et en cas d'erreur (écriture atomique). Relancer la même commande ne redemande rien de ce qui est déjà en cache.

## 6. Fichiers

| Fichier | Rôle |
|---|---|
| `data_pipeline/catalog_builder/settings.py` | quotas, critères, limites de requêtes |
| `.../tmdb_client.py` | client TMDb sûr (clé protégée, nouvelles tentatives, 404 distinct) |
| `.../collect.py`, `rules.py`, `selection.py`, `report.py`, `validate.py`, `storage.py`, `__main__.py` | les étapes décrites ci-dessus |
| `data_pipeline/tests/test_catalog_builder.py` | tests avec un TMDb simulé |
| `data_pipeline/data/catalog_phase2/current_catalog_snapshot.json` | instantané des 142 films (genres, notes) |
| `data_pipeline/data/catalog_phase2/AUDIT_CATALOGUE_ACTUEL.md` | déséquilibres actuels |

Produits par la vraie collecte (même dossier) : `selection.json`, `exclusions.json`, `watch_providers.candidate.json` (même format que `backend/data/watch_providers.json`, région FR), `RAPPORT_SELECTION.md`. Le dossier `cache/` (réponses brutes) n'est pas versionné.

## 7. Lancer l'outil (sur ton PC)

```bash
export TMDB_API_KEY=...            # PowerShell : $env:TMDB_API_KEY="..."  (ou .env local)
python -m data_pipeline.catalog_builder audit-current   # hors ligne
python -m data_pipeline.catalog_builder all             # ≈ 2 600 requêtes, reprenable
python -m data_pipeline.catalog_builder validate
```

Après la collecte : `selection.json`, `movies_seed.candidate.json` (format de `movies_seed.json`), `run_log.json` (requêtes, durée, erreurs) et `RAPPORT_TECHNIQUE.md` sont aussi produits. Un verrou (`cache/collect.lock`) empêche deux collectes simultanées.

## 8. Prochaines étapes pour arriver à 1 000 films

1. ~~Collecte réelle~~ : faite le 18/12/2026 (2 356 requêtes, ≈ 18 min, 0 erreur).
2. Relecture de `RAPPORT_SELECTION.md` ; ajustement éventuel des quotas dans `settings.py`, puis `select` (hors ligne, instantané).
3. **Phase 3 (non faite, à valider)** : import des ~860 nouveaux films dans une base de test (affiches, couleurs, tags d'ambiance, vecteurs), contrôle des performances, puis décision de mise en production.

## 9. Limites connues

- Résultat réel : Action (genre principal) 38 pour un minimum de 60, Animation 59 pour 60. Action reste présent dans 239 films comme genre secondaire.
- Cinéma arabe et algérien quasi absent (1 film en arabe, 0 film algérien) : avec le seuil de 300 votes, TMDb ne propose que 5 films en arabe et presque aucun film algérien. Les inclure demande une décision éditoriale (quota dédié ou seuil abaissé pour ces cinématographies).
- Les catégories des 858 nouveaux films sont proposées automatiquement à partir du genre (`category_auto: true`) et doivent être relues.
- Une présélection de 1 800 films pour ≈ 858 places laisse ≈ 2 candidats par place, avant filtres de détails ; si trop de films sont écartés, augmenter `SHORTLIST_SIZE` puis relancer `enrich` (seuls les nouveaux films sont demandés).
- Le genre principal « le plus rare » est un choix de comptage, pas une classification de TMDb.
- Les tags d'ambiance, couleurs et vecteurs des nouveaux films ne sont pas générés ici (phase 3).
