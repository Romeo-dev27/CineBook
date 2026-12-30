# Deployment

| Part | Host | Production address |
| --- | --- | --- |
| Frontend (Flutter Web) | Vercel | <https://cinebook-frontend-one.vercel.app> |
| Backend (FastAPI) | Render | <https://cinebook-backend-plpt.onrender.com> |
| Database (PostgreSQL) | Neon | private |

Deployments are **manual**: neither a push nor a merge is meant to publish anything. Dashboard settings (variables, branch, domain) cannot be verified from the repository; check them before deploying.

## Backend on Render

Two scripts drive the service:

- [`build.sh`](build.sh) only installs dependencies. **The build never writes to the database.**
- [`start.sh`](start.sh) fills the catalogue **only if the films table is empty**, then starts Uvicorn with 2 workers. Additive schema migrations run at startup.

Build command: `bash ./build.sh`. Start command: `bash ./start.sh`. Health check path: `/health`.

To publish: Render dashboard → the service → **Manual Deploy → Deploy latest commit**.

### Environment variables

| Variable | Required | Purpose |
| --- | --- | --- |
| `JWT_SECRET` | yes | 32 or more random characters; the server refuses to start without it |
| `DATABASE_URL` | yes | Neon **pooled** address (`postgresql://...-pooler...?sslmode=require`). Without it the app falls back to SQLite, which is lost on restart |
| `CORS_ALLOW_ORIGINS` | yes | Frontend origin(s), comma separated |
| `PYTHONPATH` | yes | `.` |
| `PYTHON_VERSION` | recommended | `render.yaml` declares 3.12.8; the live service was running 3.13 in December 2026. CI covers both |
| `TMDB_API_KEY` | no | Admin import and IMDb links |
| `HEALTH_DB_TOKEN` | no | Enables `/health/db` (send it in the `X-Health-Token` header) |
| `ENABLE_DOCS` | no, discouraged | `1` re-enables Swagger in production |

Leave `TRUSTED_PROXY_IPS` and `FORWARDED_ALLOW_IPS` unset: they change how rate limiting identifies clients.

### Creating a new service

[`render.yaml`](render.yaml) is a starting blueprint. It names the service `cinebook-api` (not the current production service) and does not declare `DATABASE_URL` or `CORS_ALLOW_ORIGINS`: add both before the first deployment.

### Check the service

- `/health` returns `{"status": "healthy", "database": "not_checked"}`. It runs no SQL on purpose, so that Neon can sleep.
- `/health/db` with the token really queries the database.
- `/docs` returns 404 in production.

## Frontend on Vercel

- **Root Directory**: `frontend`. [`frontend/vercel.json`](frontend/vercel.json) sets the commands, the output directory, the SPA rewrite and the security headers (including the CSP).
- Variable `API_URL` = `https://<backend>/api`. The build fails without it.
- [`frontend/build.sh`](frontend/build.sh) downloads Flutter 3.38.5 and builds. Do not replace it with `flutter build web`: the Vercel image has no Flutter SDK.
- Add the frontend domain to `CORS_ALLOW_ORIGINS` on Render.
- If the backend address changes, also update it in the `connect-src` directive of `frontend/vercel.json`: the browser blocks every other API host.

The current production project skips builds triggered by Git ("Ignored Build Step: Don't build anything"). To publish, temporarily set it to *Automatic*, deploy `main`, then **restore it**.

Do not upload `build/web` alone with the Vercel CLI: it has no `vercel.json`, so no rewrite and no security headers.

## Database (Neon)

Creation and migration from SQLite: [docs/MIGRATION_POSTGRESQL_NEON.md](docs/MIGRATION_POSTGRESQL_NEON.md) (French). Never paste the database URL into Git or a chat, and take a backup before any manual write. Never remove `DATABASE_URL` to "roll back" without exporting the data first.

## Rate limiting

| Operation | Limit per 15 minutes |
| --- | --- |
| Login with a wrong password | 5 per (IP address, email); reset after a successful login |
| Registration | 10 per IP address |
| Password change, account deletion | 5 per account and 20 per IP address, each operation counted separately |

Beyond the limit the API answers `429`. Counters are stored in a temporary SQLite file (`RATE_LIMIT_DB_PATH`), shared by the 2 workers of one instance. They can reset after a redeploy, restart or sleep, are not shared between instances, and do not stop an attacker who rotates IP addresses or targets many accounts.

## Free-plan limits

- **Render** sleeps without traffic and takes time to wake. Its disk is ephemeral. It has no shell, so administrator promotion is run from a trusted machine: `python backend/promote_admin.py --email admin@example.com --create` with `DATABASE_URL` set to the Neon direct address. This writes to production.
- **Neon** suspends after a few minutes of inactivity and has monthly compute and storage quotas.
- The repository `Dockerfile` is used by neither Render nor Vercel.

## Before deploying

- [ ] CI is green on the commit to publish.
- [ ] Render variables and Vercel `API_URL` are set.
- [ ] The former TMDB key, still visible in Git history, has been revoked.
