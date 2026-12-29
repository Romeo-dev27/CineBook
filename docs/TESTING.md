# Testing and CI

## Run the tests

```bash
python -m pytest                     # backend/tests and data_pipeline/tests
cd frontend && flutter analyze && flutter test
```

Python tests need no network and no API key. They use a temporary SQLite database. PostgreSQL-specific tests are skipped unless a **local** database whose name contains `test` is given:

```bash
CINEBOOK_TEST_DATABASE_URL=postgresql://user@127.0.0.1:5432/cinebook_test python -m pytest
```

A guard in `backend/tests/conftest.py` refuses any other target, so the tests cannot touch production.

## What is covered

Authentication and roles, rate limiting, security headers, catalogue and series, recommendation scoring, anime balancing, watchlist and profile, seed safety, PostgreSQL migration and SQL query counts on the backend. On the frontend: main user flows, responsive layouts, accounts, administration, platforms and attribution.

No test coverage percentage is measured.

## GitHub Actions

| Workflow | Jobs | Trigger |
| --- | --- | --- |
| [`backend-tests.yml`](../.github/workflows/backend-tests.yml) | pytest on Python 3.12 and 3.13; pytest on PostgreSQL 16 | pull requests and pushes to `main` |
| [`flutter-tests.yml`](../.github/workflows/flutter-tests.yml) | `flutter analyze`, `flutter test` on Flutter 3.38.5 | same |

The workflows have read-only permissions, use no repository secret and never deploy. The Flutter archive is checked against its published SHA-256.
