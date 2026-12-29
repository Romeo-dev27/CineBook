import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/movie.dart';
import '../models/recommendation.dart';
import 'api_exception.dart';
import 'external_links.dart';

class ApiService {
  static const String defaultBaseUrl = String.fromEnvironment(
    'API_URL',
    defaultValue: 'http://127.0.0.1:8000/api',
  );

  final String baseUrl;

  /// Pays des disponibilités de streaming, lu à chaque appel (le filtre « plateforme » dépend du pays).
  final String Function()? watchCountry;

  ApiService({String? baseUrl, this.watchCountry})
    : baseUrl = baseUrl ?? defaultBaseUrl;

  /// Paramètre `country` pour les appels qui filtrent ou classent selon les plateformes.
  void _addCountry(Map<String, String> queryParams) {
    final country = watchCountry?.call();
    if (country != null && country.isNotEmpty) {
      queryParams['country'] = country;
    }
  }

  /// Vérifie `/health`, exposé à la racine du backend et non sous `/api`.
  /// Le contenu est contrôlé : une page d'attente HTML n'est pas une réponse saine.
  Future<bool> isBackendHealthy() async {
    try {
      final response = await http
          .get(Uri.parse(baseUrl).resolve('/health'))
          .timeout(defaultRequestTimeout);
      if (response.statusCode != 200) return false;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      return data is Map && data['status'] == 'healthy';
    } catch (_) {
      return false;
    }
  }

