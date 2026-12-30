import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/admin_statistics.dart';
import '../models/movie.dart';
import '../models/user.dart';
import 'api_exception.dart';
import 'auth_service.dart';

class AdminService {
  final AuthService authService;

  AdminService(this.authService);

  static const String _tmdbUnavailable =
      'Le service TMDb est indisponible ou mal configuré sur le serveur.';

  String get baseUrl => authService.baseUrl;

  Future<AdminOverview> getOverview() async {
    final uri = Uri.parse('$baseUrl/admin/overview');
    final response = await authService.authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      return AdminOverview.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de charger les statistiques.',
    );
  }

  Future<AdminStatistics> getStatistics() async {
    final uri = Uri.parse('$baseUrl/admin/statistics');
    final response = await authService.authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      return AdminStatistics.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de charger les statistiques détaillées.',
    );
  }

  Future<List<AdminUser>> getUsers({
    String? query,
    String? role,
    bool? isActive,
  }) async {
    final params = <String, String>{};
    if (query != null && query.trim().isNotEmpty) {
      params['query'] = query.trim();
    }
    if (role != null && role.isNotEmpty && role != 'ALL') {
      params['role'] = role;
    }
    if (isActive != null) {
      params['is_active'] = isActive.toString();
    }
    final uri = Uri.parse(
      '$baseUrl/admin/users',
    ).replace(queryParameters: params.isEmpty ? null : params);
    final response = await authService.authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      return data
          .map((e) => AdminUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de charger les utilisateurs',
    );
  }

  Future<AdminUser> updateUserStatus(int userId, bool isActive) async {
    final uri = Uri.parse('$baseUrl/admin/users/$userId/status');
    final response = await authService.authorizedRequest(
      (headers) => http.patch(
        uri,
        headers: headers,
        body: jsonEncode({'is_active': isActive}),
      ),
    );
    if (response.statusCode == 200) {
      return AdminUser.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de modifier le statut',
    );
  }

  Future<AdminUser> updateUserRole(int userId, String role) async {
    final uri = Uri.parse('$baseUrl/admin/users/$userId/role');
    final response = await authService.authorizedRequest(
      (headers) =>
          http.patch(uri, headers: headers, body: jsonEncode({'role': role})),
    );
    if (response.statusCode == 200) {
      return AdminUser.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw ApiException.fromResponse(response, 'Impossible de modifier le rôle');
  }

  Future<List<MovieDetail>> getMovies({String? query}) async {
    final params = <String, String>{'limit': '250'};
    if (query != null && query.trim().isNotEmpty) {
      params['query'] = query.trim();
    }
    final uri = Uri.parse(
      '$baseUrl/admin/movies',
    ).replace(queryParameters: params);
    final response = await authService.authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      return data
          .map((e) => MovieDetail.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de charger le catalogue',
    );
  }

  Future<List<TmdbSearchResult>> searchTmdb(String query, {int? year}) async {
    final params = <String, String>{'query': query.trim()};
    if (year != null) {
      params['year'] = year.toString();
    }
    final uri = Uri.parse(
      '$baseUrl/admin/tmdb/search',
    ).replace(queryParameters: params);
    final response = await authService.authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      return data
          .map((e) => TmdbSearchResult.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw ApiException.fromResponse(
      response,
      'Erreur lors de la recherche TMDb',
      serverMessage: _tmdbUnavailable,
    );
  }

  Future<MovieDetail> importFromTmdb(int tmdbId) async {
    final uri = Uri.parse('$baseUrl/admin/movies/import-tmdb');
    final response = await authService.authorizedRequest(
      (headers) => http.post(
        uri,
        headers: headers,
        body: jsonEncode({'tmdb_id': tmdbId}),
      ),
      timeout: const Duration(seconds: 25),
    );
    if (response.statusCode == 201) {
      return MovieDetail.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw ApiException.fromResponse(
      response,
      'Impossible d\'importer ce film',
      serverMessage: _tmdbUnavailable,
    );
  }

  /// Dernier import en masse (films ou séries), ou null s'il n'y en a jamais eu.
  Future<CatalogImportJob?> getLatestImport() async {
    final uri = Uri.parse('$baseUrl/admin/catalog/import/latest');
    final response = await authService.authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      return data == null
          ? null
          : CatalogImportJob.fromJson(data as Map<String, dynamic>);
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de lire l’état de l’import.',
    );
  }

  /// Ajoute [quantity] nouveaux films (« movie ») ou séries (« tv ») depuis TMDb.
  Future<CatalogImportJob> startImport(String mediaType, int quantity) async {
    final uri = Uri.parse('$baseUrl/admin/catalog/import');
    final response = await authService.authorizedRequest(
      (headers) => http.post(
        uri,
        headers: {...headers, 'Content-Type': 'application/json'},
        body: jsonEncode({'media_type': mediaType, 'quantity': quantity}),
      ),
    );
    if (response.statusCode == 202) {
      return CatalogImportJob.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de lancer l’import.',
      serverMessage: _tmdbUnavailable,
    );
  }

  Future<MovieDetail> updateMovie(
    int movieId, {
    required String title,
    required int year,
    required String overview,
    required double voteAverage,
    required double pacing,
    required List<String> genres,
    required List<String> atmosphereTags,
  }) async {
    final uri = Uri.parse('$baseUrl/admin/movies/$movieId');
    final response = await authService.authorizedRequest(
      (headers) => http.patch(
        uri,
        headers: headers,
        body: jsonEncode({
          'title': title,
          'year': year,
          'overview': overview,
          'vote_average': voteAverage,
          'pacing': pacing,
          'genres': genres,
          'atmosphere_tags': atmosphereTags,
        }),
      ),
    );
    if (response.statusCode == 200) {
      return MovieDetail.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de mettre à jour le film',
    );
  }

  Future<void> deleteMovie(int movieId) async {
    final uri = Uri.parse('$baseUrl/admin/movies/$movieId');
    final response = await authService.authorizedRequest(
      (headers) => http.delete(uri, headers: headers),
    );
    if (response.statusCode != 200) {
      throw ApiException.fromResponse(
        response,
        'Impossible de supprimer le film',
      );
    }
  }
}
