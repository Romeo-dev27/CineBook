# Séries TV dans CineBook

CineBook est une plateforme **mixte films + séries**. Ce document décrit l'architecture,
le modèle de données, la procédure d'importation, la configuration TMDb et les tests.

## 1. Principe : une seule table, deux types

Les favoris, l'historique, les vecteurs de recommandation et les palettes de couleurs pointent
tous vers `movies.id`. Plutôt que de dupliquer cette mécanique, une série est une ligne de la
table `movies` avec `media_type = 'tv'`. Aucun contrat d'API existant ne change : les champs
sont **ajoutés**, jamais renommés ni supprimés.

### Pas de collision d'identifiants

Les numéros TMDb des films et des séries se recoupent (le numéro `1396` existe dans les deux).

| Type | `movies.id` | `movies.tmdb_id` |
|------|-------------|------------------|
| Film | numéro TMDb (inchangé) | même numéro |
| Série | `100 000 000 + numéro TMDb` | numéro TMDb réel |

L'unicité est garantie par l'index unique `uq_movies_media_type_tmdb_id (media_type, tmdb_id)` :
un même numéro peut exister **une fois comme film et une fois comme série**, jamais deux fois
dans le même type. Réimporter une série ne crée donc pas de doublon.

## 2. Modèle de données

Colonnes ajoutées à `movies` (toutes facultatives sauf `media_type`) :

