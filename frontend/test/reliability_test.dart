import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cinebook_frontend/widgets/poster_pick_tile.dart';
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
import 'support/fake_credentials.dart';

part 'reliability/session_tests.dart';
part 'reliability/wake_up_tests.dart';
part 'reliability/profile_tests.dart';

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
      return json_({'access_token': '$sessionToken-${++logins}', 'user': user});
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
  await auth.login('test@example.test', testPassword);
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

final waking = find.textContaining('Le serveur démarre');
final down = find.textContaining('Le serveur ne répond pas');
int count(List<String> log, String suffix) =>
    log.where((path) => path.endsWith(suffix)).length;
Widget profile(AuthService auth) => app(
  UserProfileScreen(
    apiService: ApiService(),
    authService: auth,
    onOpenDetails: (_) {},
    onAddToMix: (_) {},
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });
  group('Erreurs HTTP', _erreursHttpTests);
  group('Session', _sessionTests);
  group('Réveil du serveur', _reveilDuServeurTests);
  group(
    'Profil, Watchlist et bibliothèque',
    _profilWatchlistEtBibliothequeTests,
  );
}

void _erreursHttpPanneReseauSans() {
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
      () => failure(AuthService().register('abc', testPassword)),
    );
    expect(error.kind, ApiErrorKind.validation);
    expect(error.message, "Format d'adresse email invalide.");
  });
}

void _erreursHttpDelaiDe15() {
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
            AuthService().register('test@example.test', testPassword),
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
      await tester.enterText(find.byType(TextField).at(1), testPassword);
      await tester.tap(find.text('SE CONNECTER'));
      await elapse(tester, 4);
      expect(find.textContaining('Le serveur démarre'), findsOneWidget);
      await elapse(tester, 72);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('trop de temps'), findsOneWidget);
    });
  });
}

void _erreursHttpTests() {
  _erreursHttpPanneReseauSans();
  _erreursHttpDelaiDe15();
}
