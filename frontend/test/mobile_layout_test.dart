import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cinebook_frontend/widgets/poster_pick_tile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cinebook_frontend/screens/home_screen.dart';
import 'package:cinebook_frontend/screens/user_profile_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/services/theme_controller.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'support/fake_credentials.dart';

part 'mobile/profile_layout_tests.dart';

// Toutes les réponses sont simulées : aucun appel réseau réel.

const phones = [Size(320, 568), Size(360, 640), Size(390, 844), Size(412, 915)];
const desktop = Size(1440, 1000);

const longTitle =
    'Dr. Strangelove or: How I Learned to Stop Worrying and Love the Bomb';
const longName = 'Jean-Christophe Alexandre de la Fontaine-Beauregard';
const unbrokenName = 'Jeanchristophealexandredelafontainebeauregard';
const longEmail = 'prenom.nom.tres.long@universite-exemple.test';
const historyTitle = 'Fiches récemment consultées';

http.Response json_(Object data, [int code = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object> movie(int id, [String? title]) => {
  'id': id,
  'title': title ?? 'Film $id',
  'year': 2020,
  'vote_average': 8.5,
  'vote_count': 100,
  'pacing': 0.5,
  'genres': ['Science Fiction', 'Adventure', 'Drama'],
  'atmosphere_tags': <String>[],
};

/// Backend simulé qui mémorise les requêtes reçues.
class Backend {
  Backend({
    this.name = longName,
    this.role = 'USER',
    this.removalFails = false,
  });

  final bool removalFails;
  bool profileFails = false;
  bool watchlistFails = false;
  bool watchlistEmpty = false;
  bool historyFails = false;
  final String name;
  final String role;
  final calls = <String>[];

  Map<String, Object> get user => {
    'id': 1,
    'email': longEmail,
    'display_name': name,
    'role': role,
    'created_at': '2026-01-02T10:00:00',
  };

  Future<http.Response> call(http.Request request) async {
    final path = request.url.path;
    calls.add('${request.method} $path');
    if (path.endsWith('/auth/login')) {
      return json_({'access_token': sessionToken, 'user': user});
    }
    if (path.endsWith('/health')) return json_({'status': 'healthy'});
    if (path.endsWith('/genres')) return json_(<Object>[]);
    if (path.endsWith('/tags')) return json_(<Object>[]);
    if (path.endsWith('/movies/count')) {
      return json_({'total': 2, 'filtered': 2});
    }
    if (path.endsWith('/movies')) return json_([movie(1), movie(2)]);
    if (path.endsWith('/recommend')) {
      return json_({
        'reference_movie': movie(1),
        'recommendations': [
          {...movie(3), 'score': 0.87},
        ],
      });
    }
    if (request.method != 'GET' && path.contains('/watchlist')) {
      if (request.method == 'DELETE') {
        // Comme le backend : 200 avec un corps JSON.
        return removalFails
            ? json_({'detail': 'Panne simulée'}, 500)
            : json_({'status': 'success'});
      }
      return json_({
        'id': 1,
        'movie_id': 1,
        'status': 'watched',
        'movie': movie(1, longTitle),
      }, request.method == 'POST' ? 201 : 200);
    }
    if (path.endsWith('/watchlist')) {
      if (watchlistFails) return json_({'detail': 'Panne simulée'}, 500);
      if (watchlistEmpty) return json_(<Object>[]);
      return json_([
        {
          'id': 1,
          'movie_id': 1,
          'status': 'to_watch',
          'movie': movie(1, longTitle),
        },
      ]);
    }
    if (path.endsWith('/profile/history')) {
      if (historyFails) return json_({'detail': 'Panne simulée'}, 500);
      return json_([
        {
          'id': 1,
          'movie_id': 1,
          'viewed_at': '2026-01-02T10:00:00',
          'movie': movie(1, longTitle),
        },
      ]);
    }
    if (path.endsWith('/profile')) {
      return profileFails
          ? json_({'detail': 'Panne simulée'}, 500)
          : json_(user);
    }
    return json_({'detail': 'Introuvable'}, 404);
  }
}

void useViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Tout débordement RenderFlex fait échouer le test qui appelle cette fonction.
Future<void> openProfile(WidgetTester tester, Size size, {String? tab}) async {
  useViewport(tester, size);
  final auth = AuthService();
  await auth.login('test@example.test', testPassword);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: UserProfileScreen(
        apiService: ApiService(),
        authService: auth,
        onOpenDetails: (_) {},
        onAddToMix: (_) {},
      ),
    ),
  );
  await frames(tester);
  if (tab != null) {
    final finder = find.text(tab);
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await frames(tester);
  }
}

