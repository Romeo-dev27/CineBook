# Data model

Source of truth: [`backend/models.py`](../backend/models.py).

```mermaid
erDiagram
  movies ||--o{ movie_genres : has
  genres ||--o{ movie_genres : tags
  movies ||--o{ movie_atmosphere_tags : has
  atmosphere_tags ||--o{ movie_atmosphere_tags : tags
  movies ||--o| movie_color_palettes : has
  movies ||--o| movie_vectors : has
  users ||--o{ watchlist_items : saves
  movies ||--o{ watchlist_items : "saved in"
  users ||--o{ viewing_history : views
  movies ||--o{ viewing_history : "viewed in"

  movies {
    int id PK
    string media_type "movie or tv"
    int tmdb_id
    string title
    string title_search "accent-free, lower case"
    int year
  }
  users {
    int id PK
    string email UK
    string hashed_password
    string role "USER or ADMIN"
    bool is_active
    int token_version
  }
  watchlist_items {
    int user_id FK
    int movie_id FK
    string status "to_watch, watched, favorite"
  }
  movie_vectors {
    int movie_id FK
    json genre_vec
    json atmosphere_vec
    json visual_vec
    float era_scalar
    float pacing_scalar
  }
```

- **Films and series share one table.** A film keeps its TMDB identifier as `id`. A series uses `100000000 + tmdb_id`, because TMDB numbers films and series independently. `(media_type, tmdb_id)` is unique.
- A user can have a title only once in the watchlist and once in the history (unique constraints).
- Deleting a user or a title deletes the dependent rows (`ON DELETE CASCADE`).
- `catalog_import_jobs` (not shown) tracks bulk film and series imports so that every worker can report progress.
