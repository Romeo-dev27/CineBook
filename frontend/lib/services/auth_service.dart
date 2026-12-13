import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/recommendation.dart';
import '../models/user.dart';
import 'api_exception.dart';

class AuthService extends ChangeNotifier {
  static const String defaultBaseUrl = String.fromEnvironment(
    'API_URL',
    defaultValue: 'http://127.0.0.1:8000/api',
  );

  static const String sessionExpiredMessage =
      'Votre session a expiré. Reconnectez-vous.';

  static const ApiException _authenticationRequired = ApiException(
    ApiErrorKind.unauthorized,
    'Authentification requise.',
  );

  final String baseUrl;

  User? _currentUser;
  String? _token;
  List<WatchlistItem> _watchlist = [];
  final Set<int> _watchlistedMovieIds = {};

  /// Change à chaque connexion ou déconnexion : une réponse demandée par une
  /// session précédente est ainsi reconnue et ignorée.
  int _session = 0;
  int _authAttempt = 0;
  bool _watchlistLoadFailed = false;
  bool _isRefreshingWatchlist = false;
  String? _notice;

  AuthService({String? baseUrl}) : baseUrl = baseUrl ?? defaultBaseUrl;

  User? get currentUser => _currentUser;
  String? get token => _token;
  bool get isAuthenticated => _token != null && _currentUser != null;
  bool get isAdmin => isAuthenticated && (_currentUser?.isAdmin ?? false);
  List<WatchlistItem> get watchlist => _watchlist;
  Set<int> get watchlistedMovieIds => _watchlistedMovieIds;

  bool isMovieInWatchlist(int movieId) => _watchlistedMovieIds.contains(movieId);

  /// Vrai si la Watchlist n'a pas pu être chargée : elle n'est pas forcément vide.
  bool get watchlistLoadFailed => _watchlistLoadFailed;
  bool get isRefreshingWatchlist => _isRefreshingWatchlist;

  /// Message global à afficher une seule fois (session expirée, par exemple).
  String? takeNotice() {
    final notice = _notice;
    _notice = null;
    return notice;
  }

  @override
  void dispose() {
    _session++;
    _authAttempt++;
    super.dispose();
  }

  Map<String, String> getAuthHeaders() {
    final headers = {'Content-Type': 'application/json'};
    if (_token != null) {
      headers['Authorization'] = 'Bearer $_token';
    }
    return headers;
  }

  /// Envoie une requête authentifiée avec délai, contrôle du 401 et de la session.
  Future<http.Response> authorizedRequest(
    Future<http.Response> Function(Map<String, String> headers) send, {
    Duration timeout = defaultRequestTimeout,
  }) async {
    final session = _session;
    final sentToken = _token;
    if (sentToken == null) throw _authenticationRequired;

    http.Response? response;
    Object? failure;
    try {
      response = await send(getAuthHeaders()).timeout(timeout);
    } catch (e) {
      failure = e;
    }

    if (session != _session) {
      throw const ApiException(
        ApiErrorKind.sessionChanged,
        'Cette action appartenait à une session précédente.',
      );
    }
    if (response == null) throw ApiException.from(failure!);
    if (response.statusCode == 401) {
      if (sentToken != _token) {
        // Jeton remplacé entre-temps (mot de passe modifié) : session valide.
        throw const ApiException(
          ApiErrorKind.request,
          'La session a été renouvelée pendant cette action. Réessayez.',
        );
      }
      _closeSession(notice: sessionExpiredMessage);
      throw const ApiException(
        ApiErrorKind.sessionExpired,
        sessionExpiredMessage,
      );
    }
    return response;
  }

