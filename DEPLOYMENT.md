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

Render héberge l'API FastAPI (offre gratuite, certificat HTTPS inclus). Il ne conserve aucune donnée
durable : les comptes, favoris, historiques et le catalogue vivent dans la base PostgreSQL de Neon.

Le backend en production est **https://cinebook-backend-plpt.onrender.com** (base de l'API :
`https://cinebook-backend-plpt.onrender.com/api`). Ses réglages vivent dans le tableau de bord
Render et ne peuvent pas être vérifiés depuis le dépôt.

Build et démarrage passent par deux scripts du dépôt :

- [`build.sh`](./build.sh) installe seulement les dépendances : **le build n'écrit jamais dans la base** ;
- [`start.sh`](./start.sh) remplit le catalogue **uniquement si la table des films est totalement vide**
  (insertion seule), puis démarre Uvicorn avec **2 workers**. Une base déjà peuplée n'est jamais modifiée :
  les films retirés ou corrigés depuis le dashboard admin restent tels quels ;
- le peuplement est une opération manuelle : `python -m backend.seed_db` (ajoute les films manquants) ;
  `--update-existing` réécrit les films existants et ne doit servir qu'en connaissance de cause.

### 2.1 Variables d'environnement (Render → Service → Environment)

| Variable | Valeur | Rôle |
|---|---|---|
| `PYTHON_VERSION` | `3.12.8` | Version de Python |
| `PYTHONPATH` | `.` | Imports depuis la racine du dépôt |
| `JWT_SECRET` | 32+ caractères aléatoires | **Obligatoire** : sans elle, le backend refuse de démarrer sur Render |
| `DATABASE_URL` | adresse **pooled** de la base Neon (`postgresql://…-pooler…?sslmode=require`) | **Obligatoire en production** (sans elle, l'application retombe sur une SQLite locale, non prévue pour la production). Secret : jamais dans Git ni dans un chat |
| `CORS_ALLOW_ORIGINS` | `https://ton-projet.vercel.app` | **Obligatoire** : sans elle, aucun navigateur ne peut appeler l'API |
| `TMDB_API_KEY` | ta clé TMDb | Optionnelle : lien « Critiques sur IMDb » des fiches et import administrateur. Les plateformes de streaming viennent d'un fichier local. Sans clé, seules ces deux fonctions sont indisponibles |
| `HEALTH_DB_TOKEN` | valeur aléatoire longue | Optionnelle : active le diagnostic `/health/db` |
| `ENABLE_DOCS` | `1` | Optionnelle et déconseillée : réactive Swagger (`/docs`), désactivé en production |

Laisser `TRUSTED_PROXY_IPS` et `FORWARDED_ALLOW_IPS` non définies : elles changent la façon dont la
limitation de débit identifie le client.

### 2.2 Créer un nouveau service

> Ces étapes ne servent qu'à créer un **nouveau** service. Le service en production existe déjà.

**Option A : Blueprint (`render.yaml`)**

> ⚠️ [`render.yaml`](./render.yaml) nomme le service `cinebook-api`, différent du service en
> production, et ne déclare ni `DATABASE_URL` ni `CORS_ALLOW_ORIGINS`.

1. [dashboard.render.com](https://dashboard.render.com) → **New +** → **Blueprint** → dépôt `CineBook`.
2. Ajouter `DATABASE_URL` et `CORS_ALLOW_ORIGINS` (tableau 2.1) avant le premier déploiement.
3. **Apply**.

**Option B : Web Service manuel**

1. **New +** → **Web Service** → dépôt `CineBook`, branche `main`.
2. Runtime `Python 3`, région `Frankfurt (EU Central)`.
3. **Build Command** : `bash ./build.sh` · **Start Command** : `bash ./start.sh`.
4. Ajouter les variables du tableau 2.1, puis **Create Web Service**.

### 2.3 Vérifier le service

- `https://<ton-service>.onrender.com/health` renvoie `{"status": "healthy", "database": "not_checked"}`.
  Cette route **ne fait aucune requête SQL** : Render l'appelle en continu et chaque requête garderait
  la base Neon éveillée. C'est elle qui doit servir de « Health Check Path ».
- `https://<ton-service>.onrender.com/health/db` interroge réellement la base (diagnostic manuel).
  Envoyer le jeton `HEALTH_DB_TOKEN` dans l'en-tête `X-Health-Token`. Réponse :
  `{"status": "healthy", "database": "connected", "dialect": "postgresql", "indexed_movies": <nombre de titres>}`.
  Sans jeton configuré, ou avec un jeton absent ou faux : 404. Base injoignable : 503.
- `/docs` renvoie 404 en production (disponible en local).

### 2.4 Limitation de débit : fonctionnement et limites réelles

| Opération | Limite sur 15 minutes |
|---|---|
| Connexion (mots de passe faux) | 5 par couple (adresse IP, email) ; remise à zéro après une connexion réussie |
| Inscription | 10 par adresse IP |
| Changement de mot de passe, suppression de compte | 5 par compte et 20 par adresse IP (chaque opération a ses compteurs) |

Au-delà : réponse `429` (avec `Retry-After`, sauf pour la connexion).

- **Stockage** : un petit fichier SQLite dans le dossier temporaire du serveur
  (`RATE_LIMIT_DB_PATH` permet de changer son emplacement). Ce n'est pas la base Neon.
- **2 workers** : ils partagent ce fichier. Chaque tentative est vérifiée et enregistrée dans une
  seule transaction, donc des requêtes simultanées ne dépassent pas la limite.
- **Redémarrage** : les compteurs **ne sont pas garantis**. Ils peuvent repartir de zéro à tout
  redéploiement, redémarrage ou réveil après la mise en veille de Render.
- **Une seule instance** : avec plusieurs instances Render, chacune aurait ses propres compteurs.
- **Adresses partagées** : des utilisateurs derrière la même IP (campus, box) partagent la limite par IP.
- **Ce que cela ne couvre pas** : un attaquant qui change d'adresse IP, ou qui essaie un mot de passe
  sur beaucoup d'emails différents, n'est pas arrêté par ces compteurs.

### 2.5 Limites des offres gratuites et exploitation

- **Render** : le service se met en veille sans trafic et met du temps à se réveiller. Son disque est
  éphémère, c'est pourquoi les données durables sont dans Neon.
- **Neon** : mise en veille après 5 minutes sans requête (la première requête suivante prend environ
  une seconde), 100 heures de calcul par mois et 1 Go de stockage.
- **Administrateur** : Render gratuit n'a pas de shell. Lancer
  `python backend/promote_admin.py --email admin@example.com --create` **depuis son poste**, avec
  `DATABASE_URL` pointant vers Neon (adresse directe). C'est une écriture sur la base de production :
  à faire volontairement, avec une sauvegarde récente.
- Le `Dockerfile` du dépôt n'est utilisé ni par Render ni par Vercel.

---

## 🌐 3. Déploiement du Frontend Flutter Web sur Vercel

> ⚠️ **L'image de build Vercel n'embarque pas le SDK Flutter.** Le Build Command ne doit donc
> **jamais** être `flutter build web --release` (erreur `flutter: command not found`, code 127) :
> c'est `frontend/build.sh` qui installe le SDK (1,6 Go) puis compile.

1. [vercel.com](https://vercel.com) → **Add New... → Project** → importer `CineBook`.
2. **Root Directory** : `frontend`. Vercel y lit [`frontend/vercel.json`](./frontend/vercel.json),
   qui fixe déjà (en priorité sur le tableau de bord) :
   - **Framework** : aucun (`Other`)
   - **Install Command** : `:`
   - **Build Command** : `bash ./build.sh`
   - **Output Directory** : `build/web`

   Le même fichier définit la réécriture SPA et les en-têtes de sécurité (dont la CSP).
3. **Settings → Environment Variables** : `API_URL` = `https://cinebook-backend-plpt.onrender.com/api`
   (**obligatoire** : le build échoue sans elle, pour ne pas livrer une app pointant sur `127.0.0.1`).
4. **Deploy**. Le premier build est long (téléchargement du SDK Flutter 3.38.5).
5. Ajouter le domaine Vercel obtenu à `CORS_ALLOW_ORIGINS` sur Render.

La branche de production et le domaine sont des réglages du tableau de bord Vercel, non visibles
dans le dépôt. `build.sh` compile avec `--pwa-strategy=none` : le service worker Flutter ne retient
pas l'ancienne version, ce qui évite un déploiement invisible.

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

Derniers résultats vérifiés (21/12/2026, `main` au commit `71548df` + la PR P2) : backend **382 réussis et 3 ignorés**
sur SQLite (les 3 ignorés sont les tests PostgreSQL), **384 réussis et 1 ignoré** sur PostgreSQL 16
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
- [ ] Ancienne clé TMDb révoquée (elle figure dans l'historique Git).

Sauvegarde et retour arrière de la base : voir
[docs/MIGRATION_POSTGRESQL_NEON.md](./docs/MIGRATION_POSTGRESQL_NEON.md). Ne supprimez jamais
`DATABASE_URL` sur Render pour « revenir en arrière » sans avoir d'abord exporté la base.

> Ce guide décrit ce que le dépôt permet de vérifier. Les réglages réels de Render, Vercel et Neon
> (variables, branche de production, domaine) vivent dans leurs tableaux de bord et ne sont pas
> visibles ici : contrôlez-les à cet endroit avant tout déploiement.
