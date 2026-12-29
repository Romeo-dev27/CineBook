# CineBook

**Find your next film or series by mood, visual style and pacing, not only by rating.**

[![Backend tests](https://github.com/Romeo-dev27/CineBook/actions/workflows/backend-tests.yml/badge.svg)](https://github.com/Romeo-dev27/CineBook/actions/workflows/backend-tests.yml)
[![Flutter tests](https://github.com/Romeo-dev27/CineBook/actions/workflows/flutter-tests.yml/badge.svg)](https://github.com/Romeo-dev27/CineBook/actions/workflows/flutter-tests.yml)
![Flutter](https://img.shields.io/badge/Flutter-3.38.5-02569B?logo=flutter&logoColor=white)
![Python](https://img.shields.io/badge/Python-3.12%20%7C%203.13-3776AB?logo=python&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-009688?logo=fastapi&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-Neon-4169E1?logo=postgresql&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**[Live application](https://cinebook-frontend-one.vercel.app)** · [API](https://cinebook-backend-plpt.onrender.com/api/movies?limit=5) · [Documentation](docs/README.md) · [Repository](https://github.com/Romeo-dev27/CineBook)

> The user interface is in French. The API runs on a free hosting plan, so the first request after a quiet period can take a while.

![CineBook home screen](docs/images/ui-accueil-bureau.webp)

## The problem and the approach

"What should I watch tonight?" is rarely answered by an average rating. CineBook starts from titles you already like and looks for others with a similar **atmosphere, colour palette, genres, era and pacing**. You can pick one title or mix several, then push a *discovery* slider towards lesser-known works. No account is needed to get recommendations.

## Features

- **Recommendations** from one or several reference titles, with an affinity percentage and a short explanation for each result.
- **Adjustable criteria**: weight of each criterion, discovery level, streaming platform (Algeria or France).
- **Films and series** in one library, with search, filters (genre, mood, platform) and sorting.
- **Title pages** with synopsis, palette indicators, streaming availability and similar titles.
- **Accounts**: watchlist (to watch, watched, favourite), viewing history, saved preferences and a personal statistics page.
- **Administration**: dashboard and statistics, user management (role, activation), catalogue editing and import from TMDB.
- **Responsive web interface** with dark and light themes.

## Screenshots

Taken from a local build with the 1,000-film starter catalogue.

| Recommendations | Title page |
| --- | --- |
| ![Recommendations for a two-film mix](docs/images/ui-resultats-bureau.webp) | ![Title page](docs/images/ui-fiche-film.webp) |

| Library | Light theme |
| --- | --- |
| ![Library and filters](docs/images/ui-bibliotheque.webp) | ![Light theme](docs/images/ui-theme-clair.webp) |

<p>
  <img src="docs/images/ui-accueil-mobile.webp" alt="Mobile home screen" width="240">
  <img src="docs/images/ui-resultats-mobile.webp" alt="Mobile recommendations" width="240">
</p>

## Stack and architecture

| Layer | Technology |
| --- | --- |
| Frontend | Flutter Web / Dart |
| Backend | Python, FastAPI, SQLAlchemy 2, Pydantic, NumPy |
| Database | PostgreSQL on Neon (production), SQLite (development and tests) |
| Security | Argon2id password hashing, JWT bearer tokens, `USER` / `ADMIN` roles, rate limiting |
| Data | TMDB API, streaming availability by JustWatch via TMDB, offline feature pipeline (Pillow) |
| Hosting | Vercel (frontend), Render (backend), Neon (database) |

```mermaid
flowchart LR
  U[Browser] --> F["Flutter Web<br/>(Vercel)"]
  F -- "HTTPS / JSON, Bearer token" --> A["FastAPI<br/>(Render)"]
  A --> D[("PostgreSQL<br/>(Neon)")]
  A -. "admin import only, and IMDb links" .-> T[TMDB API]
  P["Offline data pipeline"] -- "versioned JSON files" --> A
  U -- posters --> I[TMDB image CDN]
```

Each title is described by five feature groups (genres, atmosphere, visual palette, era, pacing). The API compares them with a weighted similarity: explicit, explainable rules rather than a trained model. Details in [docs/RECOMMENDATION.md](docs/RECOMMENDATION.md).

## Run it locally

Requirements: Git, Python 3.12 or 3.13, Flutter 3.38.5 (Dart 3.10.4 or later) and Chrome. **No API key and no database server are needed.**

```bash
git clone https://github.com/Romeo-dev27/CineBook.git
cd CineBook
```

**Backend** (first terminal, from the repository root):

```bash
python -m venv .venv
source .venv/bin/activate          # Windows: .venv\Scripts\activate
pip install -r backend/requirements.txt
uvicorn backend.main:app --reload --port 8000
```

On first start, a local SQLite database is created and filled with the 1,000 films shipped in the repository. The live application has a larger catalogue (1,999 titles: 1,003 films and 996 series on 29 December 2026), because titles were added later with the admin tools; a fresh clone therefore contains no series. Interactive API docs: <http://127.0.0.1:8000/docs>. A Conda environment file is also provided (`backend/environment.yaml`).

**Frontend** (second terminal):

```bash
cd frontend
flutter pub get
flutter run -d chrome --web-port 8080
```

Keep port 8080: the local backend only accepts a few `localhost` origins. The app calls `http://127.0.0.1:8000/api` by default; change it with `--dart-define=API_URL=https://your-backend/api`.

## Configuration

Everything is optional locally. To customise, copy `.env.example` to `.env` (never commit it).

| Variable | Used by | Example (fictitious) | Purpose |
| --- | --- | --- | --- |
| `DATABASE_URL` | backend | `postgresql://user:password@host/db?sslmode=require` | Defaults to local SQLite |
| `JWT_SECRET` | backend | `replace-with-32-random-characters` | Required in production |
| `CORS_ALLOW_ORIGINS` | backend | `https://your-app.example` | Allowed browser origins |
| `TMDB_API_KEY` | backend, pipeline | `your_tmdb_api_key_here` | Admin import and IMDb links |
| `HEALTH_DB_TOKEN` | backend | `a-long-random-value` | Enables `/health/db` |
| `GEMINI_API_KEY` | pipeline | `your_gemini_api_key_here` | Optional tag enrichment |
| `API_URL` | frontend build | `https://your-backend/api` | API address, set at compile time |

## Tests

```bash
python -m pytest                              # backend and recommendation engine, temporary SQLite
cd frontend && flutter analyze && flutter test
```

GitHub Actions runs the backend suite on Python 3.12 and 3.13, again on a throwaway PostgreSQL 16, then `flutter analyze` and `flutter test`. See [docs/TESTING.md](docs/TESTING.md).

## Deployment

Deployments are manual: merging to `main` does not publish anything by itself. The full procedure, variables and free-plan limits are in [DEPLOYMENT.md](DEPLOYMENT.md).

## Project structure

```text
backend/         FastAPI application, models, services, routes and tests
frontend/        Flutter web application (lib/, test/)
data_pipeline/   Offline catalogue preparation (TMDB collection, palettes, tags, vectors)
docs/            Technical documentation and screenshots
.github/         CI workflows
```

## Data sources and credits

Titles, synopses and images come from [The Movie Database (TMDB)](https://www.themoviedb.org/). **This product uses the TMDB API but is not endorsed or certified by TMDB.** Streaming availability is provided by [JustWatch](https://www.justwatch.com/) through TMDB.

CineBook is an individual first-year Computer Science university project. Released under the [MIT License](LICENSE).
