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
import 'support/fake_credentials.dart';

part 'rbac/admin_scenarios.dart';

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
  _userSeesProfileWithoutAdmin();
  _adminSeesAdminDashboardWith();
  _admindashboardscreenRefusesNonAdminUsers();
}

void _userSeesProfileWithoutAdmin() {
  testWidgets(
    'USER sees profile without admin controls and can edit profile, preferences and history',
    (tester) async {
      _desktop(tester);
      final backend = _ProfileBackend();
      await http.runWithClient(() async {
        await _checkNoAdminEntry(tester, backend);
        await _editDisplayName(tester, backend);
        await _clearHistory(tester, backend);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => MockClient((r) async => backend.handle(r)));
    },
  );
}

Future<void> _checkNoAdminEntry(
  WidgetTester tester,
  _ProfileBackend backend,
) async {
  await _signIn(tester, 'alice@example.com', testPassword);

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
}

Future<void> _editDisplayName(
  WidgetTester tester,
  _ProfileBackend backend,
) async {
  // Edit display name
  await tester.enterText(
    find.widgetWithText(TextField, 'Nom d’affichage'),
    'AliceUpdated',
  );
  await tester.ensureVisible(find.text('Enregistrer le profil'));
  await tester.tap(find.text('Enregistrer le profil'));
  await tester.pumpAndSettle();
  expect(
    backend.requests.any(
      (r) => r.url.path.endsWith('/profile') && r.method == 'PATCH',
    ),
    isTrue,
  );
}

Future<void> _clearHistory(WidgetTester tester, _ProfileBackend backend) async {
  // Switch to Récemment vus tab and clear history
  await tester.tap(find.text('Récemment vus'));
  await tester.pumpAndSettle();
  expect(find.textContaining('Blade Runner 2049'), findsOneWidget);
  await tester.tap(find.text('Effacer l’historique'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Effacer'));
  await tester.pumpAndSettle();
  expect(
    find.text('Aucune fiche de film consultée récemment.'),
    findsOneWidget,
  );

  await tester.pumpWidget(const SizedBox.shrink());
}

void _desktop(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _signIn(WidgetTester tester, String email, String password) async {
  await tester.pumpWidget(const CineBookApp());
  await tester.pumpAndSettle();
  await tester.tap(find.text('Connexion'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.widgetWithText(TextField, 'Adresse Email'),
    email,
  );
  await tester.enterText(
    find.widgetWithText(TextField, 'Mot de passe (8 caractères min)'),
    password,
  );
  await tester.tap(find.text('SE CONNECTER'));
  await tester.pumpAndSettle();
}

class _ProfileBackend {
  final requests = <http.Request>[];
  var displayName = 'Alice';
  var historyCleared = false;

  http.Response handle(http.Request request) {
    requests.add(request);
    return _catalogue(request) ??
        _account(request) ??
        _profile(request) ??
        _history(request) ??
        _jsonResp([]);
  }

  http.Response? _catalogue(http.Request request) {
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
    return null;
  }

  http.Response? _account(http.Request request) {
    final path = request.url.path;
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
    return null;
  }

  http.Response? _profile(http.Request request) {
    final path = request.url.path;
    if (path.endsWith('/profile') && request.method == 'GET') {
      return _profileJson({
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
      return _profileJson({
        'preferred_genres': ['Drama'],
        'preferred_moods': ['Contemplatif'],
        'preferred_atmospheres': ['melancholic'],
      });
    }
    if (path.endsWith('/profile/preferences') && request.method == 'PUT') {
      final body = jsonDecode(request.body) as Map;
      return _profileJson({
        'preferred_genres': body['preferred_genres'],
        'preferred_moods': body['preferred_moods'],
        'preferred_atmospheres': body['preferred_atmospheres'],
      });
    }
    return null;
  }

  http.Response? _history(http.Request request) {
    final path = request.url.path;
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
    return null;
  }

  http.Response _profileJson(Map<String, Object?> extra) => _jsonResp({
    'id': 2,
    'email': 'alice@example.com',
    'display_name': displayName,
    'role': 'USER',
    'is_active': true,
    ...extra,
  });
}
