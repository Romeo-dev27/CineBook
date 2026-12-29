# Catalogue and TMDB integration

## Starter catalogue

The repository ships 1,000 films with their features (`data_pipeline/data/`), so a fresh installation works without any key. An empty database is filled at startup; an existing one is never overwritten. The production database is larger because films and series were added later with the admin tools.

```bash
python -m backend.seed_db                     # add missing films only
python -m backend.seed_db --update-existing   # overwrites existing films: use with care
```

## Offline pipeline (`data_pipeline/`)

```mermaid
flowchart LR
  A[fetch_movies: TMDB metadata] --> B[extract_colors: palette from artwork]
  A --> C[enrich_tags: mood tags and pacing]
  B --> D[build_vectors]
  C --> D
  D --> E[feature_matrix.json]
```

`enrich_tags` can use Gemini and falls back to deterministic rules. `catalog_builder` selects a balanced catalogue using quotas (see [CATALOGUE_PHASE2.md](CATALOGUE_PHASE2.md)).

```bash
pip install -r data_pipeline/requirements.txt
```

## Admin import from TMDB

With `TMDB_API_KEY` set on the server, an administrator can search TMDB and import a film, or import series in bulk. Requests retry a limited number of times on rate limiting. Series are described in [SERIES_TV.md](SERIES_TV.md).

## Streaming availability

Read from versioned local files in `backend/data/`, refreshed offline with `backend/sync_watch_providers.py`, for Algeria and France. See [WATCH_PROVIDERS.md](WATCH_PROVIDERS.md). Data source: JustWatch through TMDB.

This product uses the TMDB API but is not endorsed or certified by TMDB.
