"""
auth.py — Routes REST pour l'inscription, la connexion et le profil utilisateur
"""

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy.orm import Session

from database import get_db
from models import User, ROLE_USER
from schemas import UserRegister, UserLogin, UserOut, TokenOut
from auth import hash_password, verify_password_and_upgrade, create_user_token, get_current_user
from rate_limit import enforce_sensitive_limit, get_client_ip, make_login_key, reserve_login_attempt, reset

router = APIRouter(prefix="/api/auth", tags=["Authentification & Comptes"])


@router.post(
    "/register",
    response_model=TokenOut,
    status_code=status.HTTP_201_CREATED,
    summary="Créer un nouveau compte utilisateur",
    description="Inscrit un utilisateur avec un email et mot de passe, puis retourne immédiatement son JWT d'authentification."
)
def register(user_data: UserRegister, request: Request, db: Session = Depends(get_db)):
    enforce_sensitive_limit(request, "register")
    email = user_data.email.lower().strip()

    # Vérifier l'unicité de l'email
    existing = db.query(User).filter(User.email == email).first()
    if existing:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Un compte avec cette adresse email existe déjà."
        )

    # Création du compte — le rôle est TOUJOURS USER lors d'une inscription publique
    hashed = hash_password(user_data.password)
    user = User(
        email=email,
        hashed_password=hashed,
        display_name=user_data.display_name,
        role=ROLE_USER,
        is_active=True,
        preferred_genres=[],
        preferred_moods=[],
        preferred_atmospheres=[],
    )
    db.add(user)
    db.commit()
    db.refresh(user)

    # Génération du token JWT
    token = create_user_token(user)

    return TokenOut(
        access_token=token,
        token_type="bearer",
        user=UserOut.model_validate(user)
    )


@router.post(
    "/login",
    response_model=TokenOut,
    summary="Connexion utilisateur",
    description="Authentifie un utilisateur et renvoie son JWT d'accès."
)
def login(credentials: UserLogin, request: Request, db: Session = Depends(get_db)):
    email = credentials.email.lower().strip()
    client_ip = get_client_ip(request)
    limit_keys = (make_login_key(client_ip, email),)

    # La tentative est comptée AVANT la vérification du mot de passe, en une seule transaction : des
    # requêtes simultanées (2 workers) ne peuvent pas toutes passer avant le premier échec enregistré.
    # Une connexion réussie efface le compteur juste après.
    if reserve_login_attempt(*limit_keys):
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Trop de tentatives de connexion. Réessayez dans quelques minutes.",
        )

    user = db.query(User).filter(User.email == email).first()
    valid, new_hash = (False, None)
    if user:
        valid, new_hash = verify_password_and_upgrade(credentials.password, user.hashed_password)

    if not user or not valid:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Identifiants incorrects (email ou mot de passe invalide).",
            headers={"WWW-Authenticate": "Bearer"},
        )

    reset(*limit_keys)
    if new_hash:
        # Migration transparente PBKDF2 -> Argon2id lors de la première connexion réussie
        user.hashed_password = new_hash
        db.commit()

    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Ce compte a été désactivé par un administrateur.",
        )

    token = create_user_token(user)

    return TokenOut(
        access_token=token,
        token_type="bearer",
        user=UserOut.model_validate(user)
    )


@router.get(
    "/me",
    response_model=UserOut,
    summary="Profil de l'utilisateur connecté",
    description="Retourne les informations du compte actuellement authentifié via son Bearer token."
)
def get_me(current_user: User = Depends(get_current_user)):
    return UserOut.model_validate(current_user)
