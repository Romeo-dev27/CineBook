import 'dart:math' as math;
import 'movie.dart';

/// Utilisateur authentifié CineBook
class User {
  final int id;
  final String email;
  final String? displayName;
  final String? avatarUrl;
  final String role;
  final bool isActive;
  final List<String> preferredGenres;
  final List<String> preferredMoods;
  final List<String> preferredAtmospheres;
  final DateTime? createdAt;
  final int watchlistCount;
  final int historyCount;

  User({
    required this.id,
    required this.email,
    this.displayName,
    this.avatarUrl,
    this.role = 'USER',
    this.isActive = true,
    this.preferredGenres = const [],
    this.preferredMoods = const [],
    this.preferredAtmospheres = const [],
    this.createdAt,
    this.watchlistCount = 0,
    this.historyCount = 0,
  });

  bool get isAdmin => role.toUpperCase() == 'ADMIN';

  String get effectiveDisplayName {
    final trimmed = displayName?.trim() ?? '';
    if (trimmed.isNotEmpty) return trimmed;
    final atIndex = email.indexOf('@');
    return atIndex > 0 ? email.substring(0, atIndex) : email;
  }

  String get initials {
    final parts = effectiveDisplayName
        .split(RegExp(r'[\s._-]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts[1].substring(0, 1))
        .toUpperCase();
  }

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id'] as int,
      email: json['email'] as String,
      displayName: json['display_name'] as String?,
      avatarUrl: json['avatar_url'] as String?,
      role: (json['role'] as String? ?? 'USER').toUpperCase(),
      isActive: json['is_active'] as bool? ?? true,
      preferredGenres:
          (json['preferred_genres'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      preferredMoods:
          (json['preferred_moods'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      preferredAtmospheres:
          (json['preferred_atmospheres'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      watchlistCount: (json['watchlist_count'] as num?)?.toInt() ?? 0,
      historyCount: (json['history_count'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Élément de la Watchlist d'un utilisateur
class WatchlistItem {
  final int id;
  final int movieId;
  final String status; // "to_watch", "watched", "favorite"
  final String? notes;
  final DateTime? createdAt;
  final MovieBrief movie;

  WatchlistItem({
    required this.id,
    required this.movieId,
    required this.status,
    this.notes,
    this.createdAt,
    required this.movie,
  });

  factory WatchlistItem.fromJson(Map<String, dynamic> json) {
    return WatchlistItem(
      id: json['id'] as int,
      movieId: json['movie_id'] as int,
      status: json['status'] as String? ?? 'to_watch',
      notes: json['notes'] as String?,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      movie: MovieBrief.fromJson(json['movie'] as Map<String, dynamic>),
    );
  }
}

/// Fiche de film récemment consultée par l'utilisateur
class ViewingHistoryItem {
  final int id;
  final int movieId;
  final DateTime? viewedAt;
  final MovieBrief movie;

  ViewingHistoryItem({
    required this.id,
    required this.movieId,
    this.viewedAt,
    required this.movie,
  });

  factory ViewingHistoryItem.fromJson(Map<String, dynamic> json) {
    return ViewingHistoryItem(
      id: json['id'] as int,
      movieId: json['movie_id'] as int,
      viewedAt: json['viewed_at'] != null
          ? DateTime.tryParse(json['viewed_at'] as String)
          : null,
      movie: MovieBrief.fromJson(json['movie'] as Map<String, dynamic>),
    );
  }
}

/// Utilisateur affiché dans le panneau d'administration (sans donnée sensible)
class AdminUser {
  final int id;
  final String email;
  final String? displayName;
  final String? avatarUrl;
  final String role;
  final bool isActive;
  final DateTime? createdAt;
  final int watchlistCount;

  AdminUser({
    required this.id,
    required this.email,
    this.displayName,
    this.avatarUrl,
    required this.role,
    required this.isActive,
    this.createdAt,
    this.watchlistCount = 0,
  });

  bool get isAdmin => role.toUpperCase() == 'ADMIN';

  String get effectiveName {
    final trimmed = displayName?.trim() ?? '';
    return trimmed.isNotEmpty ? trimmed : email.split('@').first;
  }

  factory AdminUser.fromJson(Map<String, dynamic> json) {
    return AdminUser(
      id: json['id'] as int,
      email: json['email'] as String,
      displayName: json['display_name'] as String?,
      avatarUrl: json['avatar_url'] as String?,
      role: (json['role'] as String? ?? 'USER').toUpperCase(),
      isActive: json['is_active'] as bool? ?? true,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      watchlistCount: (json['watchlist_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class GenreCountStat {
  final String name;
  final int count;

  const GenreCountStat({required this.name, required this.count});

  factory GenreCountStat.fromJson(Map<String, dynamic> json) {
    return GenreCountStat(
      name: json['name'] as String? ?? '',
      count: (json['count'] as num?)?.toInt() ?? 0,
    );
  }
}

class AdminOverview {
  final int totalUsers;
  final int activeUsers;
  final int adminCount;
  final int totalMovies;
  final int totalSeries;
  final int totalWatchlistItems;
  final int totalHistoryItems;
  final double avgMovieRating;
  final List<AdminUser> recentUsers;
  final List<GenreCountStat> topGenres;
  final List<GenreCountStat> topAtmosphereTags;

  AdminOverview({
    required this.totalUsers,
    required this.activeUsers,
    required this.adminCount,
    required this.totalMovies,
    this.totalSeries = 0,
    required this.totalWatchlistItems,
    required this.totalHistoryItems,
    required this.avgMovieRating,
    required this.recentUsers,
    required this.topGenres,
    required this.topAtmosphereTags,
  });

  factory AdminOverview.fromJson(Map<String, dynamic> json) {
    return AdminOverview(
      totalUsers: (json['total_users'] as num?)?.toInt() ?? 0,
      activeUsers: (json['active_users'] as num?)?.toInt() ?? 0,
      adminCount: (json['admin_count'] as num?)?.toInt() ?? 0,
      totalMovies: (json['total_movies'] as num?)?.toInt() ?? 0,
      totalSeries: (json['total_series'] as num?)?.toInt() ?? 0,
      totalWatchlistItems:
          (json['total_watchlist_items'] as num?)?.toInt() ?? 0,
      totalHistoryItems: (json['total_history_items'] as num?)?.toInt() ?? 0,
      avgMovieRating: (json['avg_movie_rating'] as num?)?.toDouble() ?? 0.0,
      recentUsers:
          (json['recent_users'] as List<dynamic>?)
              ?.map((e) => AdminUser.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      topGenres:
          (json['top_genres'] as List<dynamic>?)
              ?.map((e) => GenreCountStat.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      topAtmosphereTags:
          (json['top_atmosphere_tags'] as List<dynamic>?)
              ?.map((e) => GenreCountStat.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}

class TmdbSearchResult {
  final int tmdbId;
  final String title;
  final String? originalTitle;
  final int year;
  final String? overview;
  final String? posterPath;
  final String? backdropPath;
  final double voteAverage;
  final int voteCount;
  final bool alreadyInCatalog;

  TmdbSearchResult({
    required this.tmdbId,
    required this.title,
    this.originalTitle,
    required this.year,
    this.overview,
    this.posterPath,
    this.backdropPath,
    required this.voteAverage,
    required this.voteCount,
    required this.alreadyInCatalog,
  });

  String? get posterUrl => posterPath != null && posterPath!.isNotEmpty
      ? 'https://image.tmdb.org/t/p/w200$posterPath'
      : null;

  factory TmdbSearchResult.fromJson(Map<String, dynamic> json) {
    return TmdbSearchResult(
      tmdbId: (json['tmdb_id'] as num).toInt(),
      title: json['title'] as String? ?? 'Sans titre',
      originalTitle: json['original_title'] as String?,
      year: (json['year'] as num?)?.toInt() ?? 0,
      overview: json['overview'] as String?,
      posterPath: json['poster_path'] as String?,
      backdropPath: json['backdrop_path'] as String?,
      voteAverage: (json['vote_average'] as num?)?.toDouble() ?? 0.0,
      voteCount: (json['vote_count'] as num?)?.toInt() ?? 0,
      alreadyInCatalog: json['already_in_catalog'] as bool? ?? false,
    );
  }
}

/// Progression d'une importation en masse (table catalog_import_jobs côté serveur).
class CatalogImportJob {
  final int id;
  final String mediaType; // movie, tv
  final String status; // running, completed, failed, interrupted
  final int target; // total visé au catalogue
  final int? quantity; // nouveaux titres demandés (null : ancien import « jusqu'à target »)
  final int imported;
  final int skipped;
  final int failed;
  final int inCatalog;
  final String? message;

  const CatalogImportJob({
    required this.id,
    required this.mediaType,
    required this.status,
    required this.target,
    required this.imported,
    required this.skipped,
    required this.failed,
    required this.inCatalog,
    this.quantity,
    this.message,
  });

  bool get isRunning => status == 'running';

  /// Titres qui manquent encore à un import interrompu ou arrêté par une erreur ; 0 sinon.
  int get remaining =>
      quantity != null && (status == 'interrupted' || status == 'failed')
      ? math.max(0, quantity! - imported)
      : 0;

  /// Avancement de 0.0 à 1.0.
  double get progress {
    final (done, total) = quantity != null
        ? (imported, quantity!)
        : (inCatalog, target);
    return total <= 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
  }

  factory CatalogImportJob.fromJson(Map<String, dynamic> json) {
    int n(String key) => (json[key] as num?)?.toInt() ?? 0;
    return CatalogImportJob(
      id: n('id'),
      mediaType: json['media_type'] as String? ?? 'tv',
      status: json['status'] as String? ?? 'failed',
      target: n('target'),
      quantity: (json['quantity'] as num?)?.toInt(),
      imported: n('imported'),
      skipped: n('skipped'),
      failed: n('failed'),
      inCatalog: n('in_catalog'),
      message: json['message'] as String?,
    );
  }
}
