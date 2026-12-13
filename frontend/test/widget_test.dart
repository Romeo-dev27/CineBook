import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cinebook_frontend/main.dart';
import 'package:cinebook_frontend/models/movie.dart';
import 'package:cinebook_frontend/models/recommendation.dart';
import 'package:cinebook_frontend/services/theme_controller.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });
  for (final width in [1440.0, 960.0]) {
    _widthDesktopAtScrollsThe(width);
  }
  testWidgets('Mobile keeps its single lazy page scroll', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await http.runWithClient(
      () async {
        await tester.pumpWidget(const CineBookApp());
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(CustomScrollView), findsOneWidget);
        await tester.ensureVisible(
          find.text('Affiner ma sélection (facultatif)'),
        );
        await tester.pump();
        await tester.tap(find.text('Affiner ma sélection (facultatif)'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final scrollable = find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        );
        expect(scrollable, findsOneWidget);
        await tester.dragFrom(const Offset(190, 730), const Offset(0, -600));
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          tester.state<ScrollableState>(scrollable).position.pixels,
          greaterThan(400),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient((request) async {
        if (request.url.path.endsWith('/movies/count')) {
          return http.Response('{"total":0,"filtered":0}', 200);
        }
        return http.Response('[]', 200);
      }),
    );
  });
  group('Models & Calculations Tests', _modelsCalculationsTestsTests);
  group('Theme and responsive identity', _themeAndResponsiveIdentityTests);
}

