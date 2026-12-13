"""
promote_admin.py — Outil CLI sécurisé pour promouvoir ou créer un compte ADMIN CineBook

Usage :
  # Promouvoir un compte existant en ADMIN :
  python backend/promote_admin.py --email admin@example.com

  # Créer un nouvel administrateur si le compte n'existe pas encore :
  python backend/promote_admin.py --email admin@example.com --create
  (le mot de passe sera demandé de façon masquée dans le terminal)
"""

import argparse
import getpass
import sys
from pathlib import Path

_backend_dir = str(Path(__file__).resolve().parent)
if _backend_dir not in sys.path:
    sys.path.insert(0, _backend_dir)

from auth import hash_password
from database import SessionLocal, engine
from migrations import run_safe_migrations
from models import User, ROLE_ADMIN
from schemas import PASSWORD_MIN_LENGTH


def promote_or_create_admin(
    email: str,
    create_if_missing: bool = False,
    password: str | None = None,
    display_name: str | None = None,
) -> User:
    run_safe_migrations(engine)
    clean_email = email.strip().lower()
    if "@" not in clean_email or "." not in clean_email.split("@")[-1]:
        raise ValueError("Adresse email invalide.")

    db = SessionLocal()
    try:
        user = db.query(User).filter(User.email == clean_email).first()
        if user:
            user.role = ROLE_ADMIN
            user.is_active = True
            if display_name:
                user.display_name = display_name.strip()
            db.commit()
            db.refresh(user)
            return user

        if not create_if_missing:
            raise LookupError(
                f"Aucun compte trouvé pour '{clean_email}'. "
                "Ajoutez --create pour créer un nouveau compte administrateur."
            )

        pwd = password or getpass.getpass(
            f"Mot de passe administrateur (min. {PASSWORD_MIN_LENGTH} caractères) : "
        )
        if len(pwd) < PASSWORD_MIN_LENGTH:
            raise ValueError(
                f"Le mot de passe doit contenir au moins {PASSWORD_MIN_LENGTH} caractères."
            )
        if password is None:
            confirm = getpass.getpass("Confirmez le mot de passe : ")
            if pwd != confirm:
                raise ValueError("Les mots de passe ne correspondent pas.")

        new_admin = User(
            email=clean_email,
            hashed_password=hash_password(pwd),
            display_name=display_name.strip() if display_name else None,
            role=ROLE_ADMIN,
            is_active=True,
            preferred_genres=[],
            preferred_moods=[],
            preferred_atmospheres=[],
        )
        db.add(new_admin)
        db.commit()
        db.refresh(new_admin)
        return new_admin
    finally:
        db.close()


def main() -> None:
    parser = argparse.ArgumentParser(description="Promouvoir ou créer un administrateur CineBook.")
    parser.add_argument("--email", required=True, help="Email du compte à promouvoir ou créer")
    parser.add_argument("--create", action="store_true", help="Créer le compte s'il n'existe pas")
    parser.add_argument("--display-name", default=None, help="Nom d'affichage optionnel")
    args = parser.parse_args()

    try:
        admin = promote_or_create_admin(
            email=args.email,
            create_if_missing=args.create,
            display_name=args.display_name,
        )
        print(f"Succès : '{admin.email}' (id={admin.id}) possède maintenant le rôle {admin.role}.")
    except Exception as exc:
        print(f"Erreur : {exc}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
