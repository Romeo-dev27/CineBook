# 🎬 CineBook - AI Cinematic Vibe & Recommendation Engine

> Plateforme de recommandation de films intelligente basée sur l'atmosphère, l'esthétique visuelle, les palettes de couleurs et le rythme, plutôt que sur de simples notes numériques.

---

## 🏗️ Architecture du Projet (Monorepo)

```text
CineBook/
├── backend/        # API REST Python 3 & FastAPI + SQLAlchemy (SQLite en local, PostgreSQL Neon en production)
├── frontend/       # Application Flutter / Dart (Interface web responsive, thèmes sombre et clair)
├── data_pipeline/  # Scripts d'extraction de données (TMDb) et traitement d'image (Pillow)
└── docs/
    └── images/     # Captures d'écran pour la documentation
```

---

## 🛠️ Stack Technique

| Couche              | Technologies & Outils                                                |
| ------------------- | -------------------------------------------------------------------- |
| **Frontend**        | Flutter / Dart (Web responsive, Material Design, thèmes sombre et clair)  |
| **Backend**         | Python 3.12, FastAPI, SQLAlchemy, Pydantic                           |
| **Base de Données** | SQLite (développement local et tests), **PostgreSQL hébergé par Neon (production)** |
| **Moteur & Data**   | TMDb API, Pillow, Algorithme de Similarité Cosinus                   |
| **Hébergement**     | Render (backend, déploiement manuel), Vercel (frontend), Neon (base) |

---

## 📸 Aperçu de l'Application

Interface « Séance de nuit » : les affiches sont le contenu principal, sur fond noir de salle
(thème sombre par défaut) avec l'or du logo comme seule couleur d'accent. Captures prises sur
un build local avec le backend local.

### 1. Accueil : choisir un film en touchant son affiche

![Accueil, bureau](./docs/images/ui-accueil-bureau.webp)

### 2. Résultats : grille d'affiches avec le pourcentage d'affinité

Sur ordinateur, la sélection reste fixe à gauche pendant que les résultats défilent à droite.

![Résultats, bureau](./docs/images/ui-resultats-bureau.webp)

### 3. Fiche film immersive et films proches

![Fiche film](./docs/images/ui-fiche-film.webp)

### 4. Bibliothèque et filtres

![Bibliothèque](./docs/images/ui-bibliotheque.webp)

### 5. Mobile

| Accueil | Résultats |
| ------- | --------- |
| ![Accueil mobile](./docs/images/ui-accueil-mobile.webp) | ![Résultats mobile](./docs/images/ui-resultats-mobile.webp) |

### 6. Thème clair

![Thème clair](./docs/images/ui-theme-clair.webp)

---

## 🚀 Installation et Lancement

Guide « zéro friction » pour cloner et lancer CineBook sur une machine vierge
(Windows, macOS ou Linux). **Aucune clé API n'est obligatoire** : les 1 000 films,
leurs vecteurs de caractéristiques et le cache des plateformes de streaming sont
livrés dans le dépôt (`data_pipeline/data/`), et la base SQLite locale se crée et se
peuple automatiquement au premier démarrage du backend.