void _desktopAtScrollsTheHero(double width) {
  testWidgets('Desktop at $width scrolls the hero and both columns together', (
    tester,
  ) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await http.runWithClient(
      () async {
        await tester.pumpWidget(const CineBookApp());
        await tester.pump(const Duration(milliseconds: 300));

        final scrollable = find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        );
        expect(scrollable, findsOneWidget);
        await tester.ensureVisible(
          find.text('Affiner ma sélection (facultatif)'),
        );
        await tester.pump();
        await tester.tap(find.text('Affiner ma sélection (facultatif)'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        tester.state<ScrollableState>(scrollable).position.jumpTo(0);
        await tester.pump();
        final hero = find.text('DÉCOUVRIR SANS COMPTE');
        final controls = find.text('Choisis un film que tu aimes');
        final results = find.text('Tes découvertes apparaîtront ici');
        final heroBefore = tester.getTopLeft(hero).dy;
        final controlsBefore = tester.getTopLeft(controls).dy;
        final resultsBefore = tester.getTopLeft(results).dy;

        await tester.dragFrom(const Offset(200, 820), const Offset(0, -650));
        await tester.pump(const Duration(milliseconds: 400));

        final scrollDistance = heroBefore - tester.getTopLeft(hero).dy;
        expect(tester.getTopLeft(hero).dy, lessThan(0));
        expect(
          controlsBefore - tester.getTopLeft(controls).dy,
          closeTo(scrollDistance, 1),
        );
        expect(
          resultsBefore - tester.getTopLeft(results).dy,
          closeTo(scrollDistance, 1),
        );

        final position = tester.state<ScrollableState>(scrollable).position;
        final offsetBefore = position.pixels;
        await tester.dragFrom(Offset(width - 100, 600), const Offset(0, 350));
        await tester.pump(const Duration(milliseconds: 400));
        expect(position.pixels, lessThan(offsetBefore));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient((request) async {
        if (request.url.path.endsWith('/movies/count')) {
          return http.Response('{"total":0,"filtered":0}', 200);
        }
        return http.Response('[]', 200);
      }),
    );
  });
}

void _widthDesktopAtScrollsThe(double width) {
  _desktopAtScrollsTheHero(width);
}

void _modelsCalculationsTestsMoviebriefFromjson() {
  test('MovieBrief.fromJson parses TMDb fields correctly', () {
    final json = {
      'id': 335984,
      'title': 'Blade Runner 2049',
      'year': 2017,
      'poster_path': '/gajva2L0rPYkEWjzgFlBXCAVBE5.jpg',
      'backdrop_path': '/sAtoMqDVhNDQBc3QJL3RF6hlxGq.jpg',
      'vote_average': 7.6,
      'vote_count': 13000,
      'pacing': 0.65,
      'genres': ['Science Fiction', 'Drama'],
      'atmosphere_tags': ['cyberpunk', 'melancholic', 'cold'],
    };

    final movie = MovieBrief.fromJson(json);

    expect(movie.id, 335984);
    expect(movie.title, 'Blade Runner 2049');
    expect(movie.year, 2017);
    expect(movie.voteAverage, 7.6);
    expect(movie.genres.length, 2);
    expect(movie.atmosphereTags.length, 3);
    expect(movie.posterUrl, contains('https://image.tmdb.org/t/p/w500/'));
  });
  test('RecommendationWeights presets have expected values', () {
    const eq = RecommendationWeights.equilibre;
    expect(eq.atmosphere, 1.5);
    expect(eq.visual, 1.2);
    expect(eq.genre, 1.0);

    const atmo = RecommendationWeights.ambiancePure;
    expect(atmo.atmosphere, 2.5);

    final json = eq.toJson();
    expect(json['atmosphere'], 1.5);
    expect(json['visual'], 1.2);
  });
}

void _modelsCalculationsTestsRecommendationitemFromjson() {
  test('RecommendationItem.fromJson parses scores and explanation', () {
    final json = {
      'id': 603,
      'title': 'The Matrix',
      'year': 1999,
      'poster_path': '/f89U3ADr1oiB1s9GkdPOEpXUk5H.jpg',
      'vote_average': 8.2,
      'vote_count': 24000,
      'genres': ['Action', 'Science Fiction'],
      'atmosphere_tags': ['dark', 'kinetic'],
      'pacing': 0.75,
      'score': 0.885,
      'base_similarity': 0.87,
      'discovery_factor': 1.02,
      'sub_scores': {'Ambiance': 0.90, 'Esthétique Visuelle': 0.85},
      'explanation': 'Ambiance très proche (90%) • Tags partagés : dark',
    };

    final item = RecommendationItem.fromJson(json);

    expect(item.id, 603);
    expect(item.score, 0.885);
    expect(item.subScores['Ambiance'], 0.90);
    expect(item.explanation, contains('Ambiance très proche'));

    // Test conversion vers MovieBrief pour "Add to list"
    final brief = item.toMovieBrief();
    expect(brief.id, 603);
    expect(brief.title, 'The Matrix');
    expect(brief.genres, ['Action', 'Science Fiction']);
    expect(brief.atmosphereTags, ['dark', 'kinetic']);
  });
}

void _modelsCalculationsTestsRecommendresponseFromjson() {
  test('RecommendResponse.fromJson parses multi-seeds reference_movies', () {
    final json = {
      'reference_movie': {
        'id': 335984,
        'title': 'Blade Runner 2049',
        'year': 2017,
        'vote_average': 7.6,
        'vote_count': 13000,
        'pacing': 0.65,
        'genres': ['Science Fiction'],
        'atmosphere_tags': ['cyberpunk'],
      },
      'reference_movies': [
        {
          'id': 335984,
          'title': 'Blade Runner 2049',
          'year': 2017,
          'vote_average': 7.6,
          'vote_count': 13000,
          'pacing': 0.65,
          'genres': ['Science Fiction'],
          'atmosphere_tags': ['cyberpunk'],
        },
        {
          'id': 603,
          'title': 'The Matrix',
          'year': 1999,
          'vote_average': 8.2,
          'vote_count': 24000,
          'pacing': 0.75,
          'genres': ['Action', 'Science Fiction'],
          'atmosphere_tags': ['cyberpunk', 'dark'],
        },
      ],
      'recommendations': [
        {
          'id': 76341,
          'title': 'Mad Max: Fury Road',
          'year': 2015,
          'vote_average': 7.6,
          'vote_count': 21000,
          'genres': ['Action', 'Adventure'],
          'atmosphere_tags': ['kinetic', 'dystopian'],
          'pacing': 0.95,
          'score': 0.81,
          'base_similarity': 0.80,
          'discovery_factor': 1.0,
          'sub_scores': {'Rythme': 0.85},
          'explanation': 'Vibe mixte (2 films) • Rythme très proche (85%)',
        },
      ],
    };

    final response = RecommendResponse.fromJson(json);
    expect(response.referenceMovies.length, 2);
    expect(response.referenceMovie.id, 335984);
    expect(response.referenceMovies[1].id, 603);
    expect(response.recommendations.length, 1);
    expect(response.recommendations.first.title, 'Mad Max: Fury Road');
  });
}

void _modelsCalculationsTestsWatchproviderFromjson() {
  test('WatchProvider.fromJson and streamingProviders parsing', () {
    final json = {
      'id': 8,
      'name': 'Netflix',
      'logo_path': '/rK1KljqmbvO9HQa1PBFLILWah72.png',
    };
    final provider = WatchProvider.fromJson(json);
    expect(provider.id, 8);
    expect(provider.name, 'Netflix');
    expect(provider.logoUrl, contains('https://image.tmdb.org/t/p/w92/'));

    final movieJson = {
      'id': 157336,
      'title': 'Interstellar',
      'year': 2014,
      'vote_average': 8.4,
      'vote_count': 34000,
      'pacing': 0.6,
      'genres': ['Adventure', 'Drama', 'Science Fiction'],
      'atmosphere_tags': ['epic', 'melancholic'],
      'streaming_providers': [json],
    };
    final movie = MovieBrief.fromJson(movieJson);
    expect(movie.streamingProviders.length, 1);
    expect(movie.streamingProviders.first.name, 'Netflix');
  });
}

void _modelsCalculationsTestsTests() {
  _modelsCalculationsTestsMoviebriefFromjson();
  _modelsCalculationsTestsRecommendationitemFromjson();
  _modelsCalculationsTestsRecommendresponseFromjson();
  _modelsCalculationsTestsWatchproviderFromjson();
}

void _themeAndResponsiveIdentityThemecontroller() {
  test('ThemeController restores and persists the selected mode', () async {
    SharedPreferences.setMockInitialValues({
      ThemeController.preferenceKey: 'light',
    });
    SharedPreferences.resetStatic();
    final preferences = await SharedPreferences.getInstance();
    final controller = ThemeController(preferences: preferences);
    await controller.load();
    expect(controller.themeMode, ThemeMode.light);

    await controller.setThemeMode(ThemeMode.dark);
    expect(controller.themeMode, ThemeMode.dark);
    expect(preferences.getString(ThemeController.preferenceKey), 'dark');

    final restored = ThemeController(preferences: preferences);
    await restored.load();
    expect(restored.themeMode, ThemeMode.dark);
    controller.dispose();
    restored.dispose();
  });
}

void _themeAndResponsiveIdentityLight() {
  for (final width in [360.0, 390.0, 768.0, 960.0, 1440.0]) {
    testWidgets('Light and dark themes stay readable at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        ThemeController.preferenceKey: 'light',
      });
      SharedPreferences.resetStatic();

      await http.runWithClient(
        () async {
          await tester.pumpWidget(const CineBookApp());
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump();

          var app = tester.widget<MaterialApp>(find.byType(MaterialApp));
          expect(app.themeMode, ThemeMode.light);
          var theme = Theme.of(tester.element(find.byType(Scaffold)));
          expect(theme.brightness, Brightness.light);
          expect(theme.extension<CineBookColors>(), CineBookColors.light);
          expect(
            theme.scaffoldBackgroundColor,
            CineBookColors.light.background,
          );
          expect(
            tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
            CineBookColors.light.surface,
          );

          await tester.tap(find.byTooltip('Passer au thème sombre'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump();

          app = tester.widget<MaterialApp>(find.byType(MaterialApp));
          expect(app.themeMode, ThemeMode.dark);
          theme = Theme.of(tester.element(find.byType(Scaffold)));
          expect(theme.brightness, Brightness.dark);
          expect(theme.extension<CineBookColors>(), CineBookColors.dark);
          expect(theme.scaffoldBackgroundColor, CineBookColors.dark.background);
          expect(
            tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
            CineBookColors.dark.surface,
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient((request) async {
          if (request.url.path.endsWith('/movies/count')) {
            return http.Response('{"total":0,"filtered":0}', 200);
          }
          return http.Response('[]', 200);
        }),
      );
    });
  }
}

void _themeAndResponsiveIdentityTests() {
  _themeAndResponsiveIdentityThemecontroller();
  _themeAndResponsiveIdentityLight();
}
