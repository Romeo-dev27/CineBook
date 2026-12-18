# CineBook — Frontend

Application Flutter Web de CineBook : recherche de films, recommandations selon l'atmosphère,
l'esthétique et le rythme, watchlist, profil et espace d'administration. Elle consomme l'API
FastAPI du dossier [`backend/`](../backend).

Prérequis : Flutter ≥ 3.38 (Dart ≥ 3.10.4). Le déploiement utilise Flutter 3.38.5.

## Interface

Direction « Séance de nuit » : affiches d'abord, noir de salle, or du logo en accent, titres
en Bodoni Moda. Thèmes sombre et clair (bouton soleil/lune de la barre du haut).

- **Points de rupture :** ordinateur à partir de 960 px, mobile sous 600 px. Sous 960 px, la
  navigation (Découvrir, Bibliothèque, Watchlist) passe dans une barre du bas.
- **Accueil :** `PosterPickTile` (`lib/widgets/poster_pick_tile.dart`) : rail d'affiches qui
  remplit la largeur (104 à 180 px par affiche) et défile à l'horizontale quand il manque de
  place. Sur ordinateur, la sélection (gauche) et les résultats (droite) défilent chacun de
  leur côté sous le rail.
- **Résultats :** `RecommendationCard` (affiche, rang, affinité, plateformes, « Ajouter au mix »,
  explication repliée) dans `RecommendationGrid` (`lib/widgets/recommendation_grid.dart`) :
  2 colonnes sur mobile, jusqu'à 6 sur grand écran, lignes de hauteur égale. La même grille sert
  pour les films proches d'une fiche (rail horizontal sous 700 px) et les suggestions de Watchlist.
- **Bibliothèque :** filtres sur une ligne à partir de 980 px, bouton « Réinitialiser » quand un
  filtre est actif.
- **Couleurs :** `lib/theme/app_colors.dart` (`CineBookColors.dark` et `.light`).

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
