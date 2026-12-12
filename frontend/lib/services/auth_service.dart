import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/recommendation.dart';
import '../models/user.dart';

class AuthService extends ChangeNotifier {
  static const String defaultBaseUrl = String.fromEnvironment(
    'API_URL',
    defaultValue: 'http://127.0.0.1:8000/api',
  );

  final String baseUrl;

  User? _currentUser;
  String? _token;
  List<WatchlistItem> _watchlist = [];
  final Set<int> _watchlistedMovieIds = {};

  AuthService({String? baseUrl}) : baseUrl = baseUrl ?? defaultBaseUrl;

  User? get currentUser => _currentUser;
  String? get token => _token;
  bool get isAuthenticated => _token != null && _currentUser != null;
  bool get isAdmin => isAuthenticated && (_currentUser?.isAdmin ?? false);
  List<WatchlistItem> get watchlist => _watchlist;
  Set<int> get watchlistedMovieIds => _watchlistedMovieIds;

  bool isMovieInWatchlist(int movieId) => _watchlistedMovieIds.contains(movieId);

  Map<String, String> getAuthHeaders() {
    final headers = {'Content-Type': 'application/json'};
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    return headers;
  }

  Map<String, String> _getHeaders() => getAuthHeaders();

  String _extractError(http.Response response, String fallback) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map && decoded['detail'] != null) {
        return decoded['detail'].toString();
      }
    } catch (_) {}
    return fallback;
  }

  /// Inscription d'un nouvel utilisateur (toujours avec rôle USER)
  Future<User> register(
    String email,
    String password, {
    String? displayName,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/register');
    final payload = <String, dynamic>{
      'email': email,
      'password': password,
    };
    if (displayName != null && displayName.trim().isNotEmpty) {
      payload['display_name'] = displayName.trim();
    }

    final response = await http.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );

    if (response.statusCode == 201) {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      _token = data['access_token'] as String;
      _currentUser = User.fromJson(data['user'] as Map<String, dynamic>);
      await refreshWatchlist();
      notifyListeners();
      return _currentUser!;
    } else {
      throw Exception(_extractError(response, 'Échec de l\'inscription'));
    }
  }

  /// Connexion utilisateur
  Future<User> login(String email, String password) async {
    final uri = Uri.parse('$baseUrl/auth/login');
    final response = await http.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      _token = data['access_token'] as String;
      _currentUser = User.fromJson(data['user'] as Map<String, dynamic>);
      await refreshWatchlist();
      notifyListeners();
      return _currentUser!;
    } else {
      throw Exception(_extractError(response, 'Identifiants invalides'));
    }
  }

  /// Déconnexion
  void logout() {
    _token = null;
    _currentUser = null;
    _watchlist.clear();
    _watchlistedMovieIds.clear();
    notifyListeners();
  }

  /// Rafraîchissement de la Watchlist depuis le backend
  Future<List<WatchlistItem>> refreshWatchlist() async {
    if (!isAuthenticated) return [];

    final uri = Uri.parse('$baseUrl/watchlist');
    final response = await http.get(uri, headers: _getHeaders());

    if (response.statusCode == 200) {
      final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
      _watchlist = data
          .map((e) => WatchlistItem.fromJson(e as Map<String, dynamic>))
          .toList();
      _watchlistedMovieIds.clear();
      for (final item in _watchlist) {
        _watchlistedMovieIds.add(item.movieId);
      }
      notifyListeners();
      return _watchlist;
    } else {
      return [];
    }
  }

  /// Ajout d'un film à la Watchlist
  Future<WatchlistItem> addToWatchlist(
    int movieId, {
    String status = 'to_watch',
    String? notes,
  }) async {
    if (!isAuthenticated) {
      throw Exception('Vous devez être connecté pour enregistrer un film.');
    }

    final uri = Uri.parse('$baseUrl/watchlist');
    final response = await http.post(
      uri,
      headers: _getHeaders(),
      body: jsonEncode({
        'movie_id': movieId,
        'status': status,
        'notes': ?notes,
      }),
    );

    if (response.statusCode == 201 || response.statusCode == 200) {
      final item = WatchlistItem.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
      _watchlist.removeWhere((w) => w.movieId == movieId);
      _watchlist.insert(0, item);
      _watchlistedMovieIds.add(movieId);
      notifyListeners();
      return item;
    } else {
      throw Exception(
        _extractError(response, 'Impossible d\'ajouter à la watchlist'),
      );
    }
  }

  /// Mise à jour du statut d'un film dans la Watchlist
  Future<WatchlistItem> updateWatchlistStatus(
    int movieId, {
    required String status,
  }) async {
    if (!isAuthenticated) {
      throw Exception('Authentification requise.');
    }
    final uri = Uri.parse('$baseUrl/watchlist/$movieId');
    final response = await http.patch(
      uri,
      headers: _getHeaders(),
      body: jsonEncode({'status': status}),
    );
    if (response.statusCode == 200) {
      final updated = WatchlistItem.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
      final idx = _watchlist.indexWhere((w) => w.movieId == movieId);
      if (idx != -1) {
        _watchlist[idx] = updated;
      }
      notifyListeners();
      return updated;
    } else {
      throw Exception(
        _extractError(response, 'Erreur lors de la mise à jour'),
      );
    }
  }

  /// Suppression d'un film de la Watchlist
  Future<void> removeFromWatchlist(int movieId) async {
    if (!isAuthenticated) return;

    final uri = Uri.parse('$baseUrl/watchlist/$movieId');
    final response = await http.delete(uri, headers: _getHeaders());

    if (response.statusCode == 200) {
      _watchlist.removeWhere((w) => w.movieId == movieId);
      _watchlistedMovieIds.remove(movieId);
      notifyListeners();
    } else {
      throw Exception(_extractError(response, 'Erreur lors de la suppression'));
    }
  }

  /// Récupère le profil complet depuis le serveur
  Future<User> fetchProfile() async {
    if (!isAuthenticated) {
      throw Exception('Authentification requise.');
    }
    final uri = Uri.parse('$baseUrl/profile');
    final response = await http.get(uri, headers: _getHeaders());
    if (response.statusCode == 200) {
      _currentUser = User.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
      notifyListeners();
      return _currentUser!;
    }
    throw Exception(_extractError(response, 'Impossible de charger le profil'));
  }

  /// Met à jour les informations personnelles (nom d'affichage, avatar)
  Future<User> updateProfile({
    String? displayName,
    String? avatarUrl,
  }) async {
    if (!isAuthenticated) {
      throw Exception('Authentification requise.');
    }
    final uri = Uri.parse('$baseUrl/profile');
    final response = await http.patch(
      uri,
      headers: _getHeaders(),
      body: jsonEncode({
        'display_name': displayName,
        'avatar_url': avatarUrl,
      }),
    );
    if (response.statusCode == 200) {
      _currentUser = User.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
      notifyListeners();
      return _currentUser!;
    }
    throw Exception(
      _extractError(response, 'Impossible de mettre à jour le profil'),
    );
  }

  /// Met à jour les préférences cinématographiques
  Future<User> updatePreferences({
    required List<String> genres,
    required List<String> moods,
    required List<String> atmospheres,
  }) async {
    if (!isAuthenticated) {
      throw Exception('Authentification requise.');
    }
    final uri = Uri.parse('$baseUrl/profile/preferences');
    final response = await http.put(
      uri,
      headers: _getHeaders(),
      body: jsonEncode({
        'preferred_genres': genres,
        'preferred_moods': moods,
        'preferred_atmospheres': atmospheres,
      }),
    );
    if (response.statusCode == 200) {
      _currentUser = User.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
      notifyListeners();
      return _currentUser!;
    }
    throw Exception(
      _extractError(response, 'Impossible d\'enregistrer vos préférences'),
    );
  }

  /// Recommandations personnalisées basées sur les préférences du profil
  Future<List<RecommendationItem>> fetchPreferenceRecommendations() async {
    if (!isAuthenticated) return [];
    final uri = Uri.parse('$baseUrl/profile/preferences/recommendations');
    final response = await http.get(uri, headers: _getHeaders());
    if (response.statusCode == 200) {
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final recs = data['recommendations'] as List<dynamic>? ?? [];
      return recs
          .map((e) => RecommendationItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw Exception(
      _extractError(response, 'Impossible de charger les recommandations'),
    );
  }

  /// Liste les films récemment consultés
  Future<List<ViewingHistoryItem>> fetchViewingHistory() async {
    if (!isAuthenticated) return [];
    final uri = Uri.parse('$baseUrl/profile/history');
    final response = await http.get(uri, headers: _getHeaders());
    if (response.statusCode == 200) {
      final list = jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      return list
          .map((e) => ViewingHistoryItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw Exception(
      _extractError(response, 'Impossible de charger l\'historique'),
    );
  }

  /// Enregistre silencieusement la consultation d'une fiche de film
  Future<void> recordMovieView(int movieId) async {
    if (!isAuthenticated) return;
    try {
      final uri = Uri.parse('$baseUrl/profile/history/$movieId');
      await http.post(uri, headers: _getHeaders()).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Ne jamais interrompre la consultation d'un film si l'enregistrement échoue
    }
  }

  /// Efface l'historique des films consultés
  Future<void> clearViewingHistory() async {
    if (!isAuthenticated) return;
    final uri = Uri.parse('$baseUrl/profile/history');
    final response = await http.delete(uri, headers: _getHeaders());
    if (response.statusCode != 200) {
      throw Exception(
        _extractError(response, 'Impossible d\'effacer l\'historique'),
      );
    }
  }

  /// Change le mot de passe de l'utilisateur connecté
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (!isAuthenticated) {
      throw Exception('Authentification requise.');
    }
    final uri = Uri.parse('$baseUrl/profile/change-password');
    final response = await http.post(
      uri,
      headers: _getHeaders(),
      body: jsonEncode({
        'current_password': currentPassword,
        'new_password': newPassword,
      }),
    );
    if (response.statusCode != 200) {
      throw Exception(
        _extractError(response, 'Impossible de modifier le mot de passe'),
      );
    }
    // Les anciens jetons sont révoqués côté serveur : on conserve la session
    // courante avec le nouveau jeton renvoyé par l'API.
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    final newToken = data is Map ? data['access_token'] : null;
    if (newToken is String && newToken.isNotEmpty) {
      _token = newToken;
    }
  }

  /// Supprime le compte utilisateur après vérification du mot de passe
  Future<void> deleteAccount(String password) async {
    if (!isAuthenticated) {
      throw Exception('Authentification requise.');
    }
    final uri = Uri.parse('$baseUrl/profile');
    final response = await http.delete(
      uri,
      headers: _getHeaders(),
      body: jsonEncode({'password': password}),
    );
    if (response.statusCode == 200) {
      logout();
    } else {
      throw Exception(
        _extractError(response, 'Impossible de supprimer le compte'),
      );
    }
  }
}
