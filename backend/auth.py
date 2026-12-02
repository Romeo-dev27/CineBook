"""
auth.py — Sécurité, Hachage de mot de passe et Gestion des JWT pour CineBook

Fournit :
- Hachage cryptographique sécurisé PBKDF2-HMAC-SHA256 (résistant aux attaques par timing)
- Génération et vérification de jetons JWT conformes RFC 7519 (compatibles Supabase)
- Dépendance FastAPI get_current_user pour protéger les routes de Watchlist
"""

import os
import sys
import hmac
import hashlib
import secrets
from datetime import datetime, timedelta, timezone
from typing import Optional, Dict, Any

import jwt
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from sqlalchemy.orm import Session

from database import get_db
from models import User

# Configuration des clés
# Sans JWT_SECRET explicite, on génère une clé éphémère plutôt que d'utiliser un
# secret publié dans le dépôt : les jetons deviennent alors invalides à chaque
# redémarrement, ce qui force la configuration réelle en production.
JWT_SECRET = os.getenv("JWT_SECRET") or secrets.token_hex(32)
if not os.getenv("JWT_SECRET"):
    print("[WARN] JWT_SECRET absent - tokens invalides a chaque redemarrage.", file=sys.stderr)
JWT_ALGORITHM = "HS256"
ACCESS_TOKEN_EXPIRE_DAYS = 7

# Schéma HTTP Bearer standard
security_scheme = HTTPBearer(auto_error=False)


# ── Fonctions de Hachage de Mots de Passe ──────────────────────────────────────

def hash_password(password: str) -> str:
    """Hache un mot de passe en utilisant PBKDF2 avec SHA-256 et un sel aléatoire."""
    salt = secrets.token_bytes(16)
    iterations = 100_000
    derived = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations)
    return f"pbkdf2:sha256:{iterations}${salt.hex()}${derived.hex()}"


def verify_password(plain_password: str, hashed_password: str) -> bool:
    """Vérifie un mot de passe en temps constant pour éviter les attaques temporelles."""
    try:
        parts = hashed_password.split("$")
        if len(parts) != 3:
            return False
        meta, salt_hex, hash_hex = parts
        iterations = int(meta.split(":")[-1])
        salt = bytes.fromhex(salt_hex)
        expected_hash = bytes.fromhex(hash_hex)

        derived = hashlib.pbkdf2_hmac("sha256", plain_password.encode("utf-8"), salt, iterations)
        return hmac.compare_digest(derived, expected_hash)
    except Exception:
        return False


# ── Gestion des Tokens JWT ────────────────────────────────────────────────────

def create_access_token(data: Dict[str, Any], expires_delta: Optional[timedelta] = None) -> str:
    """Crée un jeton d'accès JWT signé."""
    to_encode = data.copy()
    if expires_delta:
        expire = datetime.now(timezone.utc) + expires_delta
    else:
        expire = datetime.now(timezone.utc) + timedelta(days=ACCESS_TOKEN_EXPIRE_DAYS)

    to_encode.update({"exp": expire, "iat": datetime.now(timezone.utc)})
    return jwt.encode(to_encode, JWT_SECRET, algorithm=JWT_ALGORITHM)


def decode_access_token(token: str) -> Optional[Dict[str, Any]]:
    """Décode et valide la signature et l'expiration d'un JWT."""
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
        return payload
    except jwt.PyJWTError:
        return None


# ── Dépendance FastAPI pour récupérer l'utilisateur connecté ──────────────────

def get_current_user(
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_scheme),
    db: Session = Depends(get_db)
) -> User:
    """
    Extrait l'utilisateur à partir du Bearer Token dans l'en-tête Authorization.
    Lève un code 401 si le token est manquant, corrompu ou expiré.
    """
    if not credentials or not credentials.credentials:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authentification requise. Aucun jeton Bearer fourni.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    payload = decode_access_token(credentials.credentials)
    if not payload:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Jeton invalide ou session expirée. Veuillez vous reconnecter.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    user_id = payload.get("sub") or payload.get("user_id")
    if not user_id:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Jeton malformé : identifiant utilisateur absent.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    user = db.query(User).filter(User.id == int(user_id)).first()
    if not user:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Compte utilisateur introuvable ou supprimé.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Ce compte a été désactivé par un administrateur.",
        )

    return user


def require_admin(current_user: User = Depends(get_current_user)) -> User:
    """Vérifie strictement côté serveur que l'utilisateur possède le rôle ADMIN."""
    if (current_user.role or "USER").upper() != "ADMIN":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Accès refusé : privilèges administrateur requis.",
        )
    return current_user
