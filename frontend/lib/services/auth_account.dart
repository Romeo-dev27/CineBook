part of 'auth_service.dart';

extension AuthAccount on AuthService {
  /// Récupère le profil complet depuis le serveur
  Future<User> fetchProfile() async {
    if (!isAuthenticated) {
      throw AuthService._authenticationRequired;
    }
    final uri = Uri.parse('$baseUrl/profile');
    final response = await authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      _currentUser = User.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
      _notify();
      return _currentUser!;
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de charger le profil',
    );
  }

  /// Met à jour les informations personnelles (nom d'affichage, avatar)
  Future<User> updateProfile({String? displayName, String? avatarUrl}) async {
    if (!isAuthenticated) {
      throw AuthService._authenticationRequired;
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
      _notify();
      return _currentUser!;
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de mettre à jour le profil',
    );
  }

  /// Met à jour les préférences cinématographiques
  Future<User> updatePreferences({
    required List<String> genres,
    required List<String> moods,
    required List<String> atmospheres,
  }) async {
    if (!isAuthenticated) {
      throw AuthService._authenticationRequired;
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
      _notify();
      return _currentUser!;
    }
    throw ApiException.fromResponse(
      response,
      'Impossible d\'enregistrer vos préférences',
    );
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
    throw ApiException.fromResponse(
      response,
      'Impossible de charger les recommandations',
    );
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
    throw ApiException.fromResponse(
      response,
      'Impossible de charger l\'historique',
    );
  }

  /// Statistiques du profil cinématographique (calculées par le serveur, propres à l'utilisateur).
  Future<CinemaProfile> fetchCinemaProfile() async {
    if (!isAuthenticated) {
      throw AuthService._authenticationRequired;
    }
    final uri = Uri.parse('$baseUrl/profile/cinema');
    final response = await authorizedRequest(
      (headers) => http.get(uri, headers: headers),
    );
    if (response.statusCode == 200) {
      return CinemaProfile.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
    }
    throw ApiException.fromResponse(
      response,
      'Impossible de charger le profil cinématographique',
    );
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
      throw ApiException.fromResponse(
        response,
        'Impossible d\'effacer l\'historique',
      );
    }
  }

  /// Change le mot de passe de l'utilisateur connecté
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (!isAuthenticated) {
      throw AuthService._authenticationRequired;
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
      throw ApiException.fromResponse(
        response,
        'Impossible de modifier le mot de passe',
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
      throw AuthService._authenticationRequired;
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
      throw ApiException.fromResponse(
        response,
        'Impossible de supprimer le compte',
      );
    }
  }
}
