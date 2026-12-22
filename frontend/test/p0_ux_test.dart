import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cinebook_frontend/main.dart';
import 'package:cinebook_frontend/models/movie.dart';
import 'package:cinebook_frontend/widgets/recommendation_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object> _film(int id, String title) => {
  'id': id,
  'title': title,
  'year': 2020,
  'vote_average': 8.0,
  'vote_count': 100,
  'pacing': 0.5,
  'genres': ['Drama'],
  'atmosphere_tags': ['dark'],
  'streaming_providers': [],
};

final _films = [_film(1, 'Alpha'), _film(2, 'Beta'), _film(3, 'Gamma')];

http.Response _json(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// Faux serveur. [libraryCount] : réponse du compteur « tous titres »
/// (celui de la bibliothèque, sans media_type) ; null = réponse immédiate.
class _Backend {
  Future<http.Response> Function()? libraryCount;

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path.endsWith('/genres')) return _json([{'name': 'Drama'}]);
    if (path.endsWith('/tags')) return _json([{'name': 'dark'}]);
    if (path.endsWith('/movies/count')) {
      if (!request.url.queryParameters.containsKey('media_type') &&
          libraryCount != null) {
        return libraryCount!();
      }
      return _json({'total': 3, 'filtered': 3});
    }
    if (path.endsWith('/movies')) {
      final query = request.url.queryParameters['query']?.toLowerCase() ?? '';
      return _json(
        _films
            .where((m) => (m['title'] as String).toLowerCase().contains(query))
            .toList(),
      );
    }
    if (path.endsWith('/recommend')) {
      final ids = ((jsonDecode(request.body) as Map)['movie_ids'] as List);
      final refs = _films.where((m) => ids.contains(m['id'])).toList();
      final recs = _films
          .where((m) => !ids.contains(m['id']))
          .map(
            (m) => {
              ...m,
              'score': 0.8,
              'base_similarity': 0.8,
              'discovery_factor': 1.1,
              'sub_scores': {'Ambiance': 0.8},
              'explanation': 'Ambiance proche.',
            },
          )
          .toList();
      return _json({
        'reference_movie': refs.first,
        'reference_movies': refs,
        'recommendations': recs,
      });
    }
    throw StateError('Unexpected request: ${request.method} ${request.url}');
  }
}

void _viewport(WidgetTester tester, double width, double height) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _run(
  WidgetTester tester,
  _Backend backend,
  Future<void> Function() body,
) async {
  await http.runWithClient(() async {
    await tester.pumpWidget(const CineBookApp());
    await _settle(tester);
    await body();
    await tester.pumpWidget(const SizedBox.shrink());
  }, () => MockClient(backend.handle));
}

