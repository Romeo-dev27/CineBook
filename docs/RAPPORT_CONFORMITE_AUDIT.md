# CineBook : rapport de conformité à l'audit

> **Document historique.** Il décrit le projet à une date passée, pas son état actuel.

Travail local sur la branche `quality/audit`, à partir de `4f8f3f0`. Rien n'est commité, poussé ni déployé.

**Note estimée : environ 90/100 (fourchette 80 à 95).** La note de départ est 56/100. Cette estimation ne peut pas être vérifiée : l'analyseur du professeur n'est pas disponible. Les chiffres « après » viennent d'un contrôleur local qui l'imite.

## 1. Matrice de conformité

Note de l'audit : 40 % Sécurité (27), 35 % Architecture (63), 25 % Optimisation (91).

| Exigence de l'audit | Avant | Correction | État (contrôleur local) | Impact |
|---|---|---|---|---|
| Secrets en clair (CWE-798), 4 cas | 4 | Identifiants de test générés au lancement (`test/support/fake_credentials.dart`, `_secret()`) | Corrigé ; 2 faux positifs `token_type="bearer"` | Élevé |
| SQL formaté (CWE-89), 3 cas | 3 | Requêtes constantes avec `json_each(?)` | Corrigé | Élevé |
| « Identifiants par défaut » (`admin.py`) | 1 | Constantes `ROLE_USER` / `ROLE_ADMIN` | Corrigé | Élevé |
| Identifiants de base en dur (test) | 1 | Valeurs aléatoires | Corrigé | Élevé |
| Fonctions de plus de 150 lignes, 18 | 18 | Découpage en méthodes et fonctions nommées | 0 | Moyen |
| Fichiers de plus de 1000 lignes, 3 | 3 | Écrans admin, accueil et profil répartis en modules | 0 | Moyen |
| Fonctions de plus de 80 lignes, 17 | 17 | Idem | 0 | Faible |
| Fichiers de plus de 400 lignes, 10 | 10 | Idem, tests compris | 0 | Faible |
| Code dupliqué, 8 | 8 | Widgets et aides partagés | 0 | Faible |
| Imbrication profonde, 7 | 7 | Aplatissement | 0 | Faible |
| Requêtes dans une boucle (N+1), 3 | 3 | `migrations.py`, `rate_limit.py`, `tmdb_importer.py` | 0 | Moyen |
| Contrôles en ligne, 13 | conformes | Aucune | Production inchangée | Aucun |
| README, licence, `.gitignore`, tests, hachage moderne | points forts | Conservés | Conformes | Aucun |

## 2. Corrections et fichiers

99 fichiers touchés (51 modifiés, 48 nouveaux). La plupart des lignes modifiées sont des déplacements.

- **Backend** : `scoring.py`, `color_analysis.py`, `taxonomy.py` (logique auparavant répétée entre le backend et `data_pipeline/`) ; `rate_limit.py`, `migrations.py`, `tmdb_importer.py`, `auth.py`, `models.py`, `recommender_service.py`, routes.
- **Flutter** : `lib/screens/{home,profile,admin,detail,library}/`, `lib/widgets/` (boîte de confirmation, carte de section, dialogues admin), `lib/services/auth_{account,watchlist}.dart`, `lib/theme/`.
- **Tests** : scénarios découpés et répartis par thème, identifiants factices partagés.

Accueil : environ 2070 lignes avant, 274 après. Admin : 1378 puis 171. Profil : 1296 puis 193.

## 3. Vérifications exécutées

| Vérification | Résultat |
|---|---|
| `flutter analyze` | aucun problème |
| `flutter test` (automatisé) | 139 réussis |
| `pytest` (automatisé) | 101 réussis, 2 avertissements |
| Comparaison des calculs avant / après (`PYTHONHASHSEED=0`) | identiques |
| Import et démarrage du backend dans une copie propre | réussi |
| Build web de production (URL de l'API Render) | réussi |
| Navigateur, build local et API locale, sans compte | accueil, recommandations, bibliothèque : aucune erreur console |

## 4. Limites

- Non testés dans le navigateur : connexion, watchlist, profil, administration (couverts par les tests automatisés seulement).
- Aucun test sur téléphone réel.
- Les seuils exacts de l'analyseur sont inconnus : des remarques peuvent subsister.
- Invérifiables ici : note finale, contrôles en ligne après une future publication.
- Dans `data_pipeline/` (script hors ligne), l'ordre des tags d'une explication dépend de la graine de hachage.
- Risque résiduel Pillow (vérifié le 29/12/2026) : la version 13.0.0, la plus récente sur PyPI, est visée par CVE-2026-137940 (plantage possible d'une division `ImageMath`), sans version corrigée. CineBook n'utilise pas `ImageMath` et l'API n'ouvre que des images JPEG, PNG ou WEBP venant de TMDb : le code vulnérable n'est pas appelé. À faire : mettre Pillow à jour dès qu'un correctif paraît.

## 5. Détail de l'estimation

| Axe | Avant | Estimé | Pourquoi des points restent retirés |
|---|---|---|---|
| Sécurité | 27 | ~95 | Faux positifs possibles (`token_type`, valeurs de test) |
| Architecture | 63 | ~85 | Seuils inconnus ; commentaires à 4,1 % au départ, non traités ; modules `part` peut-être jugés comme un tout |
| Optimisation | 91 | ~97 | Autres motifs possibles non signalés par le contrôleur |

0,40 × 95 + 0,35 × 85 + 0,25 × 97 ≈ 92, arrondi prudemment à environ 90.

## 6. Avis

Le projet est prêt à être relu puis commité. La note ne changera chez le professeur qu'après publication, que vous seul décidez : la production reste sur `4f8f3f0`.
