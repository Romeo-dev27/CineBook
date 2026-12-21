import 'movie.dart';
import 'user.dart';

/// Répartition exacte entre films et séries.
class MediaBreakdown {
  final int movies;
  final int series;

  const MediaBreakdown({this.movies = 0, this.series = 0});

  int get total => movies + series;

  factory MediaBreakdown.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return const MediaBreakdown();
    return MediaBreakdown(
      movies: (json['movies'] as num?)?.toInt() ?? 0,
      series: (json['series'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Un genre présent dans les favoris : nombre de favoris concernés et part en %.
class ProfileGenre {
  final String name;
  final int count;
  final double percent;

  const ProfileGenre({
    required this.name,
    required this.count,
    required this.percent,
  });

  factory ProfileGenre.fromJson(Map<String, dynamic> json) => ProfileGenre(
    name: json['name'] as String,
    count: (json['count'] as num).toInt(),
    percent: (json['percent'] as num).toDouble(),
  );
}

/// Réponse de GET /api/profile/cinema (statistiques de l'utilisateur connecté).
class CinemaProfile {
  final int watchlistTotal;
  final MediaBreakdown library;
  final MediaBreakdown favorites;
  final MediaBreakdown watched;
  final MediaBreakdown toWatch;
  final MediaBreakdown history;
  final List<ProfileGenre> favoriteGenres;
  final List<MovieBrief> favoritesPreview;
  final List<ViewingHistoryItem> recentHistory;

  const CinemaProfile({
    this.watchlistTotal = 0,
    this.library = const MediaBreakdown(),
    this.favorites = const MediaBreakdown(),
    this.watched = const MediaBreakdown(),
    this.toWatch = const MediaBreakdown(),
    this.history = const MediaBreakdown(),
    this.favoriteGenres = const [],
    this.favoritesPreview = const [],
    this.recentHistory = const [],
  });

  /// Aucun favori, aucune watchlist et aucun historique.
  bool get isEmpty =>
      watchlistTotal == 0 && history.total == 0 && favorites.total == 0;

  factory CinemaProfile.fromJson(Map<String, dynamic> json) {
    List<T> list<T>(String key, T Function(Map<String, dynamic>) parse) =>
        ((json[key] as List<dynamic>?) ?? const [])
            .map((e) => parse(e as Map<String, dynamic>))
            .toList();

    return CinemaProfile(
      watchlistTotal: (json['watchlist_total'] as num?)?.toInt() ?? 0,
      library: MediaBreakdown.fromJson(json['library']),
      favorites: MediaBreakdown.fromJson(json['favorites']),
      watched: MediaBreakdown.fromJson(json['watched']),
      toWatch: MediaBreakdown.fromJson(json['to_watch']),
      history: MediaBreakdown.fromJson(json['history']),
      favoriteGenres: list('favorite_genres', ProfileGenre.fromJson),
      favoritesPreview: list('favorites_preview', MovieBrief.fromJson),
      recentHistory: list('recent_history', ViewingHistoryItem.fromJson),
    );
  }
}
