import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/cinema_profile.dart';
import '../models/recommendation.dart';
import '../models/user.dart';
import 'api_exception.dart';

part 'auth_watchlist.dart';
part 'auth_account.dart';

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

  bool isMovieInWatchlist(int movieId) =>
      _watchlistedMovieIds.contains(movieId);

  /// Vrai si la Watchlist n'a pas pu être chargée : elle n'est pas forcément vide.
  bool get watchlistLoadFailed => _watchlistLoadFailed;
  bool get isRefreshingWatchlist => _isRefreshingWatchlist;

  /// Message global à afficher une seule fois (session expirée, par exemple).
  /// notifyListeners accessible aux extensions des fichiers `part`.
  void _notify() => notifyListeners();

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
    final payload = <String, dynamic>{'email': email, 'password': password};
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
}
