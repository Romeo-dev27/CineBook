import 'movie.dart';

/// Poids de personnalisation de la similarité cosinus
class RecommendationWeights {
  final double atmosphere;
  final double visual;
  final double genre;
  final double era;
  final double pacing;

  const RecommendationWeights({
    this.atmosphere = 1.5,
    this.visual = 1.2,
    this.genre = 1.0,
    this.era = 0.5,
    this.pacing = 0.8,
  });

  RecommendationWeights copyWith({
    double? atmosphere,
    double? visual,
    double? genre,
    double? era,
    double? pacing,
  }) {
    return RecommendationWeights(
      atmosphere: atmosphere ?? this.atmosphere,
      visual: visual ?? this.visual,
      genre: genre ?? this.genre,
      era: era ?? this.era,
      pacing: pacing ?? this.pacing,
    );
  }

  Map<String, dynamic> toJson() => {
    'atmosphere': atmosphere,
    'visual': visual,
    'genre': genre,
    'era': era,
    'pacing': pacing,
  };

  // Presets prédéfinis pour faciliter la navigation
  static const RecommendationWeights equilibre = RecommendationWeights(
    atmosphere: 1.5,
    visual: 1.2,
    genre: 1.0,
    era: 0.5,
    pacing: 0.8,
  );

  static const RecommendationWeights ambiancePure = RecommendationWeights(
    atmosphere: 2.5,
    visual: 1.0,
    genre: 0.3,
    era: 0.2,
    pacing: 0.5,
  );

  static const RecommendationWeights esthetiqueVisuelle = RecommendationWeights(
    atmosphere: 1.0,
    visual: 2.8,
    genre: 0.4,
    era: 0.2,
    pacing: 0.4,
  );

  static const RecommendationWeights rythmeEtGenre = RecommendationWeights(
    atmosphere: 0.6,
    visual: 0.5,
    genre: 2.0,
    era: 0.5,
    pacing: 2.0,
  );

  static const RecommendationWeights inspirationWatchlist =
      RecommendationWeights(
        atmosphere: 2.2,
        visual: 1.6,
        genre: 0.6,
        era: 0.4,
        pacing: 1.0,
      );
}

/// Un film recommandé avec son score mathématique et son explication
class RecommendationItem {
  final int id;
  final String mediaType;
  final String title;
  final int year;
  final String? posterPath;
  final String? backdropPath;
  final double voteAverage;
  final int voteCount;
  final List<String> genres;
  final List<String> atmosphereTags;
  final double pacing;
  final double score;
  final double baseSimilarity;
  final double discoveryFactor;
  final Map<String, double> subScores;
  final String explanation;
  final List<WatchProvider> streamingProviders;
  final Map<String, List<WatchProvider>> streamingByCountry;

  RecommendationItem({
    required this.id,
    this.mediaType = 'movie',
    required this.title,
    required this.year,
    this.posterPath,
    this.backdropPath,
    required this.voteAverage,
    required this.voteCount,
    required this.genres,
    required this.atmosphereTags,
    required this.pacing,
    required this.score,
    required this.baseSimilarity,
    required this.discoveryFactor,
    required this.subScores,
    required this.explanation,
    this.streamingProviders = const [],
    this.streamingByCountry = const {},
  });

  /// Plateformes du pays choisi (voir MovieBrief.providersFor).
  List<WatchProvider> providersFor(String country) =>
      providersForCountry(streamingByCountry, streamingProviders, country);

  String? get posterUrl => posterPath != null && posterPath!.isNotEmpty
      ? 'https://image.tmdb.org/t/p/w500$posterPath'
      : null;

  String? get backdropUrl => backdropPath != null && backdropPath!.isNotEmpty
      ? 'https://image.tmdb.org/t/p/w1280$backdropPath'
      : null;

  bool get isSeries => mediaType == 'tv';

  bool get isDiscoveryGem => discoveryFactor > 1.05;

  MovieBrief toMovieBrief() {
    return MovieBrief(
      id: id,
      mediaType: mediaType,
      title: title,
      year: year,
      posterPath: posterPath,
      backdropPath: backdropPath,
      voteAverage: voteAverage,
      voteCount: voteCount,
      pacing: pacing,
      genres: List.unmodifiable(genres),
      atmosphereTags: List.unmodifiable(atmosphereTags),
      streamingProviders: streamingProviders,
      streamingByCountry: streamingByCountry,
    );
  }

  factory RecommendationItem.fromJson(Map<String, dynamic> json) {
    // Réutilise le parsing commun via MovieBrief, puis ajoute les champs propres.
    final briefFields = MovieBrief.fromJson(json);

    final rawSub = json['sub_scores'] as Map<String, dynamic>? ?? {};
    final subMap = <String, double>{};
    rawSub.forEach((k, v) {
      if (v is num) subMap[k] = v.toDouble();
    });

    return RecommendationItem(
      id: briefFields.id,
      mediaType: briefFields.mediaType,
      title: briefFields.title,
      year: briefFields.year,
      posterPath: briefFields.posterPath,
      backdropPath: briefFields.backdropPath,
      voteAverage: briefFields.voteAverage,
      voteCount: briefFields.voteCount,
      genres: briefFields.genres,
      atmosphereTags: briefFields.atmosphereTags,
      streamingProviders: briefFields.streamingProviders,
      streamingByCountry: briefFields.streamingByCountry,
      pacing: briefFields.pacing,
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
      baseSimilarity: (json['base_similarity'] as num?)?.toDouble() ?? 0.0,
      discoveryFactor: (json['discovery_factor'] as num?)?.toDouble() ?? 1.0,
      subScores: subMap,
      explanation: json['explanation'] as String? ?? '',
    );
  }
}

/// Réponse complète du endpoint /api/recommend
class RecommendResponse {
  final MovieBrief referenceMovie;
  final List<MovieBrief> referenceMovies;
  final List<RecommendationItem> recommendations;

  RecommendResponse({
    required this.referenceMovie,
    this.referenceMovies = const [],
    required this.recommendations,
  });

  factory RecommendResponse.fromJson(Map<String, dynamic> json) {
    final refList =
        (json['reference_movies'] as List<dynamic>?)
            ?.map((e) => MovieBrief.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];

    MovieBrief singleRef;
    if (json['reference_movie'] != null) {
      singleRef = MovieBrief.fromJson(
        json['reference_movie'] as Map<String, dynamic>,
      );
    } else if (refList.isNotEmpty) {
      singleRef = refList.first;
    } else {
      throw Exception(
        'Aucun film de référence dans la réponse de recommandation',
      );
    }

    return RecommendResponse(
      referenceMovie: singleRef,
      referenceMovies: refList.isNotEmpty ? refList : [singleRef],
      recommendations:
          (json['recommendations'] as List<dynamic>?)
              ?.map(
                (e) => RecommendationItem.fromJson(e as Map<String, dynamic>),
              )
              .toList() ??
          [],
    );
  }
}