> 📊 **Catalogue.** Le dépôt livre le catalogue de base de **1 000 films**. En production
> (relevé du 21/12/2026 sur l'API publique, `GET /api/movies/count`), le catalogue compte
> **1 002 films et 982 séries**, soit 1 984 titres : les séries et quelques films ont été importés
> ensuite avec les outils d'administration (voir [docs/SERIES_TV.md](./docs/SERIES_TV.md)).
> Une installation locale neuve contient donc seulement les 1 000 films de base.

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

- `TMDB_API_KEY` : **optionnelle** (clé gratuite sur https://www.themoviedb.org/settings/api).
  Les plateformes de streaming sont lues dans un fichier local fourni dans le dépôt : elles ne
  demandent aucun appel TMDb. Sans clé, tout fonctionne, seul le lien « Critiques sur IMDb »
  d'une fiche est absent (il est demandé à TMDb une première fois, puis gardé en mémoire ; en cas
  de panne, la fiche s'affiche sans ce lien). La clé est nécessaire pour importer un film ou
  des séries depuis l'espace admin, pour relancer `python -m data_pipeline.fetch_movies` ou
  `python backend/import_series.py` (voir [docs/SERIES_TV.md](./docs/SERIES_TV.md)).
- `JWT_SECRET` : **optionnel en local** (une clé temporaire est générée s'il est absent),
  **obligatoire en production** (voir [DEPLOYMENT.md](./DEPLOYMENT.md)).
- `DATABASE_URL` : **optionnel en local** — base SQLite `cinebook.db` à la racine du dépôt par
  défaut. **La production utilise PostgreSQL (Neon)** via cette variable : voir
  [docs/MIGRATION_POSTGRESQL_NEON.md](./docs/MIGRATION_POSTGRESQL_NEON.md). Ne mettez jamais l'URL
  réelle dans un fichier versionné.

### 3. Créer l'environnement Python

**Option A — Conda (recommandée)**

```bash
conda env create -f backend/environment.yaml
conda activate cinebook
```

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
- Au premier lancement, `cinebook.db` (SQLite locale) est créée et peuplée automatiquement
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
clé API ni connexion Internet**, sur une base SQLite temporaire isolée. GitHub Actions
(dossier [`.github/workflows/`](.github/workflows/)) lance à chaque pull request et à chaque
push sur `main` : les tests Python 3.12 et 3.13 (SQLite), les tests Python sur un PostgreSQL 16
éphémère, puis `flutter analyze` et `flutter test` (Flutter 3.38.5, comme au déploiement).

Les tests propres à PostgreSQL sont ignorés (« skipped ») tant qu'aucune base PostgreSQL de test
n'est fournie. Pour les exécuter, créez une base **locale** dont le nom contient « test » (le
garde-fou de `backend/tests/conftest.py` refuse toute autre base) :

```bash
CINEBOOK_TEST_DATABASE_URL=postgresql://utilisateur@127.0.0.1:5432/cinebook_test python -m pytest
```

**Frontend** : depuis le dossier `frontend/` :

```bash
flutter pub get
flutter analyze
flutter test
```

`flutter analyze` ne doit signaler aucun problème.

**Derniers résultats vérifiés** (21/12/2026, `main` au commit `71548df` + la PR P2) :

| Suite | Résultat |
| ----- | -------- |
| Backend, SQLite (`python -m pytest`) | 385 tests collectés : **382 réussis, 3 ignorés** (les tests PostgreSQL) |
| Backend, PostgreSQL 16 local (`CINEBOOK_TEST_DATABASE_URL`) | **384 réussis, 1 ignoré** (le test réservé à SQLite) |
| Flutter 3.38.5 (`flutter analyze` puis `flutter test`) | aucun problème signalé ; **240 tests réussis** |

Ces nombres évoluent avec le code : recomptez avec `python -m pytest --collect-only -q | tail -1`.

---

## ✨ Fonctionnalités Clés (V2)

- **Interface « Séance de nuit » :** rail d'affiches à toucher pour démarrer, résultats en grille d'affiches, explication « Pourquoi cette vibe ? » repliable sur chaque carte, fiche film avec fond cinématographique, navigation par barre du bas sur mobile et tablette, thèmes sombre et clair.
- **Films et séries :** filtre Tout / Films / Séries dans la bibliothèque, fiches de séries (saisons, épisodes, statut), favoris, historique et recommandations communs aux deux types. Voir [docs/SERIES_TV.md](./docs/SERIES_TV.md).
- **Espace personnel :** bibliothèque « À regarder / Vu », profil cinématographique « Mon cinéma » (statistiques personnelles) et, pour les administrateurs, un onglet « Statistiques » du tableau de bord.
- **Sélection multiple (Multi-seed Vibe Builder) :** Combine plusieurs films pour moyenner et mixer leurs ambiances esthétiques.
- **Recommandations adaptées au titre choisi :** un titre non-anime propose au plus un anime sur cinq, un anime en propose davantage. Voir [docs/RECOMMANDATIONS_ANIME.md](./docs/RECOMMANDATIONS_ANIME.md).
- **Extraction de palettes visuelles :** Analyse des couleurs dominantes pour identifier des œuvres aux harmonies similaires.
- **Documentation API interactive :** Accessible en local via Swagger UI (`/docs`), désactivée en production.

---

## 🎞️ Crédits et attribution

Les données des films (titres, résumés, affiches, visuels, plateformes de streaming) proviennent de
[TMDB](https://www.themoviedb.org/). **Ce produit utilise l'API TMDB mais n'est ni approuvé ni certifié par TMDB.**
La même mention est affichée dans l'application, en bas de la page des recommandations et de la bibliothèque.
