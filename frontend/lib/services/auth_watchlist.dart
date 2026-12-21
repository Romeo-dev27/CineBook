part of 'auth_service.dart';

extension AuthWatchlist on AuthService {
  /// Statut du titre dans la bibliothèque de l'utilisateur (« to_watch », « watched »,
  /// « favorite »), ou null s'il n'y figure pas.
  String? watchStatusOf(int movieId) {
    for (final item in _watchlist) {
      if (item.movieId == movieId) return item.status;
    }
    return null;
  }

  /// Nombre de titres au statut « À regarder » uniquement (ni « Vu », ni « Favori »).
  /// C'est ce nombre qu'affichent les compteurs « Watchlist (N) ».
  int get toWatchCount =>
      _watchlist.where((i) => i.status == 'to_watch').length;

  /// Rafraîchissement de la Watchlist depuis le backend
  Future<List<WatchlistItem>> refreshWatchlist() async {
    if (!isAuthenticated) return [];
    if (_isRefreshingWatchlist) return _watchlist;

    final session = _session;
    final uri = Uri.parse('$baseUrl/watchlist');
    _isRefreshingWatchlist = true;
    _watchlistLoadFailed = false;
    _notify();
    try {
      final response = await authorizedRequest(
        (headers) => http.get(uri, headers: headers),
      );
      if (response.statusCode != 200) {
        throw ApiException.fromResponse(
          response,
          'Impossible de charger la Watchlist',
        );
      }
      final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
      _watchlist = data
          .map((e) => WatchlistItem.fromJson(e as Map<String, dynamic>))
          .toList();
      _watchlistedMovieIds
        ..clear()
        ..addAll(_watchlist.map((item) => item.movieId));
      return _watchlist;
    } catch (e) {
      if (session == _session) _watchlistLoadFailed = true;
      throw ApiException.from(e);
    } finally {
      if (session == _session) {
        _isRefreshingWatchlist = false;
        _notify();
      }
    }
  }

  /// Relance manuelle : l'échec reste signalé par [watchlistLoadFailed].
  Future<void> retryWatchlist() async {
    try {
      await refreshWatchlist();
    } catch (_) {
      // L'écran affiche déjà l'échec grâce à watchlistLoadFailed.
    }
  }

  /// Ajout d'un film à la Watchlist
  Future<WatchlistItem> addToWatchlist(
    int movieId, {
    String status = 'to_watch',
    String? notes,
  }) async {
    if (!isAuthenticated) {
      throw const ApiException(
        ApiErrorKind.unauthorized,
        'Vous devez être connecté pour enregistrer un film.',
      );
    }

    final uri = Uri.parse('$baseUrl/watchlist');
    final response = await authorizedRequest(
      (headers) => http.post(
        uri,
        headers: headers,
        body: jsonEncode({
          'movie_id': movieId,
          'status': status,
          'notes': ?notes,
        }),
      ),
    );

    if (response.statusCode == 201 || response.statusCode == 200) {
      final item = WatchlistItem.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
      _watchlist.removeWhere((w) => w.movieId == movieId);
      _watchlist.insert(0, item);
      _watchlistedMovieIds.add(movieId);
      _notify();
      return item;
    } else {
      throw ApiException.fromResponse(
        response,
        'Impossible d\'ajouter à la watchlist',
      );
    }
  }

  /// Mise à jour du statut d'un film dans la Watchlist
  Future<WatchlistItem> updateWatchlistStatus(
    int movieId, {
    required String status,
  }) async {
    if (!isAuthenticated) {
      throw AuthService._authenticationRequired;
    }
    final uri = Uri.parse('$baseUrl/watchlist/$movieId');
    final response = await authorizedRequest(
      (headers) => http.patch(
        uri,
        headers: headers,
        body: jsonEncode({'status': status}),
      ),
    );
    if (response.statusCode == 200) {
      final updated = WatchlistItem.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
      final idx = _watchlist.indexWhere((w) => w.movieId == movieId);
      if (idx != -1) {
        _watchlist[idx] = updated;
      }
      _notify();
      return updated;
    } else {
      throw ApiException.fromResponse(
        response,
        'Erreur lors de la mise à jour',
      );
    }
  }

  /// Suppression d'un film de la Watchlist
  Future<void> removeFromWatchlist(int movieId) async {
    if (!isAuthenticated) return;

    final uri = Uri.parse('$baseUrl/watchlist/$movieId');
    final response = await authorizedRequest(
      (headers) => http.delete(uri, headers: headers),
    );

    // Un 404 du backend signifie que le film est déjà retiré, par exemple après
    // une première suppression dont la réponse s'est perdue.
    final alreadyRemoved =
        response.statusCode == 404 && responseDetail(response) != null;
    if (response.statusCode == 200 || alreadyRemoved) {
      _watchlist.removeWhere((w) => w.movieId == movieId);
      _watchlistedMovieIds.remove(movieId);
      _notify();
    } else {
      throw ApiException.fromResponse(
        response,
        'Erreur lors de la suppression',
      );
    }
  }
}
