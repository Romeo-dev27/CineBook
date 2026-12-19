import '../services/external_links.dart';

/// Plateforme de streaming (TMDb Watch Provider)
class WatchProvider {
  final int id;
  final String name;
  final String? logoPath;

  /// Type d'offre : abonnement, gratuit, gratuit avec pub, location ou achat.
  /// Absent (anciennes données) : abonnement.
  final String? access;

  /// Lien direct https vers la fiche du titre chez la plateforme, seulement s'il est fourni et valide.
  /// TMDb n'en fournit pas aujourd'hui : le badge reste alors non cliquable.
  final Uri? url;

  const WatchProvider({
    required this.id,
    required this.name,
    this.logoPath,
    this.access,
    this.url,
  });

  bool get hasLink => url != null;

  /// Abonnement ou gratuit : ce sont ces offres qui font un badge « Disponible sur ».
  bool get isBadge =>
      access == null ||
      access == 'abonnement' ||
      access == 'gratuit' ||
      access == 'gratuit avec pub';

  bool get isRental => access == 'location';

  bool get isPurchase => access == 'achat';

  String? get logoUrl => logoPath != null && logoPath!.isNotEmpty
      ? 'https://image.tmdb.org/t/p/w92$logoPath'
      : null;

  factory WatchProvider.fromJson(Map<String, dynamic> json) {
    return WatchProvider(
      id:
          (json['id'] as num?)?.toInt() ??
          (json['provider_id'] as num?)?.toInt() ??
          0,
      name: json['name'] as String? ?? (json['provider_name'] as String? ?? ''),
      logoPath: json['logo_path'] as String?,
      access: json['access'] as String?,
      url: safeExternalUri(json['url']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'logo_path': logoPath,
    if (access != null) 'access': access,
    if (url != null) 'url': url.toString(),
  };
}

/// Modèles de données pour les films CineBook
class MovieBrief {
  final int id;

  /// « movie » (film) ou « tv » (série). Les anciennes réponses sans ce champ sont des films.
  final String mediaType;
  final String title;
  final int year;
  final String? posterPath;
  final String? backdropPath;
  final double voteAverage;
  final int voteCount;
  final double pacing;
  final List<String> genres;
  final List<String> atmosphereTags;
  final List<WatchProvider> streamingProviders;

  /// Plateformes par pays (DZ, FR). Vide avec un ancien serveur.
  final Map<String, List<WatchProvider>> streamingByCountry;

  MovieBrief({
    required this.id,
    this.mediaType = 'movie',
    required this.title,
    required this.year,
    this.posterPath,
    this.backdropPath,
    required this.voteAverage,
    required this.voteCount,
    required this.pacing,
    required this.genres,
    required this.atmosphereTags,
    this.streamingProviders = const [],
    this.streamingByCountry = const {},
  });

  bool get isSeries => mediaType == 'tv';

  /// Plateformes du pays choisi. Un pays sans donnée donne une liste vide (jamais celles d'un autre pays) ;
  /// avec un ancien serveur sans données par pays, on garde l'unique liste qu'il envoie.
  List<WatchProvider> providersFor(String country) =>
      providersForCountry(streamingByCountry, streamingProviders, country);

  /// Libellé court affiché sur les cartes et les fiches.
  String get mediaLabel => isSeries ? 'Série' : 'Film';

  String? get posterUrl => posterPath != null && posterPath!.isNotEmpty
      ? 'https://image.tmdb.org/t/p/w500$posterPath'
      : null;

  String? get backdropUrl => backdropPath != null && backdropPath!.isNotEmpty
      ? 'https://image.tmdb.org/t/p/w1280$backdropPath'
      : null;

  /// Parse les champs communs (MovieDetail hérite de MovieBrief, factorisation
  /// CWE-1005/anti-duplication : un seul extracteur de MovieBrief partagé).
  static MovieBrief fromJson(Map<String, dynamic> json) {
    return MovieBrief(
      id: json['id'] as int,
      mediaType: json['media_type'] == 'tv' ? 'tv' : 'movie',
      title: _titleOrDefault(json),
      year: _intOrDefault(json['year'], 0),
      posterPath: json['poster_path'] as String?,
      backdropPath: json['backdrop_path'] as String?,
      voteAverage: _doubleOrDefault(json['vote_average'], 0.0),
      voteCount: _intOrDefault(json['vote_count'], 0),
      pacing: _doubleOrDefault(json['pacing'], 0.5),
      genres: _listOrEmpty(json['genres']),
      atmosphereTags: _listOrEmpty(json['atmosphere_tags']),
      streamingProviders: _providersOrEmpty(json['streaming_providers']),
      streamingByCountry: providersByCountryFromJson(
        json['streaming_by_country'],
      ),
    );
  }
}

/// Lit {"DZ": [...], "FR": [...]} ; toute autre forme donne une table vide.
Map<String, List<WatchProvider>> providersByCountryFromJson(Object? value) {
  if (value is! Map) return const {};
  return {
    for (final entry in value.entries)
      entry.key.toString().toUpperCase(): _providersOrEmpty(entry.value),
  };
}

/// Choisit les plateformes d'un pays (voir MovieBrief.providersFor).
List<WatchProvider> providersForCountry(
  Map<String, List<WatchProvider>> byCountry,
  List<WatchProvider> legacy,
  String country,
) {
  if (byCountry.isEmpty) return legacy;
  return byCountry[country.toUpperCase()] ?? const [];
}

String _titleOrDefault(Map<String, dynamic> json) =>
    json['title'] as String? ?? 'Sans titre';

int _intOrDefault(Object? v, int fallback) =>
    v == null ? fallback : (v as num).toInt();

double _doubleOrDefault(Object? v, double fallback) =>
    v == null ? fallback : (v as num).toDouble();

List<String> _listOrEmpty(Object? v) {
  final list = v as List<dynamic>?;
  return list?.map((e) => e.toString()).toList() ?? <String>[];
}

List<WatchProvider> _providersOrEmpty(Object? v) {
  final list = v as List<dynamic>?;
  return list
          ?.map((e) => WatchProvider.fromJson(e as Map<String, dynamic>))
          .toList() ??
      <WatchProvider>[];
}

class MovieCatalogueCount {
  final int total;
  final int filtered;

  const MovieCatalogueCount({required this.total, required this.filtered});

  factory MovieCatalogueCount.fromJson(Map<String, dynamic> json) {
    // Pas de valeur par défaut : un compteur absent ou invalide ne doit pas
    // s'afficher comme un vrai nombre (0 ou autre).
    final total = json['total'];
    final filtered = json['filtered'];
    if (total is! num || filtered is! num || total < 0 || filtered < 0) {
      throw const FormatException('Compteur du catalogue invalide');
    }
    return MovieCatalogueCount(
      total: total.toInt(),
      filtered: filtered.toInt(),
    );
  }
}

class ColorPalette {
  final double warmth;
  final double coolness;
  final double avgBrightness;
  final double avgSaturation;
  final double contrast;
  final double colorfulness;
  final double darknessRatio;
  final double vividnessRatio;
  final double tealRatio;
  final double orangeRatio;

  ColorPalette({
    required this.warmth,
    required this.coolness,
    required this.avgBrightness,
    required this.avgSaturation,
    required this.contrast,
    required this.colorfulness,
    required this.darknessRatio,
    required this.vividnessRatio,
    required this.tealRatio,
    required this.orangeRatio,
  });

  factory ColorPalette.fromJson(Map<String, dynamic> json) {
    return ColorPalette(
      warmth: (json['warmth'] as num?)?.toDouble() ?? 0.0,
      coolness: (json['coolness'] as num?)?.toDouble() ?? 0.0,
      avgBrightness: (json['avg_brightness'] as num?)?.toDouble() ?? 0.0,
      avgSaturation: (json['avg_saturation'] as num?)?.toDouble() ?? 0.0,
      contrast: (json['contrast'] as num?)?.toDouble() ?? 0.0,
      colorfulness: (json['colorfulness'] as num?)?.toDouble() ?? 0.0,
      darknessRatio: (json['darkness_ratio'] as num?)?.toDouble() ?? 0.0,
      vividnessRatio: (json['vividness_ratio'] as num?)?.toDouble() ?? 0.0,
      tealRatio: (json['teal_ratio'] as num?)?.toDouble() ?? 0.0,
      orangeRatio: (json['orange_ratio'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Résumé d'une saison de série (numéro, nom, nombre d'épisodes, date de diffusion).
class SeasonInfo {
  final int seasonNumber;
  final String name;
  final int episodeCount;
  final String? airDate;

  const SeasonInfo({
    required this.seasonNumber,
    required this.name,
    required this.episodeCount,
    this.airDate,
  });

  factory SeasonInfo.fromJson(Map<String, dynamic> json) {
    return SeasonInfo(
      seasonNumber: (json['season_number'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? 'Saison',
      episodeCount: (json['episode_count'] as num?)?.toInt() ?? 0,
      airDate: json['air_date'] as String?,
    );
  }
}

class MovieDetail extends MovieBrief {
  final String? originalTitle;
  final String? overview;
  final double popularity;
  final ColorPalette? colorPalette;

  // Séries uniquement (null / vide pour un film)
  final String? originalLanguage;
  final String? firstAirDate;
  final int? numberOfSeasons;
  final int? numberOfEpisodes;
  final String? status;
  final List<SeasonInfo> seasons;

  MovieDetail({
    required super.id,
    super.mediaType,
    required super.title,
    required super.year,
    super.posterPath,
    super.backdropPath,
    required super.voteAverage,
    required super.voteCount,
    required super.pacing,
    required super.genres,
    required super.atmosphereTags,
    super.streamingProviders,
    super.streamingByCountry,
    this.originalTitle,
    this.overview,
    required this.popularity,
    this.colorPalette,
    this.originalLanguage,
    this.firstAirDate,
    this.numberOfSeasons,
    this.numberOfEpisodes,
    this.status,
    this.seasons = const [],
  });

  /// Statut TMDb traduit pour l'affichage.
  String? get statusLabel => switch (status) {
    'Returning Series' => 'En cours',
    'Ended' => 'Terminée',
    'Canceled' => 'Annulée',
    'In Production' => 'En production',
    'Planned' => 'Prévue',
    'Pilot' => 'Pilote',
    final other => other,
  };

  factory MovieDetail.fromJson(Map<String, dynamic> json) {
    // Réutilise MovieBrief.fromJson : factorise le parsing des champs communs.
    final briefFields = MovieBrief.fromJson(json);
    return MovieDetail(
      id: briefFields.id,
      mediaType: briefFields.mediaType,
      title: briefFields.title,
      year: briefFields.year,
      posterPath: briefFields.posterPath,
      backdropPath: briefFields.backdropPath,
      voteAverage: briefFields.voteAverage,
      voteCount: briefFields.voteCount,
      pacing: briefFields.pacing,
      genres: briefFields.genres,
      atmosphereTags: briefFields.atmosphereTags,
      streamingProviders: briefFields.streamingProviders,
      streamingByCountry: briefFields.streamingByCountry,
      originalTitle: json['original_title'] as String?,
      overview: json['overview'] as String?,
      popularity: (json['popularity'] as num?)?.toDouble() ?? 0.0,
      colorPalette: json['color_palette'] != null
          ? ColorPalette.fromJson(json['color_palette'] as Map<String, dynamic>)
          : null,
      originalLanguage: json['original_language'] as String?,
      firstAirDate: json['first_air_date'] as String?,
      numberOfSeasons: (json['number_of_seasons'] as num?)?.toInt(),
      numberOfEpisodes: (json['number_of_episodes'] as num?)?.toInt(),
      status: json['status'] as String?,
      seasons:
          (json['seasons'] as List<dynamic>?)
              ?.map((e) => SeasonInfo.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}
