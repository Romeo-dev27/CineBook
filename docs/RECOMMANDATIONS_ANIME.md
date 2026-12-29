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
| Mélange, ou titre incertain (sélection à la main) | classement d'origine |

La limite d'un sur cinq est **souple** : s'il ne reste aucun autre titre (filtre très étroit), la
liste est complétée avec des animes plutôt que de rester incomplète.

## Liste « À regarder » (Suggestions Watchlist)

L'écran envoie `from_watchlist: true` à `POST /api/recommend`. La part d'anime suit alors la
**composition** de la liste (tous les titres enregistrés), pour 8 suggestions :

| Liste | Animes proposés |
|---|---|
| Aucun anime | au plus 1, avec le handicap des titres non-anime |
| Anime minoritaire (3 + 1) | au plus 1, jamais forcé |
| Équilibrée (2 + 2) | 4 |
| Anime majoritaire (1 + 3) | 6 (à proportion de la liste) |
| Que des animes | règle « tous anime » ci-dessus, sans quota |

Dans un mélange, il n'y a ni handicap ni bonus : chaque côté a ses places, et les meilleurs titres
les prennent. Tous les titres de la liste, l'anime minoritaire compris, comptent toujours dans le
profil moyen (genres, ambiances, style, époque, rythme). Les titres incertains ne comptent pas dans
la composition. Si un filtre ne laisse pas assez de titres d'un côté, l'autre complète la liste.

À score égal, la plus forte affinité passe d'abord (utile quand beaucoup de titres atteignent 100 %).

## Limites connues

- Une sélection faite à la main qui mélange anime et non-anime suit le classement d'origine : avec
  une Découverte élevée, les animes peuvent y être nombreux.
- La liste « À regarder » comprend aussi les titres « Déjà vus » et « Favoris », comme avant.
- Avec une Découverte élevée, le moteur favorise les titres peu connus : la proximité avec le titre
  choisi diminue, comme avant cette fonction.
- D'autres coproductions japonaises déclarées en anglais par TMDb pourraient apparaître : il faut
  les ajouter à la liste manuelle.

## Tests

```bash
python -m pytest backend/tests/test_anime_recommendations.py
```