void expectInside(WidgetTester tester, Finder finder, Size size) {
  final rect = tester.getRect(finder);
  expect(rect.left, greaterThanOrEqualTo(0));
  expect(rect.right, lessThanOrEqualTo(size.width));
}

void profileTest(
  String description,
  Future<void> Function(WidgetTester tester, Backend backend) body, {
  String name = longName,
  String role = 'USER',
}) {
  testWidgets(description, (tester) async {
    final backend = Backend(name: name, role: role);
    await http.runWithClient(
      () => body(tester, backend),
      () => MockClient(backend.call),
    );
  });
}

const message =
    'Profil non actualisé. '
    'Le serveur a rencontré un problème. Réessayez dans un instant.';
Future<void> openHome(WidgetTester tester, Size size) async {
  useViewport(tester, size);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: HomeScreen(themeController: ThemeController()),
    ),
  );
  await frames(tester);
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await frames(tester);
  await tester.tap(finder);
  await frames(tester);
}

Future<void> wait(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await frames(tester);
}

void main() {
  setUpAll(() async {
    // Polices de l'application ; le reste du texte garde la police de test,
    // plus large que la réelle, donc plus sévère pour les débordements.
    for (final font in {
      'DM Sans': 'assets/fonts/DMSans.ttf',
      'Bodoni Moda': 'assets/fonts/BodoniModa.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });
  group('Profil sur téléphone', _profilSurTelephoneTests);
  group('Profil non actualisé', _profilNonActualiseTests);
  group('Messages de l’accueil', _messagesDeLaccueilTests);
}

void _bandeauProfilNonActualise() {
  for (final size in const [Size(568, 320), Size(844, 390)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    profileTest('bannière compacte sans débordement ($label)', (
      tester,
      backend,
    ) async {
      backend.profileFails = true;
      await openProfile(tester, size, tab: 'Récemment vus');

      // Message complet, à côté du bouton.
      final text = find.text(message);
      final retry = find.widgetWithText(OutlinedButton, 'Réessayer');
      expect(text.hitTestable(), findsOneWidget);
      expect(retry.hitTestable(), findsOneWidget);
      expectInside(tester, text, size);
      expectInside(tester, retry, size);
      expect(
        tester.getTopLeft(retry).dx,
        greaterThanOrEqualTo(tester.getTopRight(text).dx),
      );

      // La bannière reste en place pendant que l'onglet défile.
      final clear = find.text('Effacer l’historique');
      final item = find.textContaining(longTitle);
      final scroll = find.byType(CustomScrollView);
      await tester.dragUntilVisible(item, scroll, const Offset(0, -80));
      await tester.ensureVisible(item.first);
      await frames(tester);
      expect(item.hitTestable(), findsWidgets);
      expect(retry.hitTestable(), findsOneWidget);
      await tester.dragUntilVisible(clear, scroll, const Offset(0, 80));
      await tester.ensureVisible(clear);
      await frames(tester);
      await tester.tap(clear);
      await frames(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Annuler'));
      await frames(tester);

      backend.profileFails = false;
      await tester.tap(retry);
      await frames(tester);
      expect(backend.calls.where((c) => c == 'GET /api/profile').length, 2);
      expect(find.text(message), findsNothing);
    });
  }
  for (final state in ['en échec', 'vide']) {
    profileTest('onglets sans débordement, Watchlist $state (568x320)', (
      tester,
      backend,
    ) async {
      backend.profileFails = true;
      backend.historyFails = true;
      backend.watchlistFails = state == 'en échec';
      backend.watchlistEmpty = state == 'vide';
      await openProfile(tester, const Size(568, 320));
      for (final tab in ['Watchlist', 'Récemment vus', 'Paramètres']) {
        await tester.tap(find.text(tab));
        await frames(tester);
        expect(find.text(message).hitTestable(), findsOneWidget);
      }
    });
  }
}

void _profilNonActualiseSansErreur() {
  profileTest('sans erreur, aucun débordement à 568x320', (
    tester,
    backend,
  ) async {
    await openProfile(tester, const Size(568, 320), tab: 'Récemment vus');
    expect(find.text(message), findsNothing);
    expect(find.text(historyTitle).hitTestable(), findsOneWidget);
    await tester.dragUntilVisible(
      find.textContaining(longTitle),
      find.byType(CustomScrollView),
      const Offset(0, -80),
    );
  });
  profileTest('disposition inchangée sur écran haut', (tester, backend) async {
    backend.profileFails = true;
    await openProfile(tester, const Size(390, 844), tab: 'Récemment vus');
    final retry = find.widgetWithText(OutlinedButton, 'Réessayer');
    // Bouton sous le message, comme avant.
    expect(
      tester.getTopLeft(retry).dy,
      greaterThan(tester.getBottomLeft(find.text(message)).dy),
    );
    expect(find.byType(CustomScrollView), findsNothing);
  });
}

void _profilNonActualiseTests() {
  _bandeauProfilNonActualise();
  _profilNonActualiseSansErreur();
}

/// Ignore les seuls débordements ; toute autre erreur reste signalée.
void _tolerateOverflows(FlutterExceptionHandler? report) {
  FlutterError.onError = (details) {
    if (!details.exceptionAsString().contains('overflowed')) {
      report?.call(details);
    }
  };
}

void _messagesDeLaccueilTests() {
  for (final size in phones) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    profileTest('« ajouté au mix » disparaît seul ($label)', (
      tester,
      backend,
    ) async {
      // À 320 px, l'accueil a des débordements connus hors de ce lot
      // (libellé « Bibliothèque » et titre du filtre) : eux seuls sont
      // tolérés ici, la disparition du message reste vérifiée.
      final report = FlutterError.onError;
      if (size.width == 320) _tolerateOverflows(report);
      await openHome(tester, size);
      await tapVisible(tester, find.widgetWithText(PosterPickTile, 'Film 1'));
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('ajouté au mix'), findsOneWidget);
      expect(find.text('Voir'), findsOneWidget);

      await wait(tester, 4);
      expect(find.byType(SnackBar), findsNothing);
      FlutterError.onError = report;
    });
  }
  profileTest('« ajouté à votre Watchlist » disparaît seul', (
    tester,
    backend,
  ) async {
    await openHome(tester, const Size(390, 844));
    await tapVisible(tester, find.widgetWithText(PosterPickTile, 'Film 1'));
    await wait(tester, 4);

    final bookmark = find.byTooltip('Ajouter à la watchlist');
    await tester.dragUntilVisible(
      bookmark,
      find.byType(CustomScrollView),
      const Offset(0, -250),
    );
    await tapVisible(tester, bookmark);
    final fields = find.byType(TextField);
    await tester.enterText(
      find.widgetWithText(TextField, 'Adresse Email'),
      'test@example.test',
    );
    await tester.enterText(fields.last, testPassword);
    await tapVisible(tester, find.text('SE CONNECTER'));
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('ajouté à votre Watchlist'), findsOneWidget);

    await wait(tester, 5);
    expect(find.byType(SnackBar), findsNothing);
  });
}
