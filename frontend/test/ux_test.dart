import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cinebook_frontend/widgets/poster_pick_tile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cinebook_frontend/main.dart';
import 'package:cinebook_frontend/services/theme_controller.dart';
import 'package:cinebook_frontend/widgets/auth_dialog.dart';
import 'package:cinebook_frontend/widgets/reference_card.dart';
import 'package:cinebook_frontend/widgets/recommendation_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_credentials.dart';

part 'ux/weights_flows.dart';

part 'ux/mock_backend.dart';
part 'ux/account_flows.dart';
part 'ux/settings_flows.dart';

final movies = [
  {
    'id': 1,
    'title': 'Premier film',
    'year': 2020,
    'vote_average': 8.0,
    'vote_count': 100,
    'pacing': 0.5,
    'genres': ['Drama'],
    'atmosphere_tags': [],
  },
  {
    'id': 2,
    'title': 'Deuxième film',
    'year': 2021,
    'vote_average': 7.0,
    'vote_count': 100,
    'pacing': 0.5,
    'genres': ['Action'],
    'atmosphere_tags': [],
  },
];

http.Response jsonResponse(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

List<Map<String, Object>> get _discoverable => [
  {...movies.first, 'id': 3, 'title': 'Film découvert'},
  ...movies,
];

List<Map<String, Object>> _filterMovies(http.Request request) {
  final genre = request.url.queryParameters['genre'];
  final query = request.url.queryParameters['query']?.toLowerCase() ?? '';
  return movies
      .where((m) => genre == null || (m['genres'] as List).contains(genre))
      .where((m) => (m['title'] as String).toLowerCase().contains(query))
      .toList();
}

final String _uxToken = sessionToken;

void viewport(WidgetTester tester, double width, [double height = 900]) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> tapVisible(WidgetTester tester, Finder target) async {
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.3);
  await frames(tester);
  await tester.tap(target);
  await frames(tester);
}

const zeroWeightsMessage =
    'Active au moins un critère de pondération pour obtenir des recommandations.';

/// Ouvre les réglages puis met à zéro les cinq critères (pas la découverte).
Future<void> openSettingsAndZeroWeights(WidgetTester tester) async {
  await tapVisible(tester, find.text('Affiner ma sélection (facultatif)'));
  expect(find.byType(Slider), findsNWidgets(6));
  for (var i = 0; i < 5; i++) {
    tester.widget<Slider>(find.byType(Slider).at(i)).onChanged!(0);
    await tester.pump();
  }
  await frames(tester);
}

/// Lance l'application et choisit « Premier film » comme référence.
Future<void> openWithFirstFilm(WidgetTester tester) async {
  await tester.pumpWidget(const CineBookApp());
  await frames(tester);
  await tapVisible(tester, find.widgetWithText(PosterPickTile, 'Premier film'));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });
  _messagesDeValidation();
  _mobileKeyboardSubmitsSearchAnd();
  _savingRequiresLoginAndThe();
  _anOldSearchCannotReopen();
  _mixGenresStreamingOptionalSettings();
  _clearingASelectionInvalidatesAn();
  _allWeightsAtZeroClear();
  _allWeightsAtZeroInvalidate();
  _aBusinessMessage();
  _loginIsOptionalKeepsThe();
}

void _guestDiscoveryStickySearchAnd(double width) {
  testWidgets(
    'Guest discovery, sticky search and optional settings at $width',
    (tester) async {
      viewport(tester, width);
      final requests = <http.Request>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(const CineBookApp());
          await frames(tester);
          expect(find.text('DÉCOUVRIR SANS COMPTE'), findsOneWidget);
          expect(
            find.textContaining('TON CINÉMA.', findRichText: true),
            findsNothing,
          );
          expect(find.byType(AuthDialog), findsNothing);
          expect(find.byType(ReferenceCard), findsNothing);
          expect(
            requests.where((r) => r.url.path.endsWith('/recommend')),
            isEmpty,
          );
          final cta = tester.widget<ElevatedButton>(
            find.ancestor(
              of: find.text('CHOISIS UN FILM POUR COMMENCER'),
              matching: find.byWidgetPredicate(
                (widget) => widget is ElevatedButton,
              ),
            ),
          );
          expect(cta.onPressed, isNull);
          expect(find.byType(Slider), findsNothing);
          final searchY = tester.getTopLeft(find.byType(TextField)).dy;
          await tapVisible(
            tester,
            find.widgetWithText(PosterPickTile, 'Premier film'),
          );
          expect(find.byType(AuthDialog), findsNothing);
          expect(
            requests.where((r) => r.url.path.endsWith('/recommend')).length,
            1,
          );
          await tapVisible(tester, find.text('VOIR MA SÉLECTION'));
          expect(tester.getTopLeft(find.byType(TextField)).dy, searchY);
          expect(find.byType(RecommendationCard), findsOneWidget);
          expect(find.text('Film découvert').hitTestable(), findsOneWidget);
          await tester.tap(
            width < 600 ? find.byTooltip('Watchlist') : find.text('Watchlist'),
          );
          await frames(tester);
          expect(find.text('Garde tes films pour plus tard'), findsOneWidget);
          expect(find.byType(AuthDialog), findsNothing);
          await tester.tap(find.text('Continuer sans compte'));
          await frames(tester);
          expect(requests.where((r) => r.url.path.contains('/auth/')), isEmpty);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient((request) async {
          requests.add(request);
          return respond(request);
        }),
      );
    },
  );
}

