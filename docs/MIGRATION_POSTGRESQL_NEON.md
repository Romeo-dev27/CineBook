# Migration SQLite → PostgreSQL (Neon)

Pourquoi : sur Render Free, le disque est éphémère, donc la base SQLite (et les comptes) peut
disparaître à chaque redémarrage. PostgreSQL hébergé par Neon (offre gratuite) garde les données.

Le code accepte les deux bases : **sans `DATABASE_URL`, rien ne change** (SQLite).

## 1. Créer la base Neon (une seule fois, par toi)

1. Compte sur neon.com (aucune carte bancaire demandée pour l'offre Free).
2. Nouveau projet, **région AWS Europe (Frankfurt)** : la même que Render (`frankfurt`).
3. Dans « Connect », copie deux adresses :
   - **Pooled** (le nom contient `-pooler`) : pour l'application sur Render ;
   - **Direct** (sans `-pooler`) : pour les opérations ponctuelles (seed, migration) depuis ton PC.
4. Garde ces URL secrètes : jamais dans Git, jamais dans le chat. Format :
   `postgresql://utilisateur:motdepasse@ep-xxxx-pooler.eu-central-1.aws.neon.tech/neondb?sslmode=require`
   (`postgres://` est aussi accepté ; le code le convertit pour le pilote psycopg v3).

## 2. Préparer et tester depuis ton PC (rien n'est déployé)

```bash
pip install -r backend/requirements.txt
# PowerShell : $env:DATABASE_URL="postgresql://...direct..."
export DATABASE_URL='postgresql://...adresse DIRECTE...'

python backend/seed_db.py                       # crée les tables + 1 000 films (rejouable sans doublon)
python backend/migrate_data.py import --source cinebook.db --dry-run   # simulation : rien n'est écrit
python backend/migrate_data.py import --source cinebook.db             # vraie copie, sauvegarde SQLite vérifiée avant
python backend/migrate_data.py verify --source cinebook.db             # comparaison finale
```

`import` copie `users`, `watchlist_items` (favoris compris) et `viewing_history` en gardant les ids,
les mots de passe hashés (jamais recalculés), les rôles et les dates, puis recale les compteurs d'ids
PostgreSQL. Il refuse de s'exécuter si ces tables ne sont pas vides, et s'arrête sur toute table ou
colonne inconnue. La sauvegarde est écrite dans `backups/` (ignoré par Git) avec son SHA-256.

Si la base de production ne contient que des comptes de test, tu peux sauter l'import : le seed seul
suffit, et les comptes se recréent par l'inscription.

## 3. Bascule (par toi, après validation)

Dans Render → service → Environment : ajouter `DATABASE_URL` = adresse **pooled**, puis redéployer
manuellement. Facultatif : `HEALTH_DB_TOKEN` (valeur aléatoire) pour utiliser `/health/db`.

Contrôles : `/health` répond sans toucher à la base ; `/health/db` (en-tête `X-Health-Token`) montre
`"database": "connected"` et 1 000 films ; inscription, connexion, favori, redémarrage manuel du service,
reconnexion.

## 4. Retour arrière

- **Rien de nouveau créé depuis la bascule** : supprimer `DATABASE_URL` sur Render et redéployer (retour à SQLite).
- **Des comptes ont été créés depuis** : les exporter avant de revenir en arrière :
  ```bash
  export DATABASE_URL='postgresql://...direct...'
  python backend/migrate_data.py export --output cinebook_retour.db
  ```
  Le fichier est une base SQLite complète (catalogue + toutes les données utilisateur, anciennes et nouvelles),
  vérifiée ligne par ligne. Il ne remplace jamais un fichier existant. Pour l'utiliser en local : le copier
  en `cinebook.db` à la racine et retirer `DATABASE_URL`.
- La sauvegarde `backups/…` reste l'état exact de la base avant migration.

## 5. À savoir sur Neon Free

- Mise en veille après 5 minutes sans requête : la première requête suivante prend environ une seconde.
  Le pool de connexions teste chaque connexion avant usage, donc aucune erreur n'est visible.
- 100 heures de calcul par mois : c'est pourquoi `/health` (appelé en continu par Render) ne fait plus
  aucune requête SQL.
- 1 Go de stockage : le catalogue en utilise très peu.

## 6. Tester en local avec PostgreSQL

```bash
# base PostgreSQL locale dont le nom contient « test » (le garde-fou refuse toute autre base)
CINEBOOK_TEST_DATABASE_URL=postgresql://utilisateur@127.0.0.1:5432/cinebook_test pytest backend
```
Sans cette variable, les tests utilisent SQLite comme avant.
