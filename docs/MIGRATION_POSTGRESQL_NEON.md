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
   `postgresql://<UTILISATEUR>:<MOT_DE_PASSE>@ep-xxxx-pooler.eu-central-1.aws.neon.tech/neondb?sslmode=require`
   (`postgres://` est aussi accepté ; le code le convertit pour le pilote psycopg v3).

## 2. Préparer et tester depuis ton PC (rien n'est déployé)

```bash
pip install -r backend/requirements.txt
# PowerShell : $env:DATABASE_URL="postgresql://...direct..."
export DATABASE_URL='postgresql://...adresse DIRECTE...'

python backend/seed_db.py                       # crée les tables + 1 000 films (rejouable sans doublon ; n'écrase jamais un film existant)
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

Contrôles : `/health` répond sans toucher à la base (`"database": "not_checked"`) ; `/health/db` (en-tête
`X-Health-Token`, jeton défini par `HEALTH_DB_TOKEN`) montre `"database": "connected"` et 1 000 films ; inscription, connexion, favori, redémarrage manuel du service,
reconnexion.

## 4. Retour arrière

⚠️ **Le disque d'un service Render Free est éphémère.** Il repart vide à chaque redémarrage ou
redéploiement, et les fichiers `*.db` ne sont pas dans Git. **Supprimer `DATABASE_URL` ne suffit donc
pas** : l'application redémarre sur une SQLite neuve, avec les 1 000 films reconstruits par le seed mais
**sans aucun des comptes** qui étaient dans PostgreSQL, et elle les perd de nouveau au redémarrage suivant.
Ce n'est pas un retour arrière, seulement un retour à la situation d'origine, sans les données.

Procédure complète, dans cet ordre :

1. **Exporter PostgreSQL d'abord** (tant que `DATABASE_URL` est encore active) :
   ```bash
   export DATABASE_URL='postgresql://...adresse DIRECTE...'
   python backend/migrate_data.py export --output cinebook_retour.db
   ```
   Le fichier est une base SQLite complète (catalogue + données utilisateur anciennes et nouvelles), vérifiée
   ligne par ligne. Il ne remplace jamais un fichier existant.
2. **Mettre ce fichier à l'abri sur un stockage persistant** (ton PC, un disque externe, un stockage cloud
   à toi). Ne le laisse pas sur Render : il disparaîtrait. Garde aussi la sauvegarde `backups/…` faite avant
   la migration. Ne rien supprimer côté Neon tant que ces fichiers ne sont pas contrôlés.
3. **Seulement ensuite**, reconfigurer l'application : retirer `DATABASE_URL` sur Render et redéployer à la
   main. Elle repart sur une SQLite vide de comptes (catalogue reconstruit par le seed).
4. Pour retrouver les comptes **en local**, copier `cinebook_retour.db` en `cinebook.db` à la racine du dépôt
   et ne pas définir `DATABASE_URL`. Pour les retrouver **en production**, il faudrait un stockage persistant
   pour SQLite, que l'offre gratuite de Render n'offre pas : la solution durable reste PostgreSQL.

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