  /// Envoie des identifiants. Un 401 signifie ici « identifiants refusés »,
  /// jamais « session expirée ». Aucune relance automatique.
  Future<User> _authenticate(
    String path,
    Map<String, dynamic> payload, {
    required int successStatus,
    required String fallback,
  }) async {
    final attempt = ++_authAttempt;
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl$path'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(authRequestTimeout);
      if (response.statusCode != successStatus) {
        throw ApiException.fromResponse(response, fallback);
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final token = data['access_token'] as String;
      final user = User.fromJson(data['user'] as Map<String, dynamic>);
      if (attempt != _authAttempt) {
        throw const ApiException(
          ApiErrorKind.sessionChanged,
          'Une connexion plus récente a été effectuée.',
        );
      }
      _resetSession();
      _token = token;
      _currentUser = user;
      notifyListeners();
      await _loadWatchlistAfterSignIn();
      return user;
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// La connexion reste acquise même si la Watchlist n'est pas disponible.
  Future<void> _loadWatchlistAfterSignIn() async {
    try {
      await refreshWatchlist();
    } on ApiException catch (e) {
      if (e.isSessionEnd) return;
      _notice =
          'Vous êtes connecté, mais votre Watchlist n’a pas pu être chargée.';
      notifyListeners();
    }
  }

  /// Inscription d'un nouvel utilisateur (toujours avec rôle USER)
  Future<User> register(
    String email,
    String password, {
    String? displayName,
  }) async {
    final payload = <String, dynamic>{
      'email': email,
      'password': password,
    };
    if (displayName != null && displayName.trim().isNotEmpty) {
      payload['display_name'] = displayName.trim();
    }

    try {
      return await _authenticate(
        '/auth/register',
        payload,
        successStatus: 201,
        fallback: 'Échec de l\'inscription',
      );
    } on ApiException catch (e) {
      if (e.kind != ApiErrorKind.timeout) rethrow;
      throw const ApiException(
        ApiErrorKind.timeout,
        'Le serveur n’a pas répondu à temps. Votre compte a peut-être été créé : essayez de vous connecter avant de recommencer.',
      );
    }
  }

  /// Connexion utilisateur
  Future<User> login(String email, String password) {
    return _authenticate(
      '/auth/login',
      {'email': email, 'password': password},
      successStatus: 200,
      fallback: 'Identifiants invalides',
    );
  }

  /// Déconnexion
  void logout() {
    _authAttempt++; // une connexion encore en cours est abandonnée
    _closeSession();
  }

  void _closeSession({String? notice}) {
    _resetSession();
    _notice = notice;
    notifyListeners();
  }

  void _resetSession() {
    _session++;
    _token = null;
    _currentUser = null;
    _watchlist = [];
    _watchlistedMovieIds.clear();
    _watchlistLoadFailed = false;
    _isRefreshingWatchlist = false;
    _notice = null;
  }

  /// Rafraîchissement de la Watchlist depuis le backend
  Future<List<WatchlistItem>> refreshWatchlist() async {
    if (!isAuthenticated) return [];
    if (_isRefreshingWatchlist) return _watchlist;

    final session = _session;
    final uri = Uri.parse('$baseUrl/watchlist');
    _isRefreshingWatchlist = true;
    _watchlistLoadFailed = false;
    notifyListeners();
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
        notifyListeners();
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
      notifyListeners();
      return item;
    } else {
      throw ApiException.fromResponse(response, 'Impossible d\'ajouter à la watchlist');
    }
  }

  /// Mise à jour du statut d'un film dans la Watchlist
  Future<WatchlistItem> updateWatchlistStatus(
    int movieId, {
    required String status,
  }) async {
    if (!isAuthenticated) {
      throw _authenticationRequired;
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
      notifyListeners();
      return updated;
    } else {
      throw ApiException.fromResponse(response, 'Erreur lors de la mise à jour');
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
      notifyListeners();
    } else {
      throw ApiException.fromResponse(response, 'Erreur lors de la suppression');
    }
  }

  /// Récupère le profil complet depuis le serveur
  Future<User> fetchProfile() async {
    if (!isAuthenticated) {
      throw _authenticationRequired;
    }
    final uri = Uri.parse('$baseUrl/profile');
    final response = await authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      _currentUser = User.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
      notifyListeners();
      return _currentUser!;
    }
    throw ApiException.fromResponse(response, 'Impossible de charger le profil');
  }

