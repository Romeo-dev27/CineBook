"""
main.py — Point d'entrée de l'application FastAPI CineBook

Configure :
- L'instance FastAPI avec métadonnées complètes
- Le middleware CORS pour autoriser Flutter Web & Mobile
- L'inclusion des routeurs REST (/api/movies, /api/recommend)
- Les endpoints de statut et santé (/, /health sans base, /health/db diagnostic)
"""

import os
import secrets
import sys
from pathlib import Path

# Assure l'import direct des modules locaux quand Render définit Root Directory sur 'backend'
_backend_dir = str(Path(__file__).resolve().parent)
if _backend_dir not in sys.path:
    sys.path.insert(0, _backend_dir)

from fastapi import FastAPI, Depends, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from starlette.middleware.base import BaseHTTPMiddleware
from starlette.requests import Request
from starlette.responses import Response
from sqlalchemy.orm import Session
from sqlalchemy import text

from database import engine, get_db, SessionLocal
from migrations import run_safe_migrations
from models import Movie
from seed_db import seed_if_empty
from routes.movies import router as movies_router
from routes.recommend import router as recommend_router
from routes.auth import router as auth_router
from routes.watchlist import router as watchlist_router
from routes.profile import router as profile_router
from routes.admin import router as admin_router
from routes.admin_catalog import router as admin_catalog_router

# Assurer la création des tables et migrations sûres (colonnes profil/rôle + viewing_history)
run_safe_migrations(engine)

# Filet de sécurité Render free : le filesystem est éphémère, la base peut revenir
# vide après une mise en veille. start.sh le fait déjà une fois avant les workers ;
# ici on couvre le cas d'une Start Command qui lancerait uvicorn directement.
try:
    seed_if_empty()
except Exception:
    # Course possible entre les 2 workers : celui qui perd voit des doublons,
    # mais l'autre a commité une base correcte.
    _db = SessionLocal()
    try:
        if _db.query(Movie).count() == 0:
            raise
    finally:
        _db.close()

# En production (Render), la documentation interactive est désactivée sauf si
# ENABLE_DOCS=1 : elle expose la surface complète de l'API à un attaquant.
_IS_PRODUCTION = bool(os.getenv("RENDER"))
_DOCS_ENABLED = not _IS_PRODUCTION or os.getenv("ENABLE_DOCS", "").strip() == "1"

app = FastAPI(
    title="CineBook API",
    description=(
        "API REST cinématographique pour la recommandation de films par Similarité "
        "Cosinus Pondérée (Ambiance, Esthétique Visuelle, Rythme, Genre, Époque) "
        "avec modificateur de découverte et gestion de comptes utilisateurs."
    ),
    version="1.0.0",
    docs_url="/docs" if _DOCS_ENABLED else None,
    redoc_url="/redoc" if _DOCS_ENABLED else None,
    openapi_url="/openapi.json" if _DOCS_ENABLED else None,
)

# ── Middleware CORS (Essentiel pour Flutter Web / Mobile) ──────────────────────
# L'auth se fait par en-tête Bearer, jamais par cookie : allow_credentials doit
# rester faux, sinon Starlette échoit n'importe quelle origine sur des requêtes
# authentifiées.
# Sans liste explicite, aucune origine navigateur n'est autorisée (pas de repli sur "*").
# En développement local, les origines localhost sont acceptées pour Flutter web.
_cors_origins = [o.strip() for o in os.getenv("CORS_ALLOW_ORIGINS", "").split(",") if o.strip()]
if not _cors_origins and not _IS_PRODUCTION:
    _cors_origins = ["http://localhost:8080", "http://localhost:5000", "http://127.0.0.1:8080"]

