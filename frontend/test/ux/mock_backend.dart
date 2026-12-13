part of '../ux_test.dart';

http.Response respond(http.Request request) {
  final handled =
      _vocabularyRoutes(request) ??
      _movieRoutes(request) ??
      _recommendationRoute(request) ??
      _accountRoutes(request);
  if (handled != null) return handled;
  throw StateError('Unexpected request: ${request.method} ${request.url}');
}

http.Response? _vocabularyRoutes(http.Request request) {
  if (request.url.path.endsWith('/genres')) {
    return jsonResponse([
      {'name': 'Drama'},
      {'name': 'Action'},
    ]);
  }
  if (request.url.path.endsWith('/tags')) {
    return jsonResponse([
      {'name': 'melancholic'},
      {'name': 'dark'},
    ]);
  }
  if (request.url.path.endsWith('/movies/count')) {
    final filtered = _filterMovies(request);
    return jsonResponse({'total': movies.length, 'filtered': filtered.length});
  }
  return null;
}

http.Response? _movieRoutes(http.Request request) {
  if (request.url.path.contains('/movies/')) {
    final id = int.tryParse(request.url.path.split('/').last);
    final movie = _discoverable.firstWhere(
      (m) => m['id'] == id,
      orElse: () => movies.first,
    );
    return jsonResponse({
      ...movie,
      'original_title': movie['title'],
      'overview': 'Synopsis de test.',
      'popularity': 10.0,
      'color_palette': null,
      'streaming_providers': [],
    });
  }
  if (request.url.path.endsWith('/movies')) {
    final query = request.url.queryParameters['query'];
    if (query == 'absent') return jsonResponse([]);
    if (query == 'erreur') return jsonResponse({'detail': 'offline'}, 503);
    final genre = request.url.queryParameters['genre'];
    return jsonResponse(
      genre == null
          ? movies
          : movies.where((m) => (m['genres'] as List).contains(genre)).toList(),
    );
  }
  return null;
}

http.Response? _recommendationRoute(http.Request request) {
  if (request.url.path.endsWith('/recommend')) {
    final ids = (jsonDecode(request.body) as Map)['movie_ids'] as List;
    final refs = _discoverable.where((m) => ids.contains(m['id'])).toList();
    final recs = _discoverable
        .where((m) => !ids.contains(m['id']))
        .take(1)
        .map(
          (m) => {
            ...m,
            'score': 0.8,
            'base_similarity': 0.8,
            'discovery_factor': 1.0,
            'sub_scores': {'Ambiance': 0.8},
            'explanation': 'Une ambiance proche.',
          },
        )
        .toList();
    return jsonResponse({
      'reference_movie': refs.isNotEmpty ? refs.first : movies.first,
      'reference_movies': refs,
      'recommendations': recs,
    });
  }
  return null;
}

http.Response? _accountRoutes(http.Request request) {
  if (request.url.path.endsWith('/auth/login') ||
      request.url.path.endsWith('/auth/register')) {
    return jsonResponse({
      'access_token': _uxToken,
      'user': {'id': 1, 'email': 'ux@example.test'},
    }, request.url.path.endsWith('register') ? 201 : 200);
  }
  if (request.url.path.endsWith('/watchlist')) return jsonResponse([]);
  return null;
}
