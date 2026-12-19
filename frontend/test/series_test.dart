import 'dart:convert';

import 'package:cinebook_frontend/models/movie.dart';
import 'package:cinebook_frontend/models/recommendation.dart';
import 'package:cinebook_frontend/models/user.dart';
import 'package:cinebook_frontend/screens/movie_detail_screen.dart';
import 'package:cinebook_frontend/screens/movie_library_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/admin/series_import_panel.dart';
import 'package:cinebook_frontend/widgets/library_movie_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Films et séries : filtre Tout / Films / Séries, cartes, fiche de série, import ADMIN.

Map<String, dynamic> title(int id, String name, {bool series = false}) => {
  'id': series ? 100000000 + id : id,
  'media_type': series ? 'tv' : 'movie',
  'tmdb_id': id,
  'title': name,
  'year': 2010,
  'vote_average': 8.0,
  'vote_count': 100,
  'pacing': 0.5,
  'genres': ['Drama'],
  'atmosphere_tags': ['dark'],
  'streaming_providers': [],
};

final catalogue = [
  title(1, 'Film Alpha'),
  title(2, 'Film Beta'),
  title(1396, 'Série Breaking', series: true),
];

http.Response json(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// Faux serveur qui respecte le paramètre media_type comme le vrai backend.
class FakeBackend {
  final calls = <Uri>[];

  http.Response handle(http.Request request) {
    calls.add(request.url);
    final path = request.url.path;
    final media = request.url.queryParameters['media_type'];
    final visible = catalogue
        .where((m) => media == null || media == 'all' || m['media_type'] == media)
        .toList();
    if (path.endsWith('/genres')) return json([{'name': 'Drama'}]);
    if (path.endsWith('/tags')) return json([{'name': 'dark'}]);
    if (path.endsWith('/movies/count')) {
      return json({'total': visible.length, 'filtered': visible.length});
    }
    if (path.endsWith('/movies')) return json(visible);
    if (path.endsWith('/recommend')) {
      return json({
        'reference_movie': catalogue.last,
        'reference_movies': [catalogue.last],
        'recommendations': [
          {
            ...catalogue.first,
            'score': 0.8,
            'base_similarity': 0.8,
            'discovery_factor': 1.0,
            'sub_scores': {'Ambiance': 0.8},
            'explanation': 'Une ambiance proche.',
          },
        ],
      });
    }
    final id = int.tryParse(path.split('/').last);
    final found = catalogue.firstWhere((m) => m['id'] == id);
    final isSeries = found['media_type'] == 'tv';
    return json({
      ...found,
      'overview': 'Synopsis de test.',
      'popularity': 10.0,
      'color_palette': null,
      if (isSeries) ...{
        'original_language': 'en',
        'number_of_seasons': 5,
        'number_of_episodes': 62,
        'status': 'Ended',
        'seasons': [
          {'season_number': 0, 'name': 'Specials', 'episode_count': 0},
          {
            'season_number': 1,
            'name': 'Season 1',
            'episode_count': 7,
            'air_date': '2008-01-20',
          },
          {
            'season_number': 2,
            'name': 'Season 2',
            'episode_count': 13,
            'air_date': '2009-03-08',
          },
        ],
      },
    });
  }
}

void viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> openLibrary(WidgetTester tester, Size size) async {
  viewport(tester, size);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: MovieLibraryScreen(
        apiService: ApiService(),
        authService: AuthService(),
        onOpenDetails: (_) {},
        onOpenHome: () {},
        onOpenWatchlist: () {},
      ),
    ),
  );
  await frames(tester);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });

  group('Modèles', () {
    test('un titre sans media_type (ancienne réponse) est un film', () {
      final brief = MovieBrief.fromJson({
        'id': 603,
        'title': 'The Matrix',
        'year': 1999,
        'vote_average': 8.2,
        'vote_count': 10,
      });
      expect(brief.isSeries, isFalse);
      expect(brief.mediaLabel, 'Film');
    });

    test('une série est reconnue et ses saisons sont lues', () {
      final detail = MovieDetail.fromJson({
        ...title(1396, 'Breaking', series: true),
        'popularity': 1.0,
        'number_of_seasons': 5,
        'number_of_episodes': 62,
        'status': 'Returning Series',
        'seasons': [
          {'season_number': 1, 'name': 'S1', 'episode_count': 7},
        ],
      });
      expect(detail.isSeries, isTrue);
      expect(detail.id, 100001396);
      expect(detail.statusLabel, 'En cours');
      expect(detail.seasons.single.episodeCount, 7);
    });

    test('une recommandation de série garde son type', () {
      final item = RecommendationItem.fromJson({
        ...title(1396, 'Breaking', series: true),
        'score': 0.7,
        'explanation': '',
      });
      expect(item.isSeries, isTrue);
      expect(item.toMovieBrief().isSeries, isTrue);
    });

    test('la progression d’un import est bornée entre 0 et 1', () {
      final job = SeriesImportJob.fromJson({
        'id': 1,
        'status': 'running',
        'target': 1000,
        'series_in_catalog': 1500,
      });
      expect(job.progress, 1.0);
      expect(job.isRunning, isTrue);
    });
  });

  group('Bibliothèque', () {
    testWidgets('Tout affiche films et séries, avec la pastille Série', (
      tester,
    ) async {
      final backend = FakeBackend();
      await http.runWithClient(() async {
        await openLibrary(tester, const Size(1280, 900));
        expect(find.byType(LibraryMovieCard), findsNWidgets(3));
        expect(find.byKey(const ValueKey('series-badge')), findsOneWidget);
        expect(find.text('3 titres'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => MockClient((r) async => backend.handle(r)));
    });

    testWidgets('le filtre Séries puis Films interroge l’API avec media_type', (
      tester,
    ) async {
      final backend = FakeBackend();
      await http.runWithClient(() async {
        await openLibrary(tester, const Size(1280, 900));

        await tester.tap(find.text('Séries'));
        await frames(tester);
        expect(find.byType(LibraryMovieCard), findsOneWidget);
        expect(find.text('Série Breaking'), findsOneWidget);
        expect(find.text('1 série'), findsOneWidget);
        expect(
          backend.calls.any(
            (u) =>
                u.path.endsWith('/movies') &&
                u.queryParameters['media_type'] == 'tv',
          ),
          isTrue,
        );

        await tester.tap(find.text('Films'));
        await frames(tester);
        expect(find.byType(LibraryMovieCard), findsNWidgets(2));
        expect(find.byKey(const ValueKey('series-badge')), findsNothing);
        expect(find.text('2 films'), findsOneWidget);

        await tester.tap(find.text('Tout'));
        await frames(tester);
        expect(find.byType(LibraryMovieCard), findsNWidgets(3));
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => MockClient((r) async => backend.handle(r)));
    });

    for (final size in const [Size(360, 640), Size(820, 1180), Size(1440, 900)]) {
      testWidgets('le sélecteur tient sans débordement (${size.width.toInt()}px)', (
        tester,
      ) async {
        final backend = FakeBackend();
        await http.runWithClient(() async {
          await openLibrary(tester, size);
          expect(find.byKey(const ValueKey('media-type-toggle')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }, () => MockClient((r) async => backend.handle(r)));
      });
    }

    testWidgets('une erreur serveur affiche le message et permet de réessayer', (
      tester,
    ) async {
      await http.runWithClient(() async {
        await openLibrary(tester, const Size(1280, 900));
        expect(find.text('Impossible de charger la bibliothèque.'), findsOneWidget);
        expect(find.text('Réessayer'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => MockClient((r) async => json({'detail': 'offline'}, 503)));
    });
  });

  group('Fiche série', () {
    Future<void> openDetail(WidgetTester tester, int id, Size size) async {
      viewport(tester, size);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: MovieDetailScreen(
            movieId: id,
            apiService: ApiService(),
            authService: AuthService(),
            onAddToMix: (_) {},
            onOpenDetails: (_) {},
            onOpenLibrary: () {},
            onOpenWatchlist: () {},
          ),
        ),
      );
      await frames(tester);
    }

    testWidgets('affiche saisons, épisodes et statut (bureau et mobile)', (
      tester,
    ) async {
      final backend = FakeBackend();
      for (final size in const [Size(1280, 900), Size(360, 740)]) {
        await http.runWithClient(() async {
          await openDetail(tester, 100001396, size);
          expect(find.byKey(const ValueKey('series-label')), findsOneWidget);
          expect(find.text('5 saisons · 62 épisodes'), findsOneWidget);
          expect(find.text('Terminée'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('seasons-section')),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          expect(find.text('Saison 1'), findsOneWidget);
          expect(find.text('7 épisodes · 2008'), findsOneWidget);
          expect(find.text('Saison 2'), findsOneWidget);
          // La saison 0 vide n'est pas listée.
          expect(find.text('Épisodes spéciaux'), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }, () => MockClient((r) async => backend.handle(r)));
      }
    });

    testWidgets('une fiche de film n’affiche ni saisons ni mention Série', (
      tester,
    ) async {
      final backend = FakeBackend();
      await http.runWithClient(() async {
        await openDetail(tester, 1, const Size(1280, 900));
        expect(find.byKey(const ValueKey('series-label')), findsNothing);
        expect(find.byKey(const ValueKey('seasons-section')), findsNothing);
        expect(find.text('Synopsis de test.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => MockClient((r) async => backend.handle(r)));
    });
  });

  group('Import ADMIN des séries', () {
    SeriesImportJob job(String status, int inCatalog, {String? message}) =>
        SeriesImportJob(
          id: 1,
          status: status,
          target: 1000,
          candidates: inCatalog,
          imported: inCatalog,
          skipped: 0,
          failed: 0,
          seriesInCatalog: inCatalog,
          message: message,
        );

    Future<void> mount(
      WidgetTester tester, {
      required Future<SeriesImportJob?> Function() loadLatest,
      required Future<SeriesImportJob> Function(int) start,
      VoidCallback? onFinished,
      Size size = const Size(900, 700),
    }) async {
      viewport(tester, size);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: SeriesImportPanel(
                loadLatest: loadLatest,
                start: start,
                onFinished: onFinished,
                pollEvery: const Duration(milliseconds: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    ElevatedButton button(WidgetTester tester) => tester.widget<ElevatedButton>(
      find.byKey(const ValueKey('series-import-button')),
    );

    testWidgets('sans import : propose de lancer, puis suit la progression', (
      tester,
    ) async {
      var current = 0;
      SeriesImportJob? latest;
      var finished = 0;
      await mount(
        tester,
        loadLatest: () async => latest,
        start: (target) async {
          expect(target, 1000);
          current = 300;
          return latest = job('running', current);
        },
        onFinished: () => finished++,
      );
      expect(find.text('Importer 1000 séries'), findsOneWidget);
      expect(button(tester).onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('series-import-button')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Import en cours…'), findsOneWidget);
      expect(find.text('300 / 1000 séries'), findsOneWidget);
      expect(button(tester).onPressed, isNull); // pas de second lancement

      latest = job('completed', 1000, message: 'Terminé');
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.text('Import terminé'), findsOneWidget);
      expect(find.text('1000 / 1000 séries'), findsOneWidget);
      expect(finished, 1);
      expect(find.text('Relancer la vérification'), findsOneWidget);
    });

    testWidgets('un import interrompu propose de reprendre', (tester) async {
      await mount(
        tester,
        loadLatest: () async => job('interrupted', 412),
        start: (_) async => job('running', 412),
      );
      expect(find.text('Import interrompu'), findsOneWidget);
      expect(find.text('Reprendre l’import'), findsOneWidget);
    });

    testWidgets('une erreur de lancement est affichée', (tester) async {
      await mount(
        tester,
        loadLatest: () async => null,
        start: (_) async => throw Exception('refusé'),
      );
      await tester.tap(find.byKey(const ValueKey('series-import-button')));
      await tester.pump();
      await tester.pump();
      expect(find.byType(Text), findsWidgets);
      expect(button(tester).onPressed, isNotNull); // on peut réessayer
    });

    testWidgets('mobile : pas de débordement', (tester) async {
      await mount(
        tester,
        loadLatest: () async => job('failed', 12, message: 'TMDb ne répond plus.'),
        start: (_) async => job('running', 12),
        size: const Size(320, 568),
      );
      expect(find.text('TMDb ne répond plus.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
