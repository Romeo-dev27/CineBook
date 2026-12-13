# CineBook — Frontend

Application Flutter Web de CineBook : recherche de films, recommandations selon l'atmosphère,
l'esthétique et le rythme, watchlist, profil et espace d'administration. Elle consomme l'API
FastAPI du dossier [`backend/`](../backend).

Prérequis : Flutter ≥ 3.38 (Dart ≥ 3.10.4). Le déploiement utilise Flutter 3.38.5.

## Lancer en local

Démarrer d'abord le backend (voir le [README principal](../README.md)), puis :

```bash
flutter pub get
flutter run -d chrome --web-port 8080
```

## Configuration

`API_URL` est fixée à la compilation. Sa valeur par défaut est `http://127.0.0.1:8000/api`.

```bash
flutter run -d chrome --web-port 8080 --dart-define=API_URL=https://votre-backend/api
```

API de production : `https://cinebook-backend-plpt.onrender.com/api`.

## Vérifier

```bash
flutter analyze
flutter test
```

## Déploiement

Vercel exécute [`build.sh`](./build.sh), configuré par [`vercel.json`](./vercel.json). Voir
[DEPLOYMENT.md](../DEPLOYMENT.md).
