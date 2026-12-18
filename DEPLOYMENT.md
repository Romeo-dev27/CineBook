# 🚀 Guide de Déploiement en Production — CineBook

Ce guide détaille la mise en ligne complète du projet CineBook :
- **Backend API (FastAPI + SQLite)** sur **Render**
- **Frontend Client (Flutter Web)** sur **Vercel**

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
│  • Single Page App (SPA Rewrites)    │       │  • Base SQLite locale (1 000 films)    │
│  • Routing & Caching mondial         │       │  • Auth JWT (compatible Supabase)    │
└──────────────────────────────────────┘       └──────────────────────────────────────┘
```

---

## 🐍 2. Déploiement du Backend sur Render

Render permet d'héberger gratuitement notre API FastAPI avec redémarrage automatique et certificat SSL HTTPS inclus.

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
5. Clique sur **"Apply"** : Render installe les dépendances, peuple la base de données SQLite via `seed_db.py`, et démarre Uvicorn !

### Option B : Déploiement manuel via Web Service
1. Sur Render, clique sur **"New +"** -> **"Web Service"**.
2. Choisis ton dépôt GitHub `CineBook`.
3. Configure les champs suivants :
   - **Name** : le nom de ton service (il détermine son URL)
   - **Language / Runtime** : `Python 3`
   - **Region** : `Frankfurt (EU Central)`
   - **Branch** : `main`
   - **Build Command** : `bash ./build.sh` (ou `pip install -r backend/requirements.txt && python -m backend.seed_db`)
   - **Start Command** : `bash ./start.sh` (ou `uvicorn backend.main:app --host 0.0.0.0 --port $PORT --workers 2`)
4. Dans **Environment Variables**, ajoute :
   - `PYTHON_VERSION` = `3.12.8`
   - `PYTHONPATH` = `.`
   - `JWT_SECRET` = `(génère une clé secrète aléatoire de 32 caractères)`
5. Clique sur **"Create Web Service"**.
6. Une fois le déploiement terminé, teste ton API en ouvrant :
   - `https://<ton-service>.onrender.com/health`, qui doit renvoyer
     `{"status": "healthy", "database": "not_checked"}`
     (production : https://cinebook-backend-plpt.onrender.com/health).
     Cette route **ne fait aucune requête SQL** : elle prouve seulement que le serveur répond. C'est
     voulu, car Render l'appelle en continu et chaque requête garderait une base Neon éveillée
     (offre gratuite limitée à 100 h de calcul par mois). Le frontend ne lit que `status`.
   - `https://<ton-service>.onrender.com/health/db` : diagnostic qui interroge **réellement** la base
     (`{"status": "healthy", "database": "connected", "dialect": "...", "indexed_movies": 1000}`).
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
| `TMDB_API_KEY` | ta clé (rotivée) | Plateformes de streaming ; sinon repli sur le cache JSON local |
| `CORS_ALLOW_ORIGINS` | `https://ton-projet.vercel.app` | **Obligatoire** : sans elle, aucun navigateur ne peut appeler l'API |

Laisser `TRUSTED_PROXY_IPS` et `FORWARDED_ALLOW_IPS` non définies : elles changent la façon
dont la limitation des connexions identifie le client.

### Limites de l'offre gratuite de Render
- Le service se met en veille sans trafic et met du temps à se réveiller.
- Le disque est éphémère : **comptes, watchlists et films importés sont perdus** à chaque
  redéploiement ou redémarrage. Les 1 000 films sont recréés automatiquement.
- L'offre gratuite n'a pas de shell. La création d'un administrateur
  (`python backend/promote_admin.py --email admin@example.com --create`) se fait donc en local ;
  l'espace d'administration se démontre en local.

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
# Depuis la racine du dépôt
python -m pytest

# Frontend
cd frontend
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn --no-tree-shake-icons --pwa-strategy=none --dart-define=API_URL=https://cinebook-backend-plpt.onrender.com/api
```

Derniers résultats vérifiés en local : **101 tests backend** et **139 tests Flutter** réussis.

Ne déployez pas le dossier `build/web` seul avec la CLI Vercel : il ne contient pas
`vercel.json`, donc ni la réécriture SPA ni les en-têtes de sécurité.

---

## ✅ 5. Points à contrôler avant une mise en production

- [ ] `JWT_SECRET` et `CORS_ALLOW_ORIGINS` définis sur Render.
- [ ] `API_URL` défini sur Vercel.
- [ ] Ancienne clé TMDb révoquée (elle figure dans l'historique Git) ; la nouvelle, si utilisée,
      définie comme variable `TMDB_API_KEY` sur Render.

Limite connue : tant que `DATABASE_URL` ne désigne pas une base PostgreSQL (Neon), les comptes ne
sont pas persistants sur l'offre gratuite de Render (SQLite sur disque éphémère). Procédure de
migration : [docs/MIGRATION_POSTGRESQL_NEON.md](./docs/MIGRATION_POSTGRESQL_NEON.md).
