part of '../profiles_rbac_test.dart';

void _adminSeesAdminDashboardWith() {
  testWidgets(
    'ADMIN sees Admin dashboard with real stats, TMDb search and user management',
    (tester) async {
      _desktop(tester);
      final backend = _AdminBackend();
      await http.runWithClient(() async {
        await _checkAdminOverview(tester);
        await _checkAdminTabs(tester);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => MockClient((r) async => backend.handle(r)));
    },
  );
}

Future<void> _checkAdminOverview(WidgetTester tester) async {
  await _signIn(tester, 'admin@cinebook.test', testPassword);

  expect(find.text('Admin'), findsOneWidget);
  await tester.tap(find.text('Admin'));
  await tester.pumpAndSettle();

  expect(find.text('Administration CineBook'), findsOneWidget);
  expect(find.text('142'), findsOneWidget);
  expect(find.text('12'), findsOneWidget);
}

Future<void> _checkAdminTabs(WidgetTester tester) async {
  await tester.tap(find.text('Catalogue & TMDb'));
  await tester.pumpAndSettle();
  expect(find.text('Blade Runner 2049 (2017)'), findsOneWidget);
  expect(find.text('Ajouter depuis TMDb'), findsOneWidget);

  await tester.tap(find.text('Utilisateurs & Rôles'));
  await tester.pumpAndSettle();
  expect(find.text('Alice'), findsOneWidget);
  expect(find.text('Promouvoir ADMIN'), findsOneWidget);

  await tester.pumpWidget(const SizedBox.shrink());
}

class _AdminBackend {
  final requests = <http.Request>[];

  http.Response handle(http.Request request) {
    requests.add(request);
    return _catalogue(request) ??
        _account(request) ??
        _overview(request) ??
        _users(request) ??
        _jsonResp([]);
  }

  http.Response? _catalogue(http.Request request) {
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
    if (path.endsWith('/genres')) {
      return _jsonResp([
        {'name': 'Drama'},
      ]);
    }
    if (path.endsWith('/tags')) {
      return _jsonResp([
        {'name': 'melancholic'},
      ]);
    }
    if (path.endsWith('/movies/count')) {
      return _jsonResp({'total': 142, 'filtered': 142});
    }
    if (path.endsWith('/movies')) {
      return _jsonResp([]);
    }
    return null;
  }

  http.Response? _account(http.Request request) {
    final path = request.url.path;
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
    return null;
  }

  http.Response? _overview(http.Request request) {
    final path = request.url.path;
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
        'top_genres': [
          {'name': 'Drama', 'count': 60},
        ],
        'top_atmosphere_tags': [
          {'name': 'melancholic', 'count': 45},
        ],
      });
    }
    return null;
  }

  http.Response? _users(http.Request request) {
    final path = request.url.path;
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
    return null;
  }
}

void _admindashboardscreenRefusesNonAdminUsers() {
  testWidgets(
    'AdminDashboardScreen refuses non-admin users without calling admin API',
    (tester) async {
      final requests = <http.Request>[];
      await http.runWithClient(() async {
        final auth = AuthService();
        await auth.login('user@example.com', testPassword);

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
      }, () => MockClient((r) async => _nonAdminBackend(requests, r)));
    },
  );
}

/// Connexion d'un utilisateur ordinaire ; toutes les requêtes sont enregistrées.
http.Response _nonAdminBackend(List<http.Request> requests, http.Request r) {
  requests.add(r);
  if (r.url.path.endsWith('/auth/login')) {
    return _jsonResp({
      'access_token': _testUserToken,
      'user': {'id': 9, 'email': 'user@example.com', 'role': 'USER'},
    });
  }
  return _jsonResp([]);
}
