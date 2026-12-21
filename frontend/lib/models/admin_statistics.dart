/// Statistiques du tableau de bord administrateur (GET /api/admin/statistics).
/// Toutes les valeurs sont mesurées en base par le serveur : rien n'est estimé ici.
int _int(Object? v) => (v as num?)?.toInt() ?? 0;

class StatsUsers {
  final int total;
  final int active;
  final int inactive;
  final int users;
  final int admins;

  const StatsUsers({
    this.total = 0,
    this.active = 0,
    this.inactive = 0,
    this.users = 0,
    this.admins = 0,
  });

  factory StatsUsers.fromJson(Object? j) {
    final m = j is Map<String, dynamic> ? j : const <String, dynamic>{};
    return StatsUsers(
      total: _int(m['total']),
      active: _int(m['active']),
      inactive: _int(m['inactive']),
      users: _int(m['users']),
      admins: _int(m['admins']),
    );
  }
}

class StatsCatalog {
  final int movies;
  final int series;
  final int total;

  const StatsCatalog({this.movies = 0, this.series = 0, this.total = 0});

  factory StatsCatalog.fromJson(Object? j) {
    final m = j is Map<String, dynamic> ? j : const <String, dynamic>{};
    return StatsCatalog(
      movies: _int(m['movies']),
      series: _int(m['series']),
      total: _int(m['total']),
    );
  }
}

class StatsEngagement {
  final int watchlistTotal;
  final int favorites;
  final int watched;
  final int toWatch;
  final int historyTotal;

  const StatsEngagement({
    this.watchlistTotal = 0,
    this.favorites = 0,
    this.watched = 0,
    this.toWatch = 0,
    this.historyTotal = 0,
  });

  factory StatsEngagement.fromJson(Object? j) {
    final m = j is Map<String, dynamic> ? j : const <String, dynamic>{};
    return StatsEngagement(
      watchlistTotal: _int(m['watchlist_total']),
      favorites: _int(m['favorites']),
      watched: _int(m['watched']),
      toWatch: _int(m['to_watch']),
      historyTotal: _int(m['history_total']),
    );
  }
}

class DailyCount {
  final String date; // AAAA-MM-JJ
  final int count;

  const DailyCount({required this.date, required this.count});

  factory DailyCount.fromJson(Map<String, dynamic> j) =>
      DailyCount(date: j['date'] as String? ?? '', count: _int(j['count']));
}

class RankedTitle {
  final int movieId;
  final String title;
  final String mediaType;
  final int? year;
  final int count;

  const RankedTitle({
    required this.movieId,
    required this.title,
    required this.mediaType,
    this.year,
    required this.count,
  });

  bool get isSeries => mediaType == 'tv';

  factory RankedTitle.fromJson(Map<String, dynamic> j) => RankedTitle(
    movieId: _int(j['movie_id']),
    title: j['title'] as String? ?? '',
    mediaType: j['media_type'] as String? ?? 'movie',
    year: (j['year'] as num?)?.toInt(),
    count: _int(j['count']),
  );
}

class AdminStatistics {
  final DateTime? generatedAt;
  final StatsUsers users;
  final StatsCatalog catalog;
  final StatsEngagement engagement;
  final List<DailyCount> signupsByDay;
  final int signupsLast7Days;
  final int signupsLast30Days;
  final List<DailyCount> viewsByDay;
  final List<DailyCount> watchlistAddsByDay;
  final List<RankedTitle> mostConsulted;
  final List<RankedTitle> mostFavorited;

  const AdminStatistics({
    this.generatedAt,
    this.users = const StatsUsers(),
    this.catalog = const StatsCatalog(),
    this.engagement = const StatsEngagement(),
    this.signupsByDay = const [],
    this.signupsLast7Days = 0,
    this.signupsLast30Days = 0,
    this.viewsByDay = const [],
    this.watchlistAddsByDay = const [],
    this.mostConsulted = const [],
    this.mostFavorited = const [],
  });

  factory AdminStatistics.fromJson(Map<String, dynamic> json) {
    List<T> list<T>(String key, T Function(Map<String, dynamic>) parse) =>
        ((json[key] as List<dynamic>?) ?? const [])
            .map((e) => parse(e as Map<String, dynamic>))
            .toList();

    return AdminStatistics(
      generatedAt: json['generated_at'] is String
          ? DateTime.tryParse(json['generated_at'] as String)
          : null,
      users: StatsUsers.fromJson(json['users']),
      catalog: StatsCatalog.fromJson(json['catalog']),
      engagement: StatsEngagement.fromJson(json['engagement']),
      signupsByDay: list('signups_by_day', DailyCount.fromJson),
      signupsLast7Days: _int(json['signups_last_7_days']),
      signupsLast30Days: _int(json['signups_last_30_days']),
      viewsByDay: list('views_by_day', DailyCount.fromJson),
      watchlistAddsByDay: list('watchlist_adds_by_day', DailyCount.fromJson),
      mostConsulted: list('most_consulted', RankedTitle.fromJson),
      mostFavorited: list('most_favorited', RankedTitle.fromJson),
    );
  }
}
