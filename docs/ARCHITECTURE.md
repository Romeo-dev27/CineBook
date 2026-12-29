# Architecture

CineBook is a monorepo with three parts: a Flutter web client, a FastAPI REST API and an offline data pipeline.

```mermaid
flowchart TB
  subgraph Client["frontend/ (Flutter Web)"]
    S[screens/ and widgets/] --> V[services/]
    V --> M[models/]
  end
  subgraph API["backend/ (FastAPI)"]
    R[routes/] --> SV[services]
    SV --> ORM[SQLAlchemy models]
  end
  V -- "JSON over HTTPS" --> R
  ORM --> DB[(PostgreSQL or SQLite)]
  SV --> J[backend/data/*.json]
```

## Backend

| Layer | Files |
| --- | --- |
| Entry point, CORS, security headers | `main.py` |
| HTTP routes | `routes/` |
| Input and output validation | `schemas.py` (Pydantic) |
| Business logic | `recommender_service.py`, `scoring.py`, `anime_affinity.py`, `catalog_service.py`, `series_service.py`, `watch_providers_service.py`, `cinema_profile_service.py` |
| Persistence | `models.py`, `database.py`, `migrations.py` |
| Security | `auth.py`, `rate_limit.py` |

Schema changes are additive, idempotent migrations applied at startup (`migrations.py`). On PostgreSQL an advisory lock stops two workers from preparing the database at the same time.

## Flutter ↔ FastAPI

- REST calls with the `http` package (`frontend/lib/services/`). The base URL is fixed at compile time with `--dart-define=API_URL=...`.
- Public endpoints need no header. Account endpoints receive `Authorization: Bearer <token>`. No cookies are used.
- The server only accepts browser origins listed in `CORS_ALLOW_ORIGINS`.
- Errors are returned as `{"detail": ...}` and converted to `ApiException` in the client.
- The client polls `/health` while a sleeping server wakes up.

## API overview

| Area | Endpoints |
| --- | --- |
| Catalogue (public) | `GET /api/genres`, `/api/tags`, `/api/movies`, `/api/movies/count`, `/api/movies/{id}`, `/api/movies/{id}/providers`, `/api/movies/{id}/external-links` |
| Recommendations (public) | `POST /api/recommend` |
| Authentication | `POST /api/auth/register`, `POST /api/auth/login`, `GET /api/auth/me` |
| Watchlist | `GET`, `POST /api/watchlist`; `PATCH`, `DELETE /api/watchlist/{id}` |
| Profile | `/api/profile` and its `cinema`, `preferences`, `history` and `change-password` routes |
| Administration | `/api/admin/...`: overview, statistics, users, movies, TMDB search and imports |
| Health | `GET /health` (no database query), `GET /health/db` (token-protected) |

The complete, always current contract is the Swagger UI at `/docs` on a local server (disabled in production).

## Performance choices

- Feature vectors of the catalogue are cached in memory per worker. The cache is cleared after a commit in the same process and expires after 5 minutes, so a change made by another worker can take that long to appear in recommendations.
- List endpoints load only the columns they return, and the admin list is paginated.
- `backend/benchmarks/bench_api.py` measures the main endpoints.
