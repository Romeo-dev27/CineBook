# 🎬 CineBook - AI Cinematic Vibe & Recommendation Engine

> Plateforme de recommandation de films intelligente basée sur l'atmosphère, l'esthétique visuelle, les palettes de couleurs et le rythme, plutôt que sur de simples notes numériques.

---

## 🏗️ Architecture du Projet (Monorepo)

```text
CineBook/
├── backend/        # API REST Python 3 & FastAPI + Base de données SQLite / SQLAlchemy
├── frontend/       # Application Flutter / Dart (Interface web responsive en mode sombre)
├── data_pipeline/  # Scripts d'extraction de données (TMDb) et traitement d'image (Pillow)
└── docs/
    └── images/     # Captures d'écran pour la documentation
```

---

## 🛠️ Stack Technique

| Couche              | Technologies & Outils                                                |
| ------------------- | -------------------------------------------------------------------- |
| **Frontend**        | Flutter / Dart (Web responsive, Material Design dark theme)     |
| **Backend**         | Python 3.12, FastAPI, SQLAlchemy, Pydantic                           |
| **Base de Données** | SQLite                                                               |
| **Moteur & Data**   | TMDb API, Pillow, Algorithme de Similarité Cosinus                   |

---

## 📸 Aperçu de l'Application

### 1. Page d'Accueil (`Home`)

![Accueil](./docs/images/Home.webp)

### 2. Recherche et Sélection de Films (`Movie Search`)

![Recherche de films](./docs/images/MovieSearch.webp)

### 3. Gestion de la Liste de Souhaits (`WishList`)

![Wishlist](./docs/images/WishList.webp)

---

## 🚀 Installation et Lancement

Guide « zéro friction » pour cloner et lancer CineBook sur une machine vierge
(Windows, macOS ou Linux). **Aucune clé API n'est obligatoire** : les 142 films,
leurs vecteurs de caractéristiques et le cache des plateformes de streaming sont
livrés dans le dépôt (`data_pipeline/data/`), et la base SQLite se crée et se
peuple automatiquement au premier démarrage du backend.

### 0. Prérequis

| Outil | Version conseillée | Rôle |
| ----- | ------------------ | ---- |
| [Git](https://git-scm.com/) | récente | Cloner le dépôt |
| [Python](https://www.python.org/downloads/) | **3.12** (3.11 et + compatibles) | Backend FastAPI |
| [Conda](https://docs.conda.io/en/latest/miniconda.html) (Miniconda ou Anaconda) | récente | Environnement Python isolé — recommandé : il fournit Python 3.12 même si votre système a une autre version |
| [Flutter](https://docs.flutter.dev/get-started/install) (canal stable) | ≥ 3.38 (Dart ≥ 3.10.4) ; 3.38.5 utilisée au déploiement | Frontend web |
| [Google Chrome](https://www.google.com/chrome/) | récent | Cible d'exécution `flutter run -d chrome` |

> 💡 Pas de Conda ? L'alternative `venv` + `requirements.txt` est décrite à l'étape 3 (option B).
> Vérifiez vos versions avec `git --version`, `python --version` et `flutter --version`.

### 1. Cloner le dépôt

```bash
git clone https://github.com/Romeo-dev27/CineBook.git
cd CineBook
```

### 2. (Optionnel) Configurer le fichier `.env`

Le backend fonctionne sans aucune configuration. Pour personnaliser le
comportement, copiez le modèle fourni puis éditez-le :

```bash
# Windows (PowerShell)
copy .env.example .env
# macOS / Linux
cp .env.example .env
```

- `TMDB_API_KEY` : **optionnelle** — rafraîchissement live des plateformes de
  streaming (clé gratuite sur https://www.themoviedb.org/settings/api).
  Sans elle, le cache local fourni dans le dépôt est utilisé. Elle n'est
  nécessaire que pour importer un film depuis l'espace admin ou pour relancer
  `python -m data_pipeline.fetch_movies`.
- `JWT_SECRET` : **optionnel en local** (une clé temporaire est générée s'il est absent),
  **obligatoire en production** (voir [DEPLOYMENT.md](./DEPLOYMENT.md)).
- `DATABASE_URL` : **optionnel** — base SQLite à la racine du dépôt par défaut.

### 3. Créer l'environnement Python

**Option A — Conda (recommandée)**

```bash
conda env create -f backend/environment.yaml
conda activate cinebook
pip install -r backend/requirements.txt
```

La dernière commande est nécessaire : `environment.yaml` ne liste pas `argon2-cffi`, requis par
l'authentification.

**Option B — venv + pip (sans Conda)**

```bash
python -m venv .venv
# Activation Windows : .venv\Scripts\activate
# Activation macOS / Linux : source .venv/bin/activate
pip install -r backend/requirements.txt
```

### 4. Lancer le Backend (FastAPI)

```bash
cd backend
uvicorn main:app --reload --port 8000
```

- API : http://127.0.0.1:8000
- Documentation interactive (Swagger UI) : http://127.0.0.1:8000/docs
- Au premier lancement, `cinebook.db` est créée et peuplée automatiquement
  depuis les JSON du dépôt (aucune connexion Internet requise).

### 5. Lancer le Frontend (Flutter)

Dans un **second terminal** (laissez le backend tourner dans le premier) :

```bash
cd frontend
flutter pub get
flutter run -d chrome --web-port 8080
```

Le port 8080 est nécessaire : sans `CORS_ALLOW_ORIGINS`, le backend local n'accepte
que certaines origines `localhost` (dont le port 8080).

L'application pointe par défaut vers `http://127.0.0.1:8000/api`.
Pour viser un autre backend, passez `API_URL` à la compilation :
`flutter run -d chrome --web-port 8080 --dart-define=API_URL=https://votre-backend/api`

Le backend en production est `https://cinebook-backend-plpt.onrender.com/api`. Il n'accepte
que les origines listées dans sa variable `CORS_ALLOW_ORIGINS` : un frontend local peut donc
être refusé par le navigateur.

### 6. Vérifier l'installation (optionnel)

**Backend** : depuis la racine du dépôt, avec l'environnement Python activé :

```bash
python -m pytest
```

Tous les tests du backend et du moteur de recommandation doivent passer, **sans
clé API ni connexion Internet**. GitHub Actions lance la même commande à chaque
pull request et à chaque push sur `main`
([`.github/workflows/backend-tests.yml`](.github/workflows/backend-tests.yml)).

**Frontend** : depuis le dossier `frontend/` :

```bash
flutter pub get
flutter analyze
flutter test
```

`flutter analyze` ne doit signaler aucun problème. Les tests Flutter ne sont pas lancés par
GitHub Actions.

Derniers résultats vérifiés en local : **101 tests backend** et **139 tests Flutter** réussis.

---

## ✨ Fonctionnalités Clés (V2)

- **Sélection multiple (Multi-seed Vibe Builder) :** Combine plusieurs films pour moyenner et mixer leurs ambiances esthétiques.
- **Extraction de palettes visuelles :** Analyse des couleurs dominantes pour identifier des œuvres aux harmonies similaires.
- **Documentation API interactive :** Accessible en local via Swagger UI (`/docs`), désactivée en production.