Future<void> _openLibrary(WidgetTester tester) async {
  await tester.tap(find.text('3 FILMS · BIBLIOTHÈQUE'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

// Le champ ouvert dans l'en-tête de l'étape 1 (pas celui du haut de page).
final inlineField = find.descendant(
  of: find
      .ancestor(
        of: find.text('Choisis un film que tu aimes'),
        matching: find.byType(LayoutBuilder),
      )
      .first,
  matching: find.byType(TextField),
);

void _catalogCounterTests() {
  group('P0.3 compteur du catalogue', () {
    testWidgets('chargement affiché sans nombre provisoire, puis vrai total', (
      tester,
    ) async {
      _viewport(tester, 1440, 1000);
      final pending = Completer<http.Response>();
      final backend = _Backend()..libraryCount = () => pending.future;
      await _run(tester, backend, () async {
        await _openLibrary(tester);
        expect(find.text('Chargement du catalogue…'), findsOneWidget);
        expect(find.textContaining('titres'), findsNothing);
        pending.complete(_json({'total': 1984, 'filtered': 1984}));
        await _settle(tester);
        expect(find.text('1984 titres'), findsOneWidget);
        expect(find.text('Chargement du catalogue…'), findsNothing);
      });
    });

    testWidgets('erreur serveur : message clair, aucun faux nombre', (
      tester,
    ) async {
      _viewport(tester, 1440, 1000);
      final backend = _Backend()
        ..libraryCount = () async => _json({'detail': 'down'}, 503);
      await _run(tester, backend, () async {
        await _openLibrary(tester);
        await _settle(tester);
        expect(find.text('Catalogue indisponible'), findsOneWidget);
        expect(find.textContaining('titres'), findsNothing);
      });
    });

    testWidgets('réponse invalide : traitée comme une erreur', (tester) async {
      _viewport(tester, 1440, 1000);
      final backend = _Backend()
        ..libraryCount = () async => _json({'total': 'abc'});
      await _run(tester, backend, () async {
        await _openLibrary(tester);
        await _settle(tester);
        expect(find.text('Catalogue indisponible'), findsOneWidget);
        expect(find.text('0 titre'), findsNothing);
      });
    });

    test('MovieCatalogueCount refuse un JSON incomplet ou négatif', () {
      expect(
        () => MovieCatalogueCount.fromJson({'total': 5}),
        throwsFormatException,
      );
      expect(
        () => MovieCatalogueCount.fromJson({'total': -1, 'filtered': 0}),
        throwsFormatException,
      );
      final ok = MovieCatalogueCount.fromJson({'total': 7, 'filtered': 2});
      expect(ok.total, 7);
      expect(ok.filtered, 2);
    });
  });
}

void _inlineSearchTests() {
  group('P0.2 loupe et recherche inline', () {
    final loupe = find.byTooltip('Rechercher un autre film');
    // Le champ ouvert à côté du titre est le seul à avoir `autofocus`.

    testWidgets('ouvre un champ à côté du titre, sans popup, et le ferme', (
      tester,
    ) async {
      _viewport(tester, 1440, 1000);
      await _run(tester, _Backend(), () async {
        expect(find.byType(TextField), findsOneWidget);
        await tester.tap(loupe);
        await _settle(tester);
        expect(find.byType(TextField), findsNWidgets(2));
        expect(find.byType(Dialog), findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byTooltip('Fermer la recherche'), findsOneWidget);
        // Champ à droite du titre, sur la même ligne.
        final title = tester.getRect(find.text('Choisis un film que tu aimes'));
        final field = tester.getRect(inlineField);
        expect(field.left, greaterThan(title.left));
        expect((field.center.dy - title.center.dy).abs(), lessThan(40));

        await tester.tap(find.byTooltip('Fermer la recherche'));
        await _settle(tester);
        expect(find.byType(TextField), findsOneWidget);
      });
    });

    testWidgets('Échap ferme le champ ; choisir un film lance la recherche', (
      tester,
    ) async {
      _viewport(tester, 1440, 1000);
      await _run(tester, _Backend(), () async {
        await tester.tap(loupe);
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);
        expect(find.byType(TextField), findsOneWidget);

        await tester.tap(loupe);
        await _settle(tester);
        await tester.enterText(inlineField, 'Beta');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        await tester.tap(find.text('2020 · Ajouter comme référence'));
        await _settle(tester);
        expect(find.byType(TextField), findsOneWidget);
        expect(find.byType(RecommendationCard), findsWidgets);
      });
    });

    testWidgets('mobile : le champ passe sous le titre sans débordement', (
      tester,
    ) async {
      _viewport(tester, 360, 740);
      await _run(tester, _Backend(), () async {
        await tester.ensureVisible(loupe);
        await tester.pump();
        await tester.tap(loupe);
        await _settle(tester);
        final title = tester.getRect(find.text('Choisis un film que tu aimes'));
        final field = tester.getRect(inlineField);
        expect(field.top, greaterThan(title.bottom - 1));
        expect(field.right, lessThanOrEqualTo(360));
        expect(tester.takeException(), isNull);
      });
    });
  });
}

void _scrollToRecommendationsTests() {
  group('P0.1 défilement vers les recommandations', () {
    testWidgets('mobile : la recherche du haut amène aux recommandations', (
      tester,
    ) async {
      _viewport(tester, 390, 800);
      await _run(tester, _Backend(), () async {
        await tester.enterText(find.byType(TextField).first, 'Beta');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        await tester.tap(find.text('2020 · Ajouter comme référence'));
        await _settle(tester);
        await _settle(tester);
        final heading = find.textContaining('Top 2 Recommandations');
        expect(heading, findsOneWidget);
        final top = tester.getTopLeft(heading).dy;
        // Visible dans l'écran, sous la barre du haut et le filtre épinglé.
        expect(top, greaterThan(100));
        expect(top, lessThan(500));
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('desktop : la page descend jusqu\'aux recommandations', (
      tester,
    ) async {
      _viewport(tester, 1440, 900);
      await _run(tester, _Backend(), () async {
        await tester.enterText(find.byType(TextField).first, 'Beta');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        await tester.tap(find.text('2020 · Ajouter comme référence'));
        await _settle(tester);
        await _settle(tester);
        final heading = find.textContaining('Top 2 Recommandations');
        expect(heading, findsOneWidget);
        final top = tester.getTopLeft(heading).dy;
        expect(top, greaterThan(0));
        expect(top, lessThan(500));
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('ajouter depuis une carte de recommandation ne fait pas défiler', (
      tester,
    ) async {
      _viewport(tester, 390, 800);
      await _run(tester, _Backend(), () async {
        await tester.enterText(find.byType(TextField).first, 'Beta');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        await tester.tap(find.text('2020 · Ajouter comme référence'));
        await _settle(tester);
        await _settle(tester);
        expect(find.textContaining('Top 2 Recommandations'), findsOneWidget);

        final page = find
            .byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical)
            .first;
        double offset() => tester.state<ScrollableState>(page).position.pixels;
        final before = offset();

        // Même action que le clic sur le bouton d'une carte (elle peut être hors écran).
        final button = find.widgetWithText(OutlinedButton, 'Ajouter au mix');
        expect(button, findsWidgets);
        tester.widget<OutlinedButton>(button.first).onPressed!();
        await _settle(tester);
        await _settle(tester);

        expect(
          (offset() - before).abs(),
          lessThan(2),
          reason: 'aucun saut de page lors d\'un ajout depuis une carte',
        );
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('changer de sélection pendant le chargement : un seul défilement', (
      tester,
    ) async {
      _viewport(tester, 390, 800);
      await _run(tester, _Backend(), () async {
        for (final name in ['Beta', 'Gamma']) {
          await tester.enterText(find.byType(TextField).first, name);
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump();
          await tester.tap(find.text('2020 · Ajouter comme référence'));
          await tester.pump();
        }
        await _settle(tester);
        await _settle(tester);
        expect(find.textContaining('Recommandations'), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    });
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });

  _catalogCounterTests();

  _inlineSearchTests();

  _scrollToRecommendationsTests();
}
