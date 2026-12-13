"""
auth.py — Sécurité, Hachage de mot de passe et Gestion des JWT pour CineBook

Fournit :
- Hachage Argon2id (argon2-cffi) pour les nouveaux mots de passe
- Vérification des anciens hachages PBKDF2-SHA256, avec migration transparente vers Argon2id
- Génération et vérification de jetons JWT conformes RFC 7519 (compatibles Supabase)
- Révocation des jetons via `token_version` (incrémenté au changement de mot de passe)
- Dépendance FastAPI get_current_user pour protéger les routes
"""

import os
import sys
import hmac
import hashlib
import secrets
from datetime import datetime, timedelta, timezone
from typing import Optional, Dict, Any, Tuple

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError, VerifyMismatchError
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from sqlalchemy.orm import Session

from database import get_db
from models import User, ROLE_ADMIN, ROLE_USER

# ── Configuration des clés ────────────────────────────────────────────────────
# Sur Render (variable RENDER définie automatiquement), JWT_SECRET est obligatoire :
# sans secret stable, les sessions seraient invalidées à chaque redémarrage et
# un secret ouvert dans le dépôt permettrait de forger des jetons.
# En local, une clé éphémère est générée à défaut.
_IS_PRODUCTION = bool(os.getenv("RENDER"))
JWT_SECRET = os.getenv("JWT_SECRET", "")
if not JWT_SECRET:
    if _IS_PRODUCTION:
        raise RuntimeError("JWT_SECRET doit être défini en production.")
    JWT_SECRET = secrets.token_hex(32)
    print("[WARN] JWT_SECRET absent - tokens invalides a chaque redemarrage.", file=sys.stderr)
JWT_ALGORITHM = "HS256"
ACCESS_TOKEN_EXPIRE_DAYS = 7

# Schéma HTTP Bearer standard
security_scheme = HTTPBearer(auto_error=False)

# Argon2id avec les paramètres par défaut d'argon2-cffi (conformes RFC 9106)
_password_hasher = PasswordHasher()


# ── Fonctions de Hachage de Mots de Passe ──────────────────────────────────────

def hash_password(password: str) -> str:
    """Hache un mot de passe avec Argon2id (sel aléatoire généré par la bibliothèque)."""
    return _password_hasher.hash(password)


def _verify_legacy_pbkdf2(plain_password: str, hashed_password: str) -> bool:
    """Vérifie un ancien hachage PBKDF2 au format `pbkdf2:sha256:N$salt$hash`."""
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


def verify_password_and_upgrade(plain_password: str, hashed_password: str) -> Tuple[bool, Optional[str]]:
    """
    Vérifie un mot de passe et renvoie (valide, nouveau_hash_ou_None).

    Si le mot de passe est valide mais stocké avec l'ancien schéma PBKDF2, un nouveau
    hachage Argon2id est retourné pour être enregistré : la migration se fait donc
    au fil des connexions, sans réinitialiser aucun compte.
    """
    if not hashed_password:
        return False, None

    if hashed_password.startswith("$argon2"):
        try:
            _password_hasher.verify(hashed_password, plain_password)
        except (VerifyMismatchError, VerificationError, InvalidHashError):
            return False, None
        if _password_hasher.check_needs_rehash(hashed_password):
            return True, hash_password(plain_password)
        return True, None

    if _verify_legacy_pbkdf2(plain_password, hashed_password):
        return True, hash_password(plain_password)
    return False, None


def verify_password(plain_password: str, hashed_password: str) -> bool:
    """Vérifie un mot de passe (Argon2id ou ancien PBKDF2) sans migration."""
    valid, _ = verify_password_and_upgrade(plain_password, hashed_password)
    return valid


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


def create_user_token(user: User) -> str:
    """Crée le jeton d'accès d'un utilisateur, lié à sa version de jeton courante."""
    return create_access_token({
        "sub": str(user.id),
        "email": user.email,
        "role": user.role,
        "tv": int(user.token_version or 0),
    })


def decode_access_token(token: str) -> Optional[Dict[str, Any]]:
    """Décode et valide la signature et l'expiration d'un JWT."""
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
        return payload
    except jwt.PyJWTError:
        return None


def _token_belongs_to_account(payload: Dict[str, Any], user: User) -> bool:
    """
    Vérifie que le jeton a bien été émis pour CE compte, pas seulement pour son id.

    Un id peut être réattribué : SQLite réutilise celui d'un compte supprimé, et la base
    repart de zéro sur Render Free alors que JWT_SECRET reste le même. L'email doit donc
    correspondre, et le jeton ne peut pas être antérieur à la création du compte.
    """
    if payload.get("email") != user.email:
        return False
    issued_at = payload.get("iat")
    if not isinstance(issued_at, (int, float)):
        return False
    if user.created_at is None:  # compte historique sans date de création
        return True
    # `iat` est arrondi à la seconde ; created_at est enregistré en UTC sans fuseau.
    return issued_at >= int(user.created_at.replace(tzinfo=timezone.utc).timestamp())


# ── Dépendance FastAPI pour récupérer l'utilisateur connecté ──────────────────

def get_current_user(
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security_scheme),
    db: Session = Depends(get_db)
) -> User:
    """
    Extrait l'utilisateur à partir du Bearer Token dans l'en-tête Authorization.
    Lève un code 401 si le token est manquant, corrompu, expiré ou révoqué.
    """
    unauthorized_headers = {"WWW-Authenticate": "Bearer"}

    if not credentials or not credentials.credentials:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authentification requise. Aucun jeton Bearer fourni.",
            headers=unauthorized_headers,
        )

    payload = decode_access_token(credentials.credentials)
    if not payload:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Jeton invalide ou session expirée. Veuillez vous reconnecter.",
            headers=unauthorized_headers,
        )

    try:
        user_id = int(payload.get("sub") or payload.get("user_id"))
    except (TypeError, ValueError):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Jeton malformé : identifiant utilisateur absent.",
            headers=unauthorized_headers,
        )

    user = db.query(User).filter(User.id == user_id).first()
    if not user:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Compte utilisateur introuvable ou supprimé.",
            headers=unauthorized_headers,
        )

    if not _token_belongs_to_account(payload, user):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Session révoquée. Veuillez vous reconnecter.",
            headers=unauthorized_headers,
        )

    # Les jetons émis avant un changement de mot de passe (ou une révocation) sont refusés.
    # Les anciens jetons sans claim `tv` restent valides tant que la version reste à 0.
    try:
        token_version = int(payload.get("tv", 0))
    except (TypeError, ValueError):
        token_version = -1
    if token_version != int(user.token_version or 0):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Session révoquée. Veuillez vous reconnecter.",
            headers=unauthorized_headers,
        )

    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Ce compte a été désactivé par un administrateur.",
        )

    return user


def require_admin(current_user: User = Depends(get_current_user)) -> User:
    """Vérifie strictement côté serveur que l'utilisateur possède le rôle ADMIN."""
    if (current_user.role or ROLE_USER).upper() != ROLE_ADMIN:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Accès refusé : privilèges administrateur requis.",
        )
    return current_user


def count_other_active_admins(db: Session, user_id: int) -> int:
    """Administrateurs actifs hors `user_id` : protège le dernier compte administrateur."""
    return (
        db.query(User)
        .filter(User.role == ROLE_ADMIN, User.is_active == True, User.id != user_id)  # noqa: E712
        .count()
    )
