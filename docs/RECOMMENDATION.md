# Recommendation engine

Implementation: [`backend/scoring.py`](../backend/scoring.py), [`backend/recommender_service.py`](../backend/recommender_service.py), [`backend/anime_affinity.py`](../backend/anime_affinity.py).

This is a content-based engine with explicit rules. It does not learn from other users' behaviour and no model is called when a visitor asks for recommendations.

## Features of a title

| Group | Content | Similarity | Default weight |
| --- | --- | --- | --- |
| Atmosphere | 20 mood tags | cosine | 1.5 |
| Visual | 10 colour measures of TMDB backdrop images | cosine | 1.2 |
| Genre | 19 genres | cosine | 1.0 |
| Pacing | 0 (slow) to 1 (fast) | 1 − difference | 0.8 |
| Era | release year, scaled | 1 − difference | 0.5 |

The affinity is the weighted average of the five similarities. With several reference titles, their vectors are averaged first ("mix").

## Discovery slider

The slider goes from 0 to 1 (default 0.3). With `v` votes:

```text
m = 1 + (4 / log10(v + 10) − 1) × slider × 0.35     clamped to [0.65, 1.45]
score = min(1, affinity × m)
```

Titles with few votes get a bonus and heavily voted ones a small penalty. At 0, the score is the affinity.

## Anime balancing

So that choosing a non-anime title does not fill the list with anime:

- all reference titles non-anime: at most one anime in five results (softened if there are not enough other candidates), and anime gets no discovery bonus and a 5% ranking penalty;
- all reference titles anime: anime candidates get a 5% ranking bonus;
- mixed or uncertain: neutral ranking.

These adjustments change the order only; the displayed percentage is still the score above.

Suggestions built from the watchlist follow the anime share of that list. Full rules (French): [RECOMMANDATIONS_ANIME.md](RECOMMANDATIONS_ANIME.md).

## Filters and results

Reference titles and explicitly excluded ones are never returned. Results can be filtered by platform, country (DZ or FR) and media type. `top_n` ranges from 1 to 20 (default 5). Each result carries its sub-scores and a text explanation.

## Known limits

- Mood tags are mostly produced by rules from genres, keywords and synopses; only a small part comes from a language model. They are approximations.
- The visual features describe the colours of promotional images, not the cinematography of the whole film.
- There is no offline evaluation of recommendation quality against user ratings.
