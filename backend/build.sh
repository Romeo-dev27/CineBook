#!/usr/bin/env bash
# build.sh — Script de build pour Render (Environnement Python)
set -o errexit

echo "🚀 Installation des dépendances Backend..."
pip install --upgrade pip
if [ -f "backend/requirements.txt" ]; then
  pip install -r backend/requirements.txt
elif [ -f "requirements.txt" ]; then
  pip install -r requirements.txt
fi

# Le build n'écrit JAMAIS dans la base : le catalogue se remplit uniquement
# à la main (python -m backend.seed_db), jamais ici.

echo "✅ Build Backend Render terminé avec succès !"
