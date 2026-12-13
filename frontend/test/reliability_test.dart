import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cinebook_frontend/main.dart';
import 'package:cinebook_frontend/models/recommendation.dart';
import 'package:cinebook_frontend/screens/movie_library_screen.dart';
import 'package:cinebook_frontend/screens/user_profile_screen.dart';
import 'package:cinebook_frontend/screens/watchlist_suggestions_screen.dart';
import 'package:cinebook_frontend/services/admin_service.dart';
import 'package:cinebook_frontend/services/api_exception.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/auth_dialog.dart';

// Toutes les réponses sont simulées : aucun appel réseau réel.

http.Response json_(Object data, [int code = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object> movie(int id) => {
  'id': id,
  'title': 'Film $id',
  'year': 2020,
  'vote_average': 7.0,
  'vote_count': 100,
  'pacing': 0.5,
  'genres': ['Drama'],
  'atmosphere_tags': <String>[],
};

Map<String, Object> watchlistItem(int id) => {
  'id': id,
  'movie_id': id,
  'status': 'to_watch',
  'movie': movie(id),
};

const user = {'id': 1, 'email': 'test@example.test', 'role': 'USER'};
const expired = {'detail': 'Jeton invalide ou session expirée.'};

typedef Handler = Future<http.Response> Function(http.Request request);

Future<T> withClient<T>(Handler handler, Future<T> Function() body) =>
    http.runWithClient(body, () => MockClient(handler));

/// Réponses d'un backend disponible ; `token-N` est le N-ième jeton délivré.
class Backend {
  int logins = 0;

  Future<http.Response> call(http.Request request) async {
    final path = request.url.path;
    if (path.endsWith('/auth/login')) {
      return json_({'access_token': 'token-${++logins}', 'user': user});
    }
    if (path.endsWith('/health')) return json_({'status': 'healthy'});
    if (path.endsWith('/genres')) {
      return json_([
        {'name': 'Drama'},
      ]);
    }
    if (path.endsWith('/tags')) return json_(<Object>[]);
    if (path.endsWith('/movies/count')) {
      return json_({'total': 2, 'filtered': 2});
    }
    if (path.endsWith('/movies')) return json_([movie(1), movie(2)]);
    if (path.endsWith('/watchlist')) return json_(<Object>[]);
    if (path.endsWith('/profile/history')) return json_(<Object>[]);
    if (path.endsWith('/profile')) return json_(user);
    return json_({'detail': 'Introuvable'}, 404);
  }
}

Future<ApiException> failure(Future<Object?> future) async {
  try {
    await future;
  } on ApiException catch (error) {
    return error;
  }
  throw StateError('Une ApiException était attendue.');
}

Future<AuthService> signedIn() async {
  final auth = AuthService();
  await auth.login('test@example.test', 'password123');
  return auth;
}

void viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1440, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

/// Avance l'horloge simulée seconde par seconde.
Future<void> elapse(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

Widget app(Widget home) => MaterialApp(theme: AppTheme.darkTheme, home: home);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });

  group('Erreurs HTTP', () {
    Future<ApiException> recommend(Handler handler) => withClient(
      handler,
      () => failure(
        ApiService().getRecommendations(
          movieId: 1,
          weights: RecommendationWeights.equilibre,
        ),
      ),
    );

    void expectNoTechnicalText(ApiException error) {
      for (final raw in ['http://', '<html', 'Exception', 'Traceback', '{']) {
        expect(error.message, isNot(contains(raw)));
      }
    }

    test('panne réseau sans URL technique', () async {
      final error = await recommend(
        (r) async => throw http.ClientException('Failed to fetch', r.url),
      );
      expect(error.kind, ApiErrorKind.network);
      expectNoTechnicalText(error);
    });

    test('500 et page HTML sans détail interne', () async {
      for (final response in [
        json_({'detail': 'Traceback: secret'}, 500),
        http.Response('<html>Bad gateway</html>', 502),
      ]) {
        final error = await recommend((r) async => response);
        expect(error.kind, ApiErrorKind.server);
        expectNoTechnicalText(error);
      }
    });

    test('200 non JSON classé comme réponse inattendue', () async {
      final error = await recommend(
        (r) async => http.Response('<html>Loading</html>', 200),
      );
      expect(error.kind, ApiErrorKind.invalidResponse);
      expectNoTechnicalText(error);
    });

    test('401 sur une route publique : aucune session concernée', () async {
      final backend = Backend();
      await withClient(
        (r) async => r.url.path.endsWith('/recommend')
            ? json_({'detail': 'Refusé'}, 401)
            : backend(r),
        () async {
          final auth = await signedIn();
          final error = await failure(
            ApiService().getRecommendations(
              movieId: 1,
              weights: RecommendationWeights.equilibre,
            ),
          );
          expect(error.kind, ApiErrorKind.unauthorized);
          expect(auth.isAuthenticated, isTrue);
        },
      );
    });

    test('422 : message de validation utile, sans la liste brute', () async {
      final error = await withClient(
        (r) async => json_({
          'detail': [
            {
              'loc': ['body', 'email'],
              'msg': "Value error, Format d'adresse email invalide.",
              'input': 'abc',
            },
          ],
        }, 422),
        () => failure(AuthService().register('abc', 'password123')),
      );
      expect(error.kind, ApiErrorKind.validation);
      expect(error.message, "Format d'adresse email invalide.");
    });

    testWidgets('délai de 15 s sur une requête ordinaire', (tester) async {
      await withClient((r) => Completer<http.Response>().future, () async {
        ApiException? error;
        unawaited(
          failure(ApiService().getMovies()).then((value) => error = value),
        );
        await tester.pump(const Duration(seconds: 14));
        expect(error, isNull);
        await tester.pump(const Duration(seconds: 2));
        expect(error?.kind, ApiErrorKind.timeout);
      });
    });

    testWidgets('inscription : 75 s, un seul envoi, compte peut-être créé', (
      tester,
    ) async {
      var posts = 0;
      await withClient(
        (r) {
          posts++;
          return Completer<http.Response>().future;
        },
        () async {
          ApiException? error;
          unawaited(
            failure(
              AuthService().register('test@example.test', 'password123'),
            ).then((value) => error = value),
          );
          await tester.pump(const Duration(seconds: 74));
          expect(error, isNull);
          await tester.pump(const Duration(seconds: 2));
          expect(error?.kind, ApiErrorKind.timeout);
          expect(error?.message, contains('peut-être été créé'));
          await tester.pump(const Duration(minutes: 5));
          expect(posts, 1);
        },
      );
    });

    testWidgets('la fenêtre de connexion explique une attente puis échoue', (
      tester,
    ) async {
      await withClient((r) => Completer<http.Response>().future, () async {
        final auth = AuthService();
        await tester.pumpWidget(
          app(Scaffold(body: AuthDialog(authService: auth))),
        );
        await tester.enterText(find.byType(TextField).at(0), 'a@b.test');
        await tester.enterText(find.byType(TextField).at(1), 'password123');
        await tester.tap(find.text('SE CONNECTER'));
        await elapse(tester, 4);
        expect(find.textContaining('Le serveur démarre'), findsOneWidget);
        await elapse(tester, 72);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.textContaining('trop de temps'), findsOneWidget);
      });
    });
  });

  group('Session', () {
    test(
      'mauvais mot de passe : ni déconnexion ni « session expirée »',
      () async {
        final backend = Backend();
        var reject = false;
        await withClient(
          (r) async => reject
              ? json_({'detail': 'Identifiants incorrects.'}, 401)
              : backend(r),
          () async {
            final auth = await signedIn();
            reject = true;
            final error = await failure(
              auth.login('test@example.test', 'faux'),
            );
            expect(error.kind, ApiErrorKind.unauthorized);
            expect(error.message, 'Identifiants incorrects.');
            expect(auth.isAuthenticated, isTrue);
            expect(auth.takeNotice(), isNull);
          },
        );
      },
    );

    test('plusieurs 401 simultanés : une seule déconnexion', () async {
      final backend = Backend();
      var reject = false;
      await withClient(
        (r) async => reject ? json_(expired, 401) : backend(r),
        () async {
          final auth = await signedIn();
          var logouts = 0;
          auth.addListener(() {
            if (!auth.isAuthenticated && auth.takeNotice() != null) logouts++;
          });
          reject = true;
          await Future.wait([
            failure(auth.fetchProfile()),
            failure(auth.fetchViewingHistory()),
            failure(auth.fetchPreferenceRecommendations()),
          ]);
          expect(auth.isAuthenticated, isFalse);
          expect(logouts, 1);
        },
      );
    });

    test('401 sur l’administration : déconnexion', () async {
      final backend = Backend();
      await withClient(
        (r) async =>
            r.url.path.contains('/admin/') ? json_(expired, 401) : backend(r),
        () async {
          final auth = await signedIn();
          final error = await failure(AdminService(auth).getOverview());
          expect(error.kind, ApiErrorKind.sessionExpired);
          expect(auth.isAuthenticated, isFalse);
        },
      );
    });

    test('401 d’un ancien jeton après une nouvelle connexion', () async {
      final backend = Backend();
      final late_ = Completer<http.Response>();
      await withClient(
        (r) => r.url.path.endsWith('/profile') ? late_.future : backend(r),
        () async {
          final auth = await signedIn();
          final pending = failure(auth.fetchProfile());
          await auth.login('test@example.test', 'password123');
          late_.complete(json_(expired, 401));
          expect((await pending).kind, ApiErrorKind.sessionChanged);
          expect(auth.token, 'token-2');
          expect(auth.takeNotice(), isNull);
        },
      );
    });

    test('401 d’un jeton remplacé par un changement de mot de passe', () async {
      final backend = Backend();
      final late_ = Completer<http.Response>();
      await withClient(
        (r) async {
          if (r.url.path.endsWith('/change-password')) {
            return json_({'access_token': 'renewed'});
          }
          if (r.url.path.endsWith('/profile')) return late_.future;
          return backend(r);
        },
        () async {
          final auth = await signedIn();
          final pending = failure(auth.fetchProfile());
          await auth.changePassword(
            currentPassword: 'password123',
            newPassword: 'password456',
          );
          late_.complete(json_(expired, 401));
          await pending;
          expect(auth.token, 'renewed');
        },
      );
    });

    test('réponses tardives après déconnexion ignorées', () async {
      final backend = Backend();
      final profile = Completer<http.Response>();
      final watchlist = Completer<http.Response>();
      var hold = false;
      await withClient(
        (r) async {
          if (hold && r.url.path.endsWith('/profile')) return profile.future;
          if (hold && r.url.path.endsWith('/watchlist')) {
            return watchlist.future;
          }
          return backend(r);
        },
        () async {
          final auth = await signedIn();
          hold = true;
          final first = failure(auth.fetchProfile());
          final second = failure(auth.refreshWatchlist());
          auth.logout();
          profile.complete(json_(user));
          watchlist.complete(json_([watchlistItem(7)]));
          await first;
          await second;
          expect(auth.currentUser, isNull);
          expect(auth.watchlist, isEmpty);
          expect(auth.watchlistedMovieIds, isEmpty);
          expect(auth.watchlistLoadFailed, isFalse);
        },
      );
    });

    test('connexion réussie malgré l’échec de la Watchlist', () async {
      final backend = Backend();
      var fail = true;
      await withClient(
        (r) async {
          if (!r.url.path.endsWith('/watchlist')) return backend(r);
          if (fail) throw http.ClientException('Failed to fetch', r.url);
          return json_([watchlistItem(7)]);
        },
        () async {
          final auth = await signedIn();
          expect(auth.isAuthenticated, isTrue);
          expect(auth.watchlistLoadFailed, isTrue);
          expect(auth.takeNotice(), contains('Watchlist'));
          fail = false;
          await auth.retryWatchlist();
          expect(auth.watchlistLoadFailed, isFalse);
          expect(auth.watchlistedMovieIds, {7});
        },
      );
    });

    testWidgets('session expirée : l’utilisateur est prévenu', (tester) async {
      viewport(tester);
      final backend = Backend();
      await withClient(
        (r) async =>
            r.url.path.endsWith('/profile') ? json_(expired, 401) : backend(r),
        () async {
          await tester.pumpWidget(const CineBookApp());
          await frames(tester);
          await tester.tap(find.text('Connexion'));
          await frames(tester);
          await tester.enterText(find.byType(TextField).last, 'password123');
          await tester.enterText(
            find.widgetWithText(TextField, 'Adresse Email'),
            'test@example.test',
          );
          await tester.tap(find.text('SE CONNECTER'));
          await frames(tester);
          await tester.tap(find.byTooltip('test@example.test'));
          await frames(tester);
          await tester.tap(find.text('Mon Profil'));
          await frames(tester);
          await frames(tester);
          expect(find.text(AuthService.sessionExpiredMessage), findsOneWidget);
          expect(
            find.text('Connectez-vous pour accéder à votre profil.'),
            findsOneWidget,
          );
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    });
  });

  group('Réveil du serveur', () {
    final waking = find.textContaining('Le serveur démarre');
    final down = find.textContaining('Le serveur ne répond pas');

    int count(List<String> log, String suffix) =>
        log.where((path) => path.endsWith(suffix)).length;

    testWidgets('serveur disponible : ni bannière ni requête en double', (
      tester,
    ) async {
      viewport(tester);
      final backend = Backend();
      final log = <String>[];
      await withClient(
        (r) {
          log.add(r.url.path);
          return backend(r);
        },
        () async {
          await tester.pumpWidget(const CineBookApp());
          await elapse(tester, 10);
          expect(waking, findsNothing);
          expect(down, findsNothing);
          for (final path in [
            '/health',
            '/movies',
            '/movies/count',
            '/genres',
          ]) {
            expect(count(log, path), 1, reason: path);
          }
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    });

    testWidgets('réveil après plusieurs essais : tout est rechargé', (
      tester,
    ) async {
      viewport(tester);
      final backend = Backend();
      final log = <String>[];
      var up = false;
      var inFlight = 0;
      var maxInFlight = 0;
      await withClient(
        (r) async {
          log.add(r.url.path);
          if (r.url.path.endsWith('/health')) {
            maxInFlight = ++inFlight > maxInFlight ? inFlight : maxInFlight;
            await Future<void>.delayed(const Duration(seconds: 2));
            inFlight--;
          }
          if (!up) return http.Response('<html>Loading</html>', 503);
          return backend(r);
        },
        () async {
          await tester.pumpWidget(const CineBookApp());
          await elapse(tester, 2);
          expect(waking, findsNothing);
          await elapse(tester, 2);
          expect(waking, findsOneWidget);
          await elapse(tester, 12);
          up = true;
          await elapse(tester, 8);
          expect(count(log, '/health'), greaterThan(3));
          expect(maxInFlight, 1);
          expect(waking, findsNothing);
          expect(down, findsNothing);
          for (final path in ['/movies', '/movies/count', '/genres']) {
            expect(count(log, path), 2, reason: path);
          }
          expect(find.widgetWithText(ActionChip, 'Film 1'), findsOneWidget);
          expect(find.textContaining('2 FILMS'), findsOneWidget);
          expect(find.text('Suggestions par genre'), findsOneWidget);
          final checks = count(log, '/health');
          await elapse(tester, 30);
          expect(count(log, '/health'), checks);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    });

    testWidgets('indisponible après 90 s, puis relance manuelle', (
      tester,
    ) async {
      viewport(tester);
      final backend = Backend();
      final log = <String>[];
      var up = false;
      await withClient(
        (r) {
          log.add(r.url.path);
          return up ? backend(r) : Completer<http.Response>().future;
        },
        () async {
          await tester.pumpWidget(const CineBookApp());
          await elapse(tester, 88);
          expect(waking, findsOneWidget);
          expect(down, findsNothing);
          await elapse(tester, 4);
          expect(down, findsOneWidget);
          await elapse(tester, 20);
          final checks = count(log, '/health');
          await elapse(tester, 60);
          expect(count(log, '/health'), checks);
          expect(count(log, '/movies/count'), 1);

          up = true;
          await tester.tap(find.widgetWithText(TextButton, 'Réessayer'));
          await frames(tester);
          expect(down, findsNothing);
          expect(waking, findsNothing);
          expect(count(log, '/health'), checks + 1);
          for (final path in ['/movies', '/movies/count', '/genres']) {
            expect(count(log, path), 2, reason: path);
          }
          expect(find.widgetWithText(ActionChip, 'Film 1'), findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    });
  });

  group('Profil, Watchlist et bibliothèque', () {
    Widget profile(AuthService auth) => app(
      UserProfileScreen(
        apiService: ApiService(),
        authService: auth,
        onOpenDetails: (_) {},
        onAddToMix: (_) {},
      ),
    );

    testWidgets('un historique en échec n’est pas un historique vide', (
      tester,
    ) async {
      viewport(tester);
      final backend = Backend();
      var fail = true;
      await withClient(
        (r) async => fail && r.url.path.endsWith('/profile/history')
            ? json_({'detail': 'x'}, 500)
            : backend(r),
        () async {
          await tester.pumpWidget(profile(await signedIn()));
          await frames(tester);
          await tester.tap(find.text('Récemment vus'));
          await frames(tester);
          await frames(tester);
          const empty = 'Aucune fiche de film consultée récemment.';
          expect(find.textContaining('Historique non chargé'), findsOneWidget);
          expect(find.text(empty), findsNothing);
          fail = false;
          await tester.tap(find.text('Réessayer'));
          await frames(tester);
          expect(find.text(empty), findsOneWidget);
          expect(find.textContaining('Historique non chargé'), findsNothing);
        },
      );
    });

    testWidgets('un retrait refusé reste visible et le film reste listé', (
      tester,
    ) async {
      viewport(tester);
      final backend = Backend();
      var fail = true;
      await withClient(
        (r) async {
          if (r.method == 'DELETE') {
            return fail ? json_({'detail': 'x'}, 500) : json_({'ok': true});
          }
          if (r.url.path.endsWith('/watchlist')) {
            return json_([watchlistItem(7)]);
          }
          return backend(r);
        },
        () async {
          final auth = await signedIn();
          await tester.pumpWidget(profile(auth));
          await frames(tester);
          await tester.tap(find.text('Watchlist'));
          await frames(tester);
          await frames(tester);
          await tester.tap(find.byTooltip('Retirer de la Watchlist'));
          await frames(tester);
          expect(find.textContaining('Le serveur a rencontré'), findsOneWidget);
          expect(auth.watchlistedMovieIds, {7});
          expect(find.byTooltip('Retirer de la Watchlist'), findsOneWidget);
          fail = false;
          await tester.tap(find.byTooltip('Retirer de la Watchlist'));
          await frames(tester);
          await frames(tester);
          expect(auth.watchlist, isEmpty);
          expect(
            find.textContaining('retiré de votre Watchlist'),
            findsOneWidget,
          );
        },
      );
    });

    testWidgets('une Watchlist non chargée n’est pas présentée comme vide', (
      tester,
    ) async {
      viewport(tester);
      final backend = Backend();
      await withClient(
        (r) async => r.url.path.endsWith('/watchlist')
            ? json_({'detail': 'x'}, 500)
            : backend(r),
        () async {
          await tester.pumpWidget(
            app(
              WatchlistSuggestionsScreen(
                apiService: ApiService(),
                authService: await signedIn(),
                onAddToMix: (_) {},
                onOpenDetails: (_) {},
                onOpenLibrary: () {},
                onOpenWatchlist: () {},
              ),
            ),
          );
          await frames(tester);
          expect(
            find.textContaining('n’a pas pu être chargée'),
            findsOneWidget,
          );
          expect(find.textContaining('Ajoutez un film'), findsNothing);
        },
      );
    });

    testWidgets('pagination en échec : films conservés, relance sans doublon', (
      tester,
    ) async {
      viewport(tester);
      final backend = Backend();
      var fail = true;
      int? pageSize;
      await withClient(
        (r) async {
          if (r.url.path.endsWith('/movies/count')) {
            return json_({'total': 100, 'filtered': 100});
          }
          if (!r.url.path.endsWith('/movies')) return backend(r);
          final skip = int.parse(r.url.queryParameters['skip']!);
          pageSize = int.parse(r.url.queryParameters['limit']!);
          if (skip > 0 && fail) return json_({'detail': 'x'}, 500);
          // La page suivante recouvre d'un film la précédente.
          final start = skip == 0 ? 1 : skip;
          return json_([for (var i = 0; i < pageSize!; i++) movie(start + i)]);
        },
        () async {
          await tester.pumpWidget(
            app(
              MovieLibraryScreen(
                apiService: ApiService(),
                authService: AuthService(),
                onOpenDetails: (_) {},
                onOpenHome: () {},
                onOpenWatchlist: () {},
              ),
            ),
          );
          await frames(tester);
          int shown() =>
              (tester.widget<GridView>(find.byType(GridView)).childrenDelegate
                      as SliverChildBuilderDelegate)
                  .childCount!;
          expect(shown(), pageSize);
          await tester.tap(find.text('Charger plus de films'));
          await frames(tester);
          expect(shown(), pageSize);
          expect(find.textContaining('La suite n’a pas pu'), findsOneWidget);
          fail = false;
          await tester.tap(find.text('Réessayer de charger la suite'));
          await frames(tester);
          expect(shown(), pageSize! * 2 - 1);
          expect(find.textContaining('La suite n’a pas pu'), findsNothing);
        },
      );
    });
  });
}
