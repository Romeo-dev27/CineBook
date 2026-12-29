# Authentication and roles

Implementation: [`backend/auth.py`](../backend/auth.py), [`backend/routes/auth.py`](../backend/routes/auth.py), [`backend/rate_limit.py`](../backend/rate_limit.py).

## Passwords

- 8 to 128 characters, hashed with **Argon2id** (`argon2-cffi` defaults) with a random salt.
- Older PBKDF2-SHA256 hashes are still accepted and are replaced by Argon2id at the next successful login.

## Tokens

- JSON Web Token signed with HS256, valid for 7 days, sent as a `Bearer` header.
- Claims: `sub` (user id), `email`, `role`, `tv` (token version), `iat`, `exp`.
- The server reloads the user on each protected request. Changing the password increments `token_version`, which revokes older tokens.
- The web client keeps the token in memory only, so reloading the page signs the user out.
- `JWT_SECRET` is mandatory in production; the server refuses to start without it.

```mermaid
sequenceDiagram
  participant C as Flutter client
  participant A as API
  participant D as Database
  C->>A: POST /api/auth/login
  A->>A: check rate limit
  A->>D: load user
  A->>A: verify Argon2id hash
  A-->>C: JWT
  C->>A: GET /api/watchlist (Bearer)
  A->>A: verify signature and expiry
  A->>D: reload user, check version and status
  A-->>C: data
```

## Roles

| Role | Rights |
| --- | --- |
| `USER` | Own profile, watchlist, history and preferences |
| `ADMIN` | Also every `/api/admin` route (checked on the server, not only hidden in the interface) |

Public registration always creates a `USER`. The first administrator is created from a trusted machine with `backend/promote_admin.py`. The last active administrator is protected.

## Rate limiting

Login, registration, password change and account deletion are limited over a 15-minute window. Counters live in a small local SQLite file shared by the workers of one server; they are not guaranteed to survive a restart. Exact limits are in [DEPLOYMENT.md](../DEPLOYMENT.md#rate-limiting).

## Other protections

Explicit CORS list, security headers on the API and the frontend (CSP on Vercel), `no-store` on account responses, and API documentation disabled in production.