app.add_middleware(
    CORSMiddleware,
    allow_origins=_cors_origins,
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


# ── Middleware de sécurité HTTP (CWE-1021, CWE-430, CWE-693) ──────────────────
# Ces en-têtes complètent ceux posés côté Vercel pour les appels d'API directs
# (ex: backend Render appelé depuis curl / app mobile). Ils sont inoffensifs
# pour un backend JSON : aucune ressource locale n'est chargée par le navigateur.
class SecurityHeadersMiddleware(BaseHTTPMiddleware):
    async def dispatch(self, request: Request, call_next):
        response: Response = await call_next(request)
        # CWE-1021 : interdit l'iframe depuis un autre site (anti-clickjacking)
        response.headers.setdefault("X-Frame-Options", "SAMEORIGIN")
        # CWE-1021 (équivalent moderne, plus fin que X-Frame-Options)
        response.headers.setdefault("Content-Security-Policy", "frame-ancestors 'self'")
        # CWE-430 : empêche le navigateur de deviner le MIME (anti-type-sniffing)
        response.headers.setdefault("X-Content-Type-Options", "nosniff")
        # Limite la fuite d'URL complètes vers des sites externes
        response.headers.setdefault("Referrer-Policy", "strict-origin-when-cross-origin")
        # Coupe les features sensibles (géoloc, micro, caméra) côté navigateur
        response.headers.setdefault(
            "Permissions-Policy", "geolocation=(), microphone=(), camera=()"
        )
        # HSTS : impose HTTPS aux navigateurs qui appellent l'API (Render force déjà HTTPS)
        if _IS_PRODUCTION:
            response.headers.setdefault(
                "Strict-Transport-Security", "max-age=63072000; includeSubDomains"
            )
        # Données de compte : interdit la mise en cache intermédiaire (proxy, navigateur partagé)
        if request.url.path.startswith(("/api/auth", "/api/profile", "/api/watchlist", "/api/admin")):
            response.headers.setdefault("Cache-Control", "no-store")
        return response


app.add_middleware(SecurityHeadersMiddleware)

# ── Routeurs ──────────────────────────────────────────────────────────────────
app.include_router(movies_router)
app.include_router(recommend_router)
app.include_router(auth_router)
app.include_router(watchlist_router)
app.include_router(profile_router)
app.include_router(admin_router)
app.include_router(admin_catalog_router)



# ── Diagnostics & Santé ───────────────────────────────────────────────────────
@app.get("/", tags=["Système"], summary="Accueil de l'API")
def root():
    return {
        "message": "Bienvenue sur l'API CineBook 🎬",
        "version": "1.0.0",
        "docs": "/docs",
        "endpoints": {
            "movies": "/api/movies",
            "genres": "/api/genres",
            "tags": "/api/tags",
            "recommend": "/api/recommend"
        }
    }


@app.get("/health", tags=["Système"], summary="Vérification de l'état du serveur (sans toucher à la base)")
def health_check():
    # Volontairement SANS requête SQL : Render appelle cette route en continu, et chaque
    # requête empêcherait la base Neon de s'endormir (100 h de calcul gratuites par mois).
    # Pour vérifier la base, voir /health/db.
    return {"status": "healthy", "database": "not_checked"}


@app.get("/health/db", tags=["Système"], summary="Diagnostic de la connexion à la base (protégé)")
def health_database(request: Request, db: Session = Depends(get_db)):
    """Interroge réellement la base (réveille Neon). Réservé au diagnostic manuel :

    - si HEALTH_DB_TOKEN est défini, l'en-tête X-Health-Token doit le contenir ;
    - sinon la route n'existe qu'en développement (404 sur Render), pour qu'un inconnu
      ne puisse pas consommer les heures de calcul gratuites en l'appelant en boucle.
    """
    expected = os.getenv("HEALTH_DB_TOKEN", "")
    if expected:
        given = request.headers.get("x-health-token", "")
        if not secrets.compare_digest(given.encode(), expected.encode()):
            raise HTTPException(status_code=404, detail="Not Found")
    elif _IS_PRODUCTION:
        raise HTTPException(status_code=404, detail="Not Found")

    try:
        db.execute(text("SELECT 1"))
        movie_count = db.query(Movie).count()
    except Exception:
        raise HTTPException(status_code=503, detail="Base de données injoignable")
    return {
        "status": "healthy",
        "database": "connected",
        "dialect": engine.dialect.name,
        "indexed_movies": movie_count,
    }


# Point d'entrée direct (python backend/main.py) — utilisé par Wasmer Edge.
# Render passe par start.sh/uvicorn et n'exécute jamais ce bloc.
if __name__ == "__main__":
    import uvicorn

    uvicorn.run(app, host="0.0.0.0", port=int(os.getenv("PORT", "8000")))
