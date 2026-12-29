# Recommandations adaptées : anime ou non

## Le problème

Le moteur ne savait pas qu'un anime n'est pas la même chose qu'un autre titre d'animation. En
montant le curseur « Découverte », choisir *Spider-Man* pouvait proposer *My Hero Academia*.

## Comment un anime est reconnu

| Signal | Résultat |
|---|---|
| Pas le genre Animation | non-anime (les séries japonaises avec acteurs aussi) |
| Animation en japonais | anime |
| Animation chinoise ou coréenne | **incertain** : limité comme un anime, jamais favorisé |
| Animation dans une autre langue | non-anime (Pixar, Spider-Verse, Wakfu…) |
| Animation sans langue connue | anime si le titre original contient des kanas, sinon incertain |

La langue originale (*original language*) vient de TMDb. Les films importés avant cette fonction
n'en ont pas en base : [`backend/data/animation_languages.json`](../backend/data/animation_languages.json)
donne celle des films d'animation du catalogue. Les films importés ensuite l'enregistrent.

Deux séries japonaises que TMDb déclare en anglais (*Cyberpunk: Edgerunners*, *Lazarus*) sont
listées à la main dans [`backend/anime_affinity.py`](../backend/anime_affinity.py).

## Comment le classement change

Le **pourcentage affiché ne change pas** (affinité × Découverte). Seul le choix des titres change.

| Titres choisis | Règle |
|---|---|
| Tous non-anime | un anime a un handicap de 5 %, n'a pas le bonus Découverte, et ne dépasse pas 1 place sur 5 |
| Tous anime | les autres animes ont un avantage de 5 %, sans quota |
| Mélange, ou titre incertain | classement d'origine |

La limite d'un sur cinq est **souple** : s'il ne reste aucun autre titre (filtre très étroit), la
liste est complétée avec des animes plutôt que de rester incomplète.

À score égal, la plus forte affinité passe d'abord (utile quand beaucoup de titres atteignent 100 %).

## Limites connues

- Une sélection ou une liste « À regarder » qui mélange anime et non-anime suit le classement
  d'origine : avec une Découverte élevée, les animes peuvent y être nombreux.
- Avec une Découverte élevée, le moteur favorise les titres peu connus : la proximité avec le titre
  choisi diminue, comme avant cette fonction.
- D'autres coproductions japonaises déclarées en anglais par TMDb pourraient apparaître : il faut
  les ajouter à la liste manuelle.

## Tests

```bash
python -m pytest backend/tests/test_anime_recommendations.py
```