| Colonne | Rôle |
|---------|------|
| `media_type` | `movie` (défaut) ou `tv` |
| `tmdb_id` | identifiant TMDb réel |
| `original_language` | langue originale (`en`, `fr`, `ja`…) |
| `first_air_date` | date de première diffusion `AAAA-MM-JJ` (`year` en reprend l'année) |
| `number_of_seasons`, `number_of_episodes` | tailles de la série |
| `status` | `Returning Series`, `Ended`… |
| `seasons` | JSON : `[{season_number, name, episode_count, air_date}]` |

Nouvelle table `catalog_import_jobs` : progression des imports en masse (statut, compteurs,
message). Elle est en base et non en mémoire car le serveur lance plusieurs processus.

Titre, synopsis, affiche, image de fond, note, votes et popularité réutilisent les colonnes
existantes. Les genres de séries TMDb (« Sci-Fi & Fantasy », « Kids »…) sont ramenés au
vocabulaire des films (`taxonomy.TV_GENRE_MAP`) pour que filtres et recommandations restent communs.

### Migration (sûre et rejouable)

`migrations.py` (`_migrate_series_columns`) s'exécute au démarrage, SQLite **et** PostgreSQL :

- `ALTER TABLE movies ADD COLUMN …` uniquement si la colonne manque (`IF NOT EXISTS` sous PostgreSQL) ;
- les films existants reçoivent `media_type = 'movie'` et `tmdb_id = id` ;
- aucune ligne n'est supprimée, aucun compte ni favori n'est touché.

**Retour en arrière** (si jamais nécessaire, à exécuter à la main). Procédure testée sur une base
PostgreSQL 16 jetable : après les deux étapes, les films (id, titre, année, note, rythme), les comptes et
les favoris de films sont strictement identiques à l'état d'avant la migration.

0. **Toujours d'abord** une sauvegarde (`pg_dump -Fc`, ou un export/branche Neon). Elle permet de tout restaurer.
1. *Étape A, retirer seulement les séries* (le schéma reste, les films ne sont pas touchés) :
   `DELETE FROM movies WHERE media_type = 'tv';`
   Les favoris et l'historique **portant sur des séries** disparaissent avec elles (suppression en cascade) ;
   ceux des films sont conservés. Vérifier avant avec
   `SELECT count(*) FROM movies WHERE media_type = 'tv';` (et jamais de `DELETE` sans `WHERE`).
2. *Étape B, annuler la migration du schéma* (uniquement si plus aucune série n'existe) :

```sql
DELETE FROM movies WHERE media_type = 'tv';          -- supprime les séries (cascade : favoris, historique, vecteurs)
DROP INDEX IF EXISTS uq_movies_media_type_tmdb_id;
DROP TABLE IF EXISTS catalog_import_jobs;
-- Puis, si l'on veut aussi retirer les colonnes (PostgreSQL) :
ALTER TABLE movies DROP COLUMN media_type, DROP COLUMN tmdb_id, DROP COLUMN original_language,
  DROP COLUMN first_air_date, DROP COLUMN number_of_seasons, DROP COLUMN number_of_episodes,
  DROP COLUMN status, DROP COLUMN seasons;
```

Les films ne sont jamais concernés. Faire une sauvegarde (export Neon) avant toute opération destructive.

**Note PostgreSQL local** : le serveur doit être réglé sur le fuseau UTC (`timezone = 'UTC'`, comme Neon).
Sur un PostgreSQL local réglé sur un autre fuseau, les jetons de connexion peuvent être refusés (401) car
`created_at` est comparé à l'heure UTC du jeton (problème antérieur aux séries, sans effet sur Neon).

## 3. API

| Route | Changement |
|-------|-----------|
| `GET /api/movies`, `GET /api/movies/count` | paramètre `media_type=movie\|tv\|all` (défaut : tout). `total` = nombre de titres du type demandé |
| `GET /api/movies/{id}` | `media_type`, `tmdb_id`, et pour une série `number_of_seasons`, `number_of_episodes`, `status`, `seasons`, `first_air_date`, `original_language` |
| `POST /api/recommend` | paramètre `media_type` (absent = films **et** séries) ; chaque suggestion porte son `media_type` |
| Favoris, historique | inchangés : ils manipulent l'`id` interne, valable pour les deux types |
| `GET /api/admin/tmdb/search?media_type=tv` | recherche de séries sur TMDb |
| `POST /api/admin/movies/import-tmdb` | `media_type: "tv"` importe **une** série |
| `POST /api/admin/catalog/import` | ajoute `quantity` (1 à 500) nouveaux titres, `media_type` = `movie` ou `tv` (ADMIN, réponse 202, 409 si un import est déjà en cours, 422 si la quantité est invalide) |
| `GET /api/admin/catalog/import/latest` | progression du dernier import, films ou séries |
| `POST /api/admin/series/import` | ancien import « jusqu'à `target` séries au total » (2 000 au plus), conservé pour compatibilité ; l'interface ne l'utilise plus |
| `GET /api/admin/series/import/latest` | progression du dernier import de séries |
| `GET /api/admin/overview` | ajoute `total_series` ; `total_movies` ne compte plus que les films |

## 4. Importer des titres en masse

Deux façons, une seule boucle d'import (`series_service.run_import_job`, qui réutilise les imports unitaires de `catalog_service`).

**Interface ADMIN** : tableau de bord → carte « Ajouter des titres (TMDb) » : films ou séries, puis +10, +100
ou une quantité libre (500 au maximum **par opération**, sans limite sur la taille du catalogue).
La quantité demandée compte seulement les **nouveaux** titres (`catalog_import_service.py`) : TMDb est parcouru
des titres les plus votés aux moins votés, page par page, et ceux déjà présents sont ignorés. TMDb refuse les
pages au-delà de la 500ᵉ (10 000 titres) : la recherche repart alors du nombre de votes atteint
(`vote_count.lte`). Seul critère d'arrêt : 10 votes minimum, un seuil de qualité (`MIN_VOTES`).
Un titre retiré du catalogue par un administrateur peut être proposé de nouveau par un import en masse.
La barre de progression indique les titres ajoutés, déjà présents et en erreur.
Sur l'hébergement gratuit, le serveur peut s'endormir : l'import est alors marqué
« interrompu » (après 5 minutes sans signe de vie) et un bouton *Reprendre* propose la quantité restante.

**Ligne de commande** (recommandé pour les 1 000 séries, plus fiable qu'un serveur gratuit) :

```bash
python backend/import_series.py --plan                 # affiche les critères, sans rien écrire
python backend/import_series.py --target 1000          # importe jusqu'à 1 000 séries au total
python backend/import_series.py --target 1000 --no-palette   # plus rapide, sans analyse des couleurs
```

Il lit `DATABASE_URL` et `TMDB_API_KEY` dans le `.env`. Pour alimenter la base de production, utiliser
l'URL Neon **uniquement après avoir décidé de publier** (l'opération n'ajoute que des lignes).

### Sélection des séries (ligne de commande)

`series_service.SELECTION_PLAN` enchaîne des critères `/discover/tv` avec un quota chacun :
classiques les mieux notées, populaires, récentes (depuis 2022), anciennes (avant 2005),
animation, documentaires, policier, comédie, SF/fantasy, mystère, et des séries françaises,
japonaises, coréennes, espagnoles, allemandes, italiennes, turques, indiennes, chinoises,
portugaises et nordiques. Un dernier critère « complément » comble le total.
Sont écartées : séries sans affiche ni synopsis, talk-shows et journaux télévisés, doublons.

### Fiabilité

- **Idempotent** : une série déjà présente est comptée « déjà présente » sans appel TMDb de détail.
- **Reprenable** : chaque série est enregistrée dès son import ; relancer reprend sans rien refaire.
- **Borné** : arrêt dès que le catalogue contient `target` séries (même si TMDb a changé entre-temps).
- **Limites TMDb** : le client réessaie (au plus 4 fois) sur `429` en respectant `Retry-After` et sur
  les erreurs 5xx ; 10 échecs consécutifs ou une clé refusée arrêtent l'import proprement (statut « failed »).
- **Sécurité** : la clé TMDb ne figure jamais dans les messages renvoyés ou journalisés.

## 5. Configuration TMDb

Clé gratuite sur https://www.themoviedb.org/settings/api, à placer dans `TMDB_API_KEY`
(`.env` en local, variable d'environnement Render en production). Coût : 0 €. Attribution TMDb inchangée.

## 6. Lancer et tester

```bash
python -m pytest backend/tests/test_series.py -q   # tests dédiés aux séries (réseau bloqué, TMDb simulé)
python -m pytest -q                                 # toute la suite backend
cd frontend && flutter test && flutter analyze      # tests et analyse Flutter
```