  /// Recherche ou liste des films avec filtres
  Future<List<MovieBrief>> getMovies({
    String? query,
    String? genre,
    String? tag,
    String? provider,
    String? mediaType,
    String? sort,
    int limit = 30,
    int skip = 0,
  }) async {
    final queryParams = <String, String>{
      'limit': limit.toString(),
      'skip': skip.toString(),
    };
    if (query != null && query.trim().isNotEmpty) {
      queryParams['query'] = query.trim();
    }
    if (genre != null && genre.isNotEmpty) {
      queryParams['genre'] = genre;
    }
    if (tag != null && tag.isNotEmpty) {
      queryParams['tag'] = tag;
    }
    if (provider != null && provider.isNotEmpty && provider != 'Tous') {
      queryParams['provider'] = provider;
      _addCountry(queryParams);
    }
    if (mediaType != null && mediaType.isNotEmpty && mediaType != 'all') {
      queryParams['media_type'] = mediaType;
    }
    if (sort != null && sort.isNotEmpty) {
      queryParams['sort'] = sort;
    }

    final uri = Uri.parse(
      '$baseUrl/movies',
    ).replace(queryParameters: queryParams);

    try {
      final response = await http.get(uri).timeout(defaultRequestTimeout);
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
        return data.map((json) => MovieBrief.fromJson(json)).toList();
      } else {
        throw ApiException.fromResponse(
          response,
          'Impossible de charger les films.',
        );
      }
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Nombre réel de films du catalogue, avec le total filtré pour la bibliothèque
  Future<MovieCatalogueCount> getMovieCount({
    String? query,
    String? genre,
    String? tag,
    String? provider,
    String? mediaType,
  }) async {
    final queryParams = <String, String>{};
    if (mediaType != null && mediaType.isNotEmpty && mediaType != 'all') {
      queryParams['media_type'] = mediaType;
    }
    if (query != null && query.trim().isNotEmpty) {
      queryParams['query'] = query.trim();
    }
    if (genre != null && genre.isNotEmpty) {
      queryParams['genre'] = genre;
    }
    if (tag != null && tag.isNotEmpty) {
      queryParams['tag'] = tag;
    }
    if (provider != null && provider.isNotEmpty && provider != 'Tous') {
      queryParams['provider'] = provider;
      _addCountry(queryParams);
    }
    final uri = Uri.parse(
      '$baseUrl/movies/count',
    ).replace(queryParameters: queryParams.isEmpty ? null : queryParams);
    try {
      final response = await http.get(uri).timeout(defaultRequestTimeout);
      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        return MovieCatalogueCount.fromJson(data as Map<String, dynamic>);
      } else {
        throw ApiException.fromResponse(
          response,
          'Impossible de charger le nombre de films.',
        );
      }
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Détails complets d'un film avec sa palette
  Future<MovieDetail> getMovieDetail(int id) async {
    final uri = Uri.parse('$baseUrl/movies/$id');
    try {
      final response = await http.get(uri).timeout(defaultRequestTimeout);
      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        return MovieDetail.fromJson(data);
      } else {
        throw ApiException.fromResponse(response, 'Film introuvable.');
      }
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Lien IMDb exact d'un titre. Toute erreur ou donnée absente ou invalide donne null :
  /// la fiche n'affiche alors aucun lien (jamais d'erreur visible pour un simple lien facultatif).
  Future<Uri?> getImdbUri(int id) async {
    final uri = Uri.parse('$baseUrl/movies/$id/external-links');
    try {
      final response = await http.get(uri).timeout(defaultRequestTimeout);
      if (response.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map) return null;
      return imdbTitleUri(data['imdb_id']);
    } catch (_) {
      return null;
    }
  }

  /// Liste des genres cinématographiques
  Future<List<String>> getGenres() async {
    final uri = Uri.parse('$baseUrl/genres');
    try {
      final response = await http.get(uri).timeout(defaultRequestTimeout);
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
        return data.map((e) => e['name'].toString()).toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Liste des tags d'atmosphère
  Future<List<String>> getTags() async {
    final uri = Uri.parse('$baseUrl/tags');
    try {
      final response = await http.get(uri).timeout(defaultRequestTimeout);
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
        return data.map((e) => e['name'].toString()).toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Appel au moteur de recommandation (supporte un film unique ou une liste multi-seeds)
  Future<RecommendResponse> getRecommendations({
    int? movieId,
    List<int>? movieIds,
    int topN = 5,
    required RecommendationWeights weights,
    double discoverySlider = 0.3,
    String? provider,
    List<int>? excludeIds,
    String? mediaType,
    bool fromWatchlist = false,
  }) async {
    final recommendParams = <String, String>{};
    if (provider != null && provider.isNotEmpty && provider != 'Tous') {
      _addCountry(recommendParams);
    }
    final uri = Uri.parse('$baseUrl/recommend').replace(
      queryParameters: recommendParams.isEmpty ? null : recommendParams,
    );

    // Résolution de la liste des IDs sélectionnés
    final resolvedIds = <int>[];
    if (movieIds != null && movieIds.isNotEmpty) {
      resolvedIds.addAll(movieIds);
    } else if (movieId != null) {
      resolvedIds.add(movieId);
    }

    if (resolvedIds.isEmpty) {
      throw const ApiException(
        ApiErrorKind.request,
        'Au moins un film de référence doit être spécifié.',
      );
    }

    final payloadMap = <String, dynamic>{
      'movie_ids': resolvedIds,
      'movie_id': resolvedIds.first,
      'top_n': topN,
      'weights': weights.toJson(),
      'discovery_slider': discoverySlider,
    };
    if (provider != null && provider.isNotEmpty && provider != 'Tous') {
      payloadMap['provider'] = provider;
    }
    if (excludeIds != null && excludeIds.isNotEmpty) {
      payloadMap['exclude_ids'] = excludeIds.toSet().toList();
    }
    if (mediaType != null && mediaType.isNotEmpty && mediaType != 'all') {
      payloadMap['media_type'] = mediaType;
    }
    // La part d'anime des suggestions suit alors la composition de la liste.
    if (fromWatchlist) payloadMap['from_watchlist'] = true;

    final body = jsonEncode(payloadMap);

    try {
      final response = await http
          .post(uri, headers: {'Content-Type': 'application/json'}, body: body)
          .timeout(defaultRequestTimeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        return RecommendResponse.fromJson(data);
      } else {
        final error = ApiException.fromResponse(
          response,
          'Erreur lors du calcul',
        );
        if (error.kind == ApiErrorKind.server) throw error;
        throw ApiException(
          error.kind,
          'Erreur moteur de recommandation : ${error.message}',
        );
      }
    } catch (e) {
      throw ApiException.from(e);
    }
  }
}
