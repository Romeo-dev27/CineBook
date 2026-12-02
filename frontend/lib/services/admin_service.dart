import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/movie.dart';
import '../models/user.dart';
import 'auth_service.dart';

class AdminService {
  final AuthService authService;

  AdminService(this.authService);

  String get baseUrl => authService.baseUrl;

  String _extractError(http.Response response, String fallback) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map && decoded['detail'] != null) {
        return decoded['detail'].toString();
      }
    } catch (_) {}
    return fallback;
  }

  Future<AdminOverview> getOverview() async {
    final uri = Uri.parse('$baseUrl/admin/overview');
    final response = await http
        .get(uri, headers: authService.getAuthHeaders())
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 200) {
      return AdminOverview.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw Exception(
      _extractError(response, 'Accès refusé ou erreur serveur (${response.statusCode})'),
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
    final response = await http
        .get(uri, headers: authService.getAuthHeaders())
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      return data
          .map((e) => AdminUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw Exception(_extractError(response, 'Impossible de charger les utilisateurs'));
  }

  Future<AdminUser> updateUserStatus(int userId, bool isActive) async {
    final uri = Uri.parse('$baseUrl/admin/users/$userId/status');
    final response = await http
        .patch(
          uri,
          headers: authService.getAuthHeaders(),
          body: jsonEncode({'is_active': isActive}),
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 200) {
      return AdminUser.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw Exception(_extractError(response, 'Impossible de modifier le statut'));
  }

  Future<AdminUser> updateUserRole(int userId, String role) async {
    final uri = Uri.parse('$baseUrl/admin/users/$userId/role');
    final response = await http
        .patch(
          uri,
          headers: authService.getAuthHeaders(),
          body: jsonEncode({'role': role}),
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 200) {
      return AdminUser.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw Exception(_extractError(response, 'Impossible de modifier le rôle'));
  }

  Future<List<MovieDetail>> getMovies({String? query}) async {
    final params = <String, String>{'limit': '250'};
    if (query != null && query.trim().isNotEmpty) {
      params['query'] = query.trim();
    }
    final uri = Uri.parse('$baseUrl/admin/movies').replace(queryParameters: params);
    final response = await http
        .get(uri, headers: authService.getAuthHeaders())
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      return data
          .map((e) => MovieDetail.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw Exception(_extractError(response, 'Impossible de charger le catalogue'));
  }

  Future<List<TmdbSearchResult>> searchTmdb(String query, {int? year}) async {
    final params = <String, String>{'query': query.trim()};
    if (year != null) {
      params['year'] = year.toString();
    }
    final uri = Uri.parse('$baseUrl/admin/tmdb/search').replace(queryParameters: params);
    final response = await http
        .get(uri, headers: authService.getAuthHeaders())
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      return data
          .map((e) => TmdbSearchResult.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw Exception(_extractError(response, 'Erreur lors de la recherche TMDb'));
  }

  Future<MovieDetail> importFromTmdb(int tmdbId) async {
    final uri = Uri.parse('$baseUrl/admin/movies/import-tmdb');
    final response = await http
        .post(
          uri,
          headers: authService.getAuthHeaders(),
          body: jsonEncode({'tmdb_id': tmdbId}),
        )
        .timeout(const Duration(seconds: 25));
    if (response.statusCode == 201) {
      return MovieDetail.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw Exception(_extractError(response, 'Impossible d\'importer ce film'));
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
    final response = await http
        .patch(
          uri,
          headers: authService.getAuthHeaders(),
          body: jsonEncode({
            'title': title,
            'year': year,
            'overview': overview,
            'vote_average': voteAverage,
            'pacing': pacing,
            'genres': genres,
            'atmosphere_tags': atmosphereTags,
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 200) {
      return MovieDetail.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw Exception(_extractError(response, 'Impossible de mettre à jour le film'));
  }

  Future<void> deleteMovie(int movieId) async {
    final uri = Uri.parse('$baseUrl/admin/movies/$movieId');
    final response = await http
        .delete(uri, headers: authService.getAuthHeaders())
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Impossible de supprimer le film'));
    }
  }
}
