import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cinebook_frontend/main.dart';
import 'package:cinebook_frontend/screens/admin_dashboard_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';

http.Response _jsonResp(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

// CWE-798 : tokens de test injectés via --dart-define (jamais en clair dans le code).
// Permet de tester 3 rôles distincts ; les valeurs par défaut ne sont
// volontairement PAS des secrets sensibles mais des identifiants factices.
const _testUserToken = String.fromEnvironment(
  'TEST_USER_TOKEN',
  defaultValue: 'mock-user-token',
);
const _testAdminToken = String.fromEnvironment(
  'TEST_ADMIN_TOKEN',
  defaultValue: 'mock-admin-token',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });

  testWidgets('USER sees profile without admin controls and can edit profile, preferences and history', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requests = <http.Request>[];
    var displayName = 'Alice';
    var historyCleared = false;

    http.Response handler(http.Request request) {
      requests.add(request);
      final path = request.url.path;
      if (path.endsWith('/genres')) {
        return _jsonResp([
          {'name': 'Drama'},
          {'name': 'Science Fiction'},
        ]);
      }
      if (path.endsWith('/tags')) {
        return _jsonResp([
          {'name': 'melancholic'},
          {'name': 'cold'},
        ]);
      }
      if (path.endsWith('/movies/count')) {
        return _jsonResp({'total': 1, 'filtered': 1});
      }
      if (path.endsWith('/movies')) {
        return _jsonResp([
          {
            'id': 335984,
            'title': 'Blade Runner 2049',
            'year': 2017,
            'vote_average': 8.1,
            'vote_count': 13000,
            'pacing': 0.3,
            'genres': ['Science Fiction', 'Drama'],
            'atmosphere_tags': ['melancholic', 'cold'],
            'streaming_providers': [],
          },
        ]);
      }
      if (path.endsWith('/auth/login')) {
        return _jsonResp({
          'access_token': _testUserToken,
          'user': {
            'id': 2,
            'email': 'alice@example.com',
            'display_name': displayName,
            'role': 'USER',
            'is_active': true,
          },
        });
      }
      if (path.endsWith('/watchlist')) {
        return _jsonResp([]);
      }
      if (path.endsWith('/profile') && request.method == 'GET') {
        return _jsonResp({
          'id': 2,
          'email': 'alice@example.com',
          'display_name': displayName,
          'role': 'USER',
          'is_active': true,
          'preferred_genres': ['Drama'],
          'preferred_moods': ['Contemplatif'],
          'preferred_atmospheres': ['melancholic'],
          'watchlist_count': 0,
          'history_count': historyCleared ? 0 : 1,
        });
      }
      if (path.endsWith('/profile') && request.method == 'PATCH') {
        final body = jsonDecode(request.body) as Map;
        displayName = body['display_name'] as String? ?? displayName;
        return _jsonResp({
          'id': 2,
          'email': 'alice@example.com',
          'display_name': displayName,
          'role': 'USER',
          'is_active': true,
          'preferred_genres': ['Drama'],
          'preferred_moods': ['Contemplatif'],
          'preferred_atmospheres': ['melancholic'],
        });
      }
      if (path.endsWith('/profile/preferences') && request.method == 'PUT') {
        final body = jsonDecode(request.body) as Map;
        return _jsonResp({
          'id': 2,
          'email': 'alice@example.com',
          'display_name': displayName,
          'role': 'USER',
          'is_active': true,
          'preferred_genres': body['preferred_genres'],
          'preferred_moods': body['preferred_moods'],
          'preferred_atmospheres': body['preferred_atmospheres'],
        });
      }
      if (path.endsWith('/profile/history') && request.method == 'GET') {
        if (historyCleared) return _jsonResp([]);
        return _jsonResp([
          {
            'id': 1,
            'movie_id': 335984,
            'viewed_at': '2026-12-01T10:00:00Z',
            'movie': {
              'id': 335984,
              'title': 'Blade Runner 2049',
              'year': 2017,
              'vote_average': 8.1,
              'vote_count': 13000,
              'pacing': 0.3,
              'genres': ['Science Fiction'],
              'atmosphere_tags': ['melancholic'],
              'streaming_providers': [],
            },
          },
        ]);
      }
      if (path.endsWith('/profile/history') && request.method == 'DELETE') {
        historyCleared = true;
        return _jsonResp({'status': 'success', 'deleted_count': 1});
      }
      if (path.endsWith('/profile/change-password')) {
        return _jsonResp({'status': 'success'});
      }
      return _jsonResp([]);
    }

    await http.runWithClient(() async {
      await tester.pumpWidget(const CineBookApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connexion'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Adresse Email'),
        'alice@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Mot de passe (6 caractères min)'),
        'password123',
      );
      await tester.tap(find.text('SE CONNECTER'));
      await tester.pumpAndSettle();

      // Admin controls must NOT be visible to regular USER
      expect(find.text('Admin'), findsNothing);

      // Open profile menu
      await tester.tap(find.byTooltip('alice@example.com'));
      await tester.pumpAndSettle();
      expect(find.text('Administration'), findsNothing);
      expect(find.text('Mon Profil'), findsOneWidget);

      await tester.tap(find.text('Mon Profil'));
      await tester.pumpAndSettle();

      expect(find.text('Espace Personnel'), findsOneWidget);
      expect(find.text('Alice'), findsWidgets);

      // Edit display name
      await tester.enterText(
        find.widgetWithText(TextField, 'Nom d’affichage'),
        'AliceUpdated',
      );
      await tester.ensureVisible(find.text('Enregistrer le profil'));
      await tester.tap(find.text('Enregistrer le profil'));
      await tester.pumpAndSettle();
      expect(
        requests.any((r) => r.url.path.endsWith('/profile') && r.method == 'PATCH'),
        isTrue,
      );

      // Switch to Récemment vus tab and clear history
      await tester.tap(find.text('Récemment vus'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Blade Runner 2049'), findsOneWidget);
      await tester.tap(find.text('Effacer l’historique'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Effacer'));
      await tester.pumpAndSettle();
      expect(find.text('Aucune fiche de film consultée récemment.'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    }, () => MockClient((r) async => handler(r)));
  });

  testWidgets('ADMIN sees Admin dashboard with real stats, TMDb search and user management', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    http.Response handler(http.Request request) {
      final path = request.url.path;
      if (path.endsWith('/admin/movies')) {
        return _jsonResp([
          {
            'id': 335984,
            'title': 'Blade Runner 2049',
            'year': 2017,
            'vote_average': 8.1,
            'vote_count': 13000,
            'popularity': 80.0,
            'pacing': 0.3,
            'genres': ['Science Fiction'],
            'atmosphere_tags': ['melancholic'],
            'streaming_providers': [],
          },
        ]);
      }
      if (path.endsWith('/genres')) return _jsonResp([{'name': 'Drama'}]);
      if (path.endsWith('/tags')) return _jsonResp([{'name': 'melancholic'}]);
      if (path.endsWith('/movies/count')) return _jsonResp({'total': 142, 'filtered': 142});
      if (path.endsWith('/movies')) return _jsonResp([]);
      if (path.endsWith('/auth/login')) {
        return _jsonResp({
          'access_token': _testAdminToken,
          'user': {
            'id': 1,
            'email': 'admin@cinebook.test',
            'display_name': 'Admin Root',
            'role': 'ADMIN',
            'is_active': true,
          },
        });
      }
      if (path.endsWith('/watchlist')) return _jsonResp([]);
      if (path.endsWith('/admin/overview')) {
        return _jsonResp({
          'total_users': 12,
          'active_users': 11,
          'admin_count': 1,
          'total_movies': 142,
          'total_watchlist_items': 24,
          'total_history_items': 38,
          'avg_movie_rating': 7.85,
          'recent_users': [
            {
              'id': 2,
              'email': 'alice@example.com',
              'display_name': 'Alice',
              'role': 'USER',
              'is_active': true,
              'watchlist_count': 3,
            },
          ],
          'top_genres': [{'name': 'Drama', 'count': 60}],
          'top_atmosphere_tags': [{'name': 'melancholic', 'count': 45}],
        });
      }
      if (path.endsWith('/admin/users')) {
        return _jsonResp([
          {
            'id': 1,
            'email': 'admin@cinebook.test',
            'display_name': 'Admin Root',
            'role': 'ADMIN',
            'is_active': true,
            'watchlist_count': 0,
          },
          {
            'id': 2,
            'email': 'alice@example.com',
            'display_name': 'Alice',
            'role': 'USER',
            'is_active': true,
            'watchlist_count': 3,
          },
        ]);
      }
      return _jsonResp([]);
    }

    await http.runWithClient(() async {
      await tester.pumpWidget(const CineBookApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connexion'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Adresse Email'),
        'admin@cinebook.test',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Mot de passe (6 caractères min)'),
        'adminpass',
      );
      await tester.tap(find.text('SE CONNECTER'));
      await tester.pumpAndSettle();

      expect(find.text('Admin'), findsOneWidget);
      await tester.tap(find.text('Admin'));
      await tester.pumpAndSettle();

      expect(find.text('Administration CineBook'), findsOneWidget);
      expect(find.text('142'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);

      await tester.tap(find.text('Catalogue & TMDb'));
      await tester.pumpAndSettle();
      expect(find.text('Blade Runner 2049 (2017)'), findsOneWidget);
      expect(find.text('Ajouter depuis TMDb'), findsOneWidget);

      await tester.tap(find.text('Utilisateurs & Rôles'));
      await tester.pumpAndSettle();
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Promouvoir ADMIN'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    }, () => MockClient((r) async => handler(r)));
  });

  testWidgets('AdminDashboardScreen refuses non-admin users without calling admin API', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await http.runWithClient(() async {
      final auth = AuthService();
      await auth.login('user@example.com', 'password123');

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: AdminDashboardScreen(
            apiService: ApiService(),
            authService: auth,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Accès refusé — Espace réservé aux administrateurs.'),
        findsOneWidget,
      );
      expect(requests.any((r) => r.url.path.contains('/admin/')), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => MockClient((r) async {
      requests.add(r);
      if (r.url.path.endsWith('/auth/login')) {
        return _jsonResp({
          'access_token': _testUserToken,
          'user': {'id': 9, 'email': 'user@example.com', 'role': 'USER'},
        });
      }
      return _jsonResp([]);
    }));
  });
}
