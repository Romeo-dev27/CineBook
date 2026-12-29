# CineBook documentation

| Document | Content |
| --- | --- |
| [Architecture](ARCHITECTURE.md) | Components, Flutter ↔ FastAPI communication, API overview |
| [Data model](DATA_MODEL.md) | Tables and relationships |
| [Authentication and roles](AUTHENTICATION.md) | Argon2id, JWT, `USER` / `ADMIN`, rate limiting |
| [Recommendation engine](RECOMMENDATION.md) | Similarity, discovery slider, anime balancing |
| [Catalogue and TMDB](CATALOGUE.md) | Starter data, pipeline, admin import |
| [Testing and CI](TESTING.md) | Test suites and GitHub Actions |
| [Deployment](../DEPLOYMENT.md) | Render, Vercel and Neon |

## Detailed notes (in French)

- [Series support](SERIES_TV.md)
- [Streaming availability](WATCH_PROVIDERS.md)
- [Anime-aware recommendations](RECOMMANDATIONS_ANIME.md)
- [SQLite to PostgreSQL migration](MIGRATION_POSTGRESQL_NEON.md)

## Historical records (in French)

Kept for traceability. They describe the project at a past date, not its current state.

- [Catalogue phase 2: building the 1,000-film set](CATALOGUE_PHASE2.md)
- [Code-audit compliance report](RAPPORT_CONFORMITE_AUDIT.md)