  /// Met à jour les informations personnelles (nom d'affichage, avatar)
  Future<User> updateProfile({
    String? displayName,
    String? avatarUrl,
  }) async {
    if (!isAuthenticated) {
      throw _authenticationRequired;
    }
    final uri = Uri.parse('$baseUrl/profile');
    final response = await authorizedRequest(
      (headers) => http.patch(
        uri,
        headers: headers,
        body: jsonEncode({
          'display_name': displayName,
          'avatar_url': avatarUrl,
        }),
      ),
    );
    if (response.statusCode == 200) {
      _currentUser = User.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
      notifyListeners();
      return _currentUser!;
    }
    throw ApiException.fromResponse(response, 'Impossible de mettre à jour le profil');
  }

  /// Met à jour les préférences cinématographiques
  Future<User> updatePreferences({
    required List<String> genres,
    required List<String> moods,
    required List<String> atmospheres,
  }) async {
    if (!isAuthenticated) {
      throw _authenticationRequired;
    }
    final uri = Uri.parse('$baseUrl/profile/preferences');
    final response = await authorizedRequest(
      (headers) => http.put(
        uri,
        headers: headers,
        body: jsonEncode({
          'preferred_genres': genres,
          'preferred_moods': moods,
          'preferred_atmospheres': atmospheres,
        }),
      ),
    );
    if (response.statusCode == 200) {
      _currentUser = User.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
      notifyListeners();
      return _currentUser!;
    }
    throw ApiException.fromResponse(response, 'Impossible d\'enregistrer vos préférences');
  }

  /// Recommandations personnalisées basées sur les préférences du profil
  Future<List<RecommendationItem>> fetchPreferenceRecommendations() async {
    if (!isAuthenticated) return [];
    final uri = Uri.parse('$baseUrl/profile/preferences/recommendations');
    final response = await authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final recs = data['recommendations'] as List<dynamic>? ?? [];
      return recs
          .map((e) => RecommendationItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw ApiException.fromResponse(response, 'Impossible de charger les recommandations');
  }

  /// Liste les films récemment consultés
  Future<List<ViewingHistoryItem>> fetchViewingHistory() async {
    if (!isAuthenticated) return [];
    final uri = Uri.parse('$baseUrl/profile/history');
    final response = await authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      final list = jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      return list
          .map((e) => ViewingHistoryItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw ApiException.fromResponse(response, 'Impossible de charger l\'historique');
  }

  /// Enregistre silencieusement la consultation d'une fiche de film
  Future<void> recordMovieView(int movieId) async {
    if (!isAuthenticated) return;
    try {
      final uri = Uri.parse('$baseUrl/profile/history/$movieId');
      await authorizedRequest(
        (headers) => http.post(uri, headers: headers),
        timeout: const Duration(seconds: 5),
      );
    } catch (_) {
      // Ne jamais interrompre la consultation d'un film si l'enregistrement échoue
    }
  }

  /// Efface l'historique des films consultés
  Future<void> clearViewingHistory() async {
    if (!isAuthenticated) return;
    final uri = Uri.parse('$baseUrl/profile/history');
    final response = await authorizedRequest(
      (headers) => http.delete(uri, headers: headers),
    );
    if (response.statusCode != 200) {
      throw ApiException.fromResponse(response, 'Impossible d\'effacer l\'historique');
    }
  }

  /// Change le mot de passe de l'utilisateur connecté
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (!isAuthenticated) {
      throw _authenticationRequired;
    }
    final uri = Uri.parse('$baseUrl/profile/change-password');
    final response = await authorizedRequest(
      (headers) => http.post(
        uri,
        headers: headers,
        body: jsonEncode({
          'current_password': currentPassword,
          'new_password': newPassword,
        }),
      ),
    );
    if (response.statusCode != 200) {
      throw ApiException.fromResponse(response, 'Impossible de modifier le mot de passe');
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
      throw _authenticationRequired;
    }
    final uri = Uri.parse('$baseUrl/profile');
    final response = await authorizedRequest(
      (headers) => http.delete(
        uri,
        headers: headers,
        body: jsonEncode({'password': password}),
      ),
    );
    if (response.statusCode == 200) {
      logout();
    } else {
      throw ApiException.fromResponse(response, 'Impossible de supprimer le compte');
    }
  }
}