void _widthGuestDiscoveryStickySearch(double width) {
  _guestDiscoveryStickySearchAnd(width);
}

void _messagesDeValidation() {
  for (final width in [360.0, 390.0, 768.0, 960.0, 1440.0]) {
    _widthGuestDiscoveryStickySearch(width);
  }
  testWidgets(
    'Header search shows empty and failure states and supports keyboard selection',
    (tester) async {
      viewport(tester, 390);
      await http.runWithClient(() async {
        await tester.pumpWidget(const CineBookApp());
        await frames(tester);
        final field = find.byType(TextField);
        await tester.enterText(field, 'absent');
        await frames(tester);
        expect(
          find.text('Aucun film trouvé. Essaie un autre titre.'),
          findsOneWidget,
        );
        await tester.enterText(field, 'erreur');
        await frames(tester);
        expect(find.text('Réessayer la recherche'), findsOneWidget);
        await tester.enterText(field, 'film');
        await frames(tester);
        expect(
          find.textContaining('Ajouter comme référence'),
          findsNWidgets(2),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await frames(tester);
        expect(find.textContaining('Ajouter comme référence'), findsNothing);
        expect(find.byType(ReferenceCard), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(find.byType(AuthDialog), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => MockClient((r) async => respond(r)));
    },
  );
}

void _mobileKeyboardSubmitsSearchAnd() {
  testWidgets(
    'Mobile keyboard submits search and recommendation errors can be retried',
    (tester) async {
      viewport(tester, 360, 800);
      var failRecommendation = true;
      await http.runWithClient(
        () async {
          await tester.pumpWidget(const CineBookApp());
          await frames(tester);
          tester.view.viewInsets = const FakeViewPadding(bottom: 350);
          addTearDown(tester.view.resetViewInsets);
          await tester.enterText(find.byType(TextField), 'film');
          await frames(tester);
          expect(
            find.textContaining('Ajouter comme référence'),
            findsNWidgets(2),
          );
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await frames(tester);
          tester.view.resetViewInsets();
          await frames(tester);
          expect(find.byType(ReferenceCard), findsOneWidget);
          expect(find.text('RÉESSAYER'), findsOneWidget);
          failRecommendation = false;
          await tapVisible(tester, find.text('RÉESSAYER'));
          await frames(tester);
          expect(find.byType(RecommendationCard), findsOneWidget);
          expect(find.byType(AuthDialog), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient(
          (r) async => r.url.path.endsWith('/recommend') && failRecommendation
              ? jsonResponse({'detail': 'offline'}, 503)
              : respond(r),
        ),
      );
    },
  );
}

void _anOldSearchCannotReopen() {
  testWidgets('An old search cannot reopen suggestions after clear', (
    tester,
  ) async {
    viewport(tester, 1440);
    final delayed = Completer<http.Response>();
    await http.runWithClient(
      () async {
        await tester.pumpWidget(const CineBookApp());
        await frames(tester);
        await tester.enterText(find.byType(TextField), 'lent');
        await frames(tester);
        await tester.tap(find.byTooltip('Effacer la recherche'));
        await frames(tester);
        delayed.complete(jsonResponse(movies));
        await frames(tester);
        expect(find.textContaining('Ajouter comme référence'), findsNothing);
        expect(find.text('Recherche en cours…'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient(
        (r) => r.url.queryParameters['query'] == 'lent'
            ? delayed.future
            : Future.value(respond(r)),
      ),
    );
  });
}

void _loginIsOptionalKeepsThe() {
  testWidgets(
    'Login is optional, keeps the selection and reveals the personal hero',
    (tester) async {
      viewport(tester, 360, 800);
      await http.runWithClient(() async {
        await openWithFirstFilm(tester);
        await tester.tap(find.byTooltip('Connexion (facultative)'));
        await frames(tester);
        expect(find.text('Continuer sans compte'), findsOneWidget);
        await tester.tap(find.text('Continuer sans compte'));
        await frames(tester);
        expect(find.byType(ReferenceCard), findsOneWidget);
        await tester.tap(find.byTooltip('Connexion (facultative)'));
        await frames(tester);
        await tester.enterText(
          find.widgetWithText(TextField, 'Adresse Email'),
          'ux@example.test',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Mot de passe (8 caractères min)'),
          testPassword,
        );
        await tapVisible(tester, find.text('SE CONNECTER'));
        expect(find.byType(AuthDialog), findsNothing);
        expect(
          find.textContaining('TON CINÉMA.', findRichText: true),
          findsOneWidget,
        );
        expect(find.text('DÉCOUVRIR SANS COMPTE'), findsNothing);
        expect(find.byType(ReferenceCard), findsOneWidget);
        await tester.tap(find.byTooltip('Watchlist (0)'));
        await frames(tester);
        expect(find.text('Votre Watchlist est vide'), findsOneWidget);
        await tester.tap(find.text('Se déconnecter'));
        await frames(tester);
        expect(find.text('DÉCOUVRIR SANS COMPTE'), findsOneWidget);
        expect(find.byType(ReferenceCard), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => MockClient((r) async => respond(r)));
    },
  );
}
