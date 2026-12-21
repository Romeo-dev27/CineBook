# 🚀 Guide de Déploiement en Production — CineBook

Ce guide détaille la mise en ligne complète du projet CineBook :
- **Backend API (FastAPI)** sur **Render**, avec une base **PostgreSQL hébergée par Neon**
- **Frontend Client (Flutter Web)** sur **Vercel**

Les déploiements sont **manuels** (Render : `autoDeployTrigger: "off"` dans `render.yaml`) : rien
n'est publié automatiquement par un push ou une fusion de pull request.

---

## 🏗️ 1. Architecture de Déploiement

```
                   ┌──────────────────────────────────────────────┐
                   │               UTILISATEUR                    │
                   └──────────────────────┬───────────────────────┘
                                          │
                   ┌──────────────────────┴───────────────────────┐
                   │                                              │
                   ▼ (HTTPS)                                      ▼ (HTTPS / API)
┌──────────────────────────────────────┐       ┌──────────────────────────────────────┐
│        VERCEL (Edge CDN)             │       │         RENDER (Web Service)         │
│  • Frontend Flutter Web              │──────▶│  • FastAPI Python 3.12 Backend       │
│  • build/web (HTML5 / CanvasKit)     │       │  • Moteur Cosinus Pondéré (NumPy)    │
│  • Single Page App (SPA Rewrites)    │       │  • Recommandation de films et séries │
│  • Routing & Caching mondial         │       │  • Auth JWT (Bearer, sans cookie)    │
└──────────────────────────────────────┘       └──────────────────┬───────────────────┘
                                                                      │ (SQL, TLS)
                                                                      ▼
                                               ┌──────────────────────────────────────┐
                                               │   NEON (PostgreSQL, offre gratuite)  │
                                               │  • comptes, favoris, historique      │
                                               │  • catalogue films et séries         │
                                               └──────────────────────────────────────┘
```

> En local et dans les tests, l'application utilise SQLite (aucune configuration). La production
> utilise PostgreSQL via la variable `DATABASE_URL`. Le catalogue de production
> (1 002 films et 982 séries, relevé du 21/12/2026 sur `/api/movies/count`) est plus grand que
> les 1 000 films de base livrés dans le dépôt : les séries ont été importées ensuite
> ([docs/SERIES_TV.md](./docs/SERIES_TV.md)).

---

## 🐍 2. Déploiement du Backend sur Render

Render héberge l'API FastAPI (offre gratuite, certificat HTTPS inclus). Il ne conserve pas de
données : les données durables vivent dans Neon (voir l'étape 2).

Le backend en production est **https://cinebook-backend-plpt.onrender.com** (base de l'API :
`https://cinebook-backend-plpt.onrender.com/api`). Ses réglages vivent dans le tableau de bord
Render et ne peuvent pas être vérifiés depuis le dépôt.

Les options ci-dessous servent à créer un **nouveau** service.

### Option A : Déploiement automatique via `render.yaml`

> ⚠️ `render.yaml` nomme le service `cinebook-api`, ce qui ne correspond pas au service en
> production. Vérifiez le tableau de bord avant d'appliquer un Blueprint. `render.yaml` ne
> déclare pas non plus `CORS_ALLOW_ORIGINS`, à ajouter à la main (voir étape 2 plus bas).

1. Pousse ton code sur ton dépôt GitHub (branche `main`).
2. Rends-toi sur [dashboard.render.com](https://dashboard.render.com).
3. Clique sur **"New +"** puis sélectionne **"Blueprint"**.
4. Connecte ton dépôt GitHub `CineBook` : Render détectera automatiquement le fichier [`render.yaml`](./render.yaml).
5. Clique sur **"Apply"** : Render installe les dépendances et lance le peuplement du catalogue de base (`build.sh`, rejouable sans doublon), puis `start.sh` le complète le catalogue de base si la base est vide ou incomplète (`seed_if_empty`, sans jamais supprimer de données) et démarre Uvicorn avec 2 workers. Sans `DATABASE_URL`, le service utiliserait une SQLite éphémère : **définissez d'abord `DATABASE_URL`** (étape 2).

### Option B : Déploiement manuel via Web Service
1. Sur Render, clique sur **"New +"** -> **"Web Service"**.
2. Choisis ton dépôt GitHub `CineBook`.
3. Configure les champs suivants :
   - **Name** : le nom de ton service (il détermine son URL)
   - **Language / Runtime** : `Python 3`
   - **Region** : `Frankfurt (EU Central)`
   - **Branch** : `main`
   - **Build Command** : `bash ./build.sh`
   - **Start Command** : `bash ./start.sh`
4. Dans **Environment Variables**, ajoute :
   - `PYTHON_VERSION` = `3.12.8`
   - `PYTHONPATH` = `.`
   - `JWT_SECRET` = `(génère une clé secrète aléatoire de 32 caractères)`
   - `DATABASE_URL` = adresse **pooled** de la base Neon (secret, voir l'étape 2)
   - `CORS_ALLOW_ORIGINS` = l'adresse de ton frontend Vercel (voir l'étape 2)
5. Clique sur **"Create Web Service"**.
6. Une fois le déploiement terminé, teste ton API en ouvrant :
   - `https://<ton-service>.onrender.com/health`, qui doit renvoyer
     `{"status": "healthy", "database": "not_checked"}`
     (production : https://cinebook-backend-plpt.onrender.com/health).
     Cette route **ne fait aucune requête SQL** : elle prouve seulement que le serveur répond. C'est
     voulu, car Render l'appelle en continu et chaque requête garderait une base Neon éveillée
     (offre gratuite limitée à 100 h de calcul par mois). Le frontend ne lit que `status`.
   - `https://<ton-service>.onrender.com/health/db` : diagnostic qui interroge **réellement** la base
     (`{"status": "healthy", "database": "connected", "dialect": "postgresql", "indexed_movies": <nombre de titres>}`).
     Il est protégé : définis la variable `HEALTH_DB_TOKEN` sur Render (valeur aléatoire longue) et
     envoie-la dans l'en-tête `X-Health-Token`. Sans `HEALTH_DB_TOKEN`, la route renvoie 404 en
     production ; avec un jeton absent ou faux, elle renvoie aussi 404. Réponse 503 si la base est
     injoignable. À utiliser à la main, jamais comme « Health Check Path » de Render.

La documentation Swagger (`/docs`) est **désactivée en production** et renvoie 404. Elle reste
disponible en local.

---

## 🌐 3. Déploiement du Frontend Flutter Web sur Vercel

Vercel offre une vitesse de chargement optimale grâce à son réseau mondial Edge.

> ⚠️ **L'image de build Vercel n'embarque pas le SDK Flutter.** Le Build Command ne doit
> donc ** jamais** être `flutter build web --release` : c'est `frontend/build.sh` qui
> installe le SDK (1.6 Go) puis compile. `vercel build` retournerait
> `flutter: command not found` (code 127).

### Étape 1 : Récupérer l'URL de ton Backend Render
L'URL de l'API en production est `https://cinebook-backend-plpt.onrender.com/api`.

### Étape 2 : Variables d'environnement côté Render
Dans **Render → Service → Environment** :

| Variable | Valeur | Rôle |
|---|---|---|
| `JWT_SECRET` | 32+ caractères aléatoires | **Obligatoire** : sans elle, le backend refuse de démarrer sur Render |
| `DATABASE_URL` | adresse **pooled** de la base Neon (`postgresql://…-pooler…?sslmode=require`) | **Obligatoire en production** : sans elle, l'application utilise une SQLite sur le disque éphémère de Render et **perd les comptes** à chaque redémarrage. C'est un secret : jamais dans Git, jamais dans un chat |
| `TMDB_API_KEY` | ta clé TMDb | Optionnelle : lien « Critiques sur IMDb » des fiches et import administrateur. Les plateformes de streaming viennent d'un fichier local, sans appel TMDb. Sans clé, ces deux fonctions sont simplement indisponibles |
| `HEALTH_DB_TOKEN` | valeur aléatoire longue | Optionnelle : active le diagnostic `/health/db` (voir plus haut) |
| `ENABLE_DOCS` | `1` | Optionnelle : réactive Swagger (`/docs`) en production, déconseillé |
| `CORS_ALLOW_ORIGINS` | `https://ton-projet.vercel.app` | **Obligatoire** : sans elle, aucun navigateur ne peut appeler l'API |

Laisser `TRUSTED_PROXY_IPS` et `FORWARDED_ALLOW_IPS` non définies : elles changent la façon
dont la limitation des connexions identifie le client.

### Limites des offres gratuites
- **Render** : le service se met en veille sans trafic et met du temps à se réveiller. Son disque
  est éphémère : tout fichier local (SQLite, imports) disparaît à chaque redéploiement ou
  redémarrage. Les données des utilisateurs ne sont donc **pas** sur Render mais dans Neon.
  Seuls les compteurs de limitation de débit, gardés dans un petit fichier temporaire, repartent
  de zéro à chaque redémarrage.
- **Neon** : la base se met en veille après 5 minutes sans requête (la première requête suivante
  prend environ une seconde) et l'offre gratuite offre 100 heures de calcul par mois et 1 Go de
  stockage. C'est pourquoi `/health`, appelé en continu par Render, ne touche pas la base.
- Render n'a pas de shell sur l'offre gratuite. Pour créer ou promouvoir un administrateur, lancez
  `python backend/promote_admin.py --email admin@example.com --create` **depuis votre poste**, avec
  `DATABASE_URL` pointant vers la base PostgreSQL (adresse directe). L'outil refuse toute base
  non PostgreSQL. C'est une opération sur la base de production : à faire volontairement, avec
  une sauvegarde Neon récente.
- Le `Dockerfile` du dépôt n'est **pas** utilisé par Render ni Vercel : la production passe par
  `build.sh` et `start.sh`.

### Étape 3 : Créer le projet Vercel
1. [vercel.com](https://vercel.com) → **Add New... → Project** → importe `CineBook`.
2. Régler **Root Directory** sur `frontend`. Vercel y lit [`frontend/vercel.json`](./frontend/vercel.json),
   qui fixe déjà les valeurs suivantes (elles priment sur celles du tableau de bord) :
   - **Framework** : aucun (`Other`)
   - **Install Command** : `:`
   - **Build Command** : `bash ./build.sh`
   - **Output Directory** : `build/web`

   Le même fichier définit la réécriture SPA et les en-têtes de sécurité (dont la CSP).
3. **Settings → Environment Variables** :
   - `API_URL` = `https://cinebook-backend-plpt.onrender.com/api` — **obligatoire**, le build échoue sans lui
     (il évite ainsi de livrer une app pointant sur `127.0.0.1`).
4. **Deploy**. Le premier build est long (téléchargement du SDK Flutter 3.38.5).
5. Ajouter le domaine Vercel obtenu à `CORS_ALLOW_ORIGINS` sur Render.

La branche de production et le domaine sont des réglages du tableau de bord Vercel, non
visibles dans le dépôt.

### Note sur le cache
`build.sh` compile avec `--pwa-strategy=none` : le service worker Flutter ne retient pas
l'ancienne version, ce qui évite un déploiement invisible après un `flutter build`.


---

## 🧪 4. Vérifications avant déploiement

```powershell
# Depuis la racine du dépôt (SQLite temporaire, sans réseau ni clé API)
python -m pytest

# Facultatif : tests PostgreSQL, sur une base LOCALE dont le nom contient « test »
$env:CINEBOOK_TEST_DATABASE_URL="postgresql://utilisateur@127.0.0.1:5432/cinebook_test"; python -m pytest

# Frontend
cd frontend
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn --no-tree-shake-icons --pwa-strategy=none --dart-define=API_URL=https://cinebook-backend-plpt.onrender.com/api
```

Derniers résultats vérifiés (21/12/2026, `main` au commit `71548df` + la PR P2) : backend **380 réussis et 3 ignorés**
sur SQLite (les 3 ignorés sont les tests PostgreSQL), **382 réussis et 1 ignoré** sur PostgreSQL 16
local ; Flutter 3.38.5 : `flutter analyze` sans problème et **240 tests réussis**. Ces nombres
évoluent avec le code : voir [README.md](./README.md#6-vérifier-linstallation-optionnel).

Ces vérifications ne contactent jamais la base de production : les tests utilisent SQLite ou une
base PostgreSQL de test locale.

Ne déployez pas le dossier `build/web` seul avec la CLI Vercel : il ne contient pas
`vercel.json`, donc ni la réécriture SPA ni les en-têtes de sécurité.

---

## ✅ 5. Points à contrôler avant une mise en production

- [ ] `JWT_SECRET`, `DATABASE_URL` (Neon, adresse pooled) et `CORS_ALLOW_ORIGINS` définis sur Render.
- [ ] `API_URL` défini sur Vercel.
- [ ] Ancienne clé TMDb révoquée (elle figure dans l'historique Git) ; la nouvelle, si utilisée,
      définie comme variable `TMDB_API_KEY` sur Render.

Sauvegarde et retour arrière de la base : voir
[docs/MIGRATION_POSTGRESQL_NEON.md](./docs/MIGRATION_POSTGRESQL_NEON.md). Ne supprimez jamais
`DATABASE_URL` sur Render pour « revenir en arrière » sans avoir exporté la base : l'application
redémarrerait sur une SQLite vide.

> Ce guide décrit ce que le dépôt permet de vérifier. Les réglages réels de Render, Vercel et Neon
> (variables, branche de production, domaine) vivent dans leurs tableaux de bord et ne sont pas
> visibles ici : contrôlez-les à cet endroit avant tout déploiement.
