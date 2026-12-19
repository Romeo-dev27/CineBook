import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cinebook_frontend/widgets/poster_pick_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cinebook_frontend/main.dart';
import 'package:cinebook_frontend/screens/movie_library_screen.dart';
import 'package:cinebook_frontend/services/theme_controller.dart';
import 'package:cinebook_frontend/widgets/library_movie_card.dart';
import 'package:cinebook_frontend/widgets/recommendation_card.dart';
import 'package:cinebook_frontend/widgets/reference_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_credentials.dart';

final catalogue = [
  {
    'id': 1,
    'title': 'Alpha',
    'year': 2020,
    'vote_average': 8.0,
    'vote_count': 100,
    'pacing': 0.5,
    'genres': ['Drama'],
    'atmosphere_tags': ['melancholic'],
    'streaming_providers': [],
  },
  {
    'id': 2,
    'title': 'Beta',
    'year': 2021,
    'vote_average': 7.0,
    'vote_count': 100,
    'pacing': 0.6,
    'genres': ['Action'],
    'atmosphere_tags': ['dark'],
    'streaming_providers': [],
  },
  {
    'id': 3,
    'title': 'Gamma',
    'year': 2019,
    'vote_average': 7.5,
    'vote_count': 50,
    'pacing': 0.4,
    'genres': ['Drama'],
    'atmosphere_tags': ['cold'],
    'streaming_providers': [],
  },
];

http.Response jsonResponse(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });
  _catalogueCountOpensAFilterable();
  _addingToWatchlistOffersExplained();
}

void _catalogueCountOpensAFilterable() {
  testWidgets('Catalogue count opens a filterable library and movie details', (
    tester,
  ) async {
    viewport(tester, 1440, 1000);
    final backend = _LibraryBackend();
    await http.runWithClient(() async {
      await _openLibrary(tester, backend);
      await _searchAndOpenDetails(tester, backend);
      await _addToMix(tester, backend);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => MockClient((r) async => backend.handle(r)));
  });
}

Future<void> _openLibrary(WidgetTester tester, _LibraryBackend backend) async {
  await tester.pumpWidget(const CineBookApp());
  await frames(tester);

  expect(find.text('3 FILMS · BIBLIOTHÈQUE'), findsOneWidget);
  await tester.tap(find.text('3 FILMS · BIBLIOTHÈQUE'));
  await frames(tester);

  expect(
    find.descendant(
      of: find.byType(MovieLibraryScreen),
      matching: find.text('Bibliothèque'),
    ),
    findsOneWidget,
  );
  expect(find.byType(LibraryMovieCard), findsNWidgets(3));
}

Future<void> _searchAndOpenDetails(
  WidgetTester tester,
  _LibraryBackend backend,
) async {
  final librarySearch = find.descendant(
    of: find.byType(MovieLibraryScreen),
    matching: find.byType(TextField),
  );
  expect(librarySearch, findsOneWidget);
  await tester.enterText(librarySearch, 'Beta');
  await tester.pump(const Duration(milliseconds: 400));
  await frames(tester);
  expect(find.byType(LibraryMovieCard), findsOneWidget);
  expect(find.text('1 titre sur 3'), findsOneWidget);

  await tester.tap(find.byType(LibraryMovieCard));
  await frames(tester);
  expect(find.text('Synopsis de test.'), findsOneWidget);
  expect(find.text('Ajouter au mix'), findsWidgets);
}

Future<void> _addToMix(WidgetTester tester, _LibraryBackend backend) async {
  await tapVisible(
    tester,
    find.ancestor(
      of: find.text('Ajouter au mix').first,
      matching: find.byWidgetPredicate((widget) => widget is ElevatedButton),
    ),
  );
  expect(find.byType(ReferenceCard), findsOneWidget);
  expect(find.byType(RecommendationCard), findsWidgets);
  expect(
    backend.requests.any((r) => r.url.path.endsWith('/movies/count')),
    isTrue,
  );
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox.shrink());
}

List<Map<String, Object>> _filterCatalogue(http.Request request) {
  final query = request.url.queryParameters['query']?.toLowerCase() ?? '';
  final genre = request.url.queryParameters['genre'];
  return catalogue
      .where((m) => (m['title'] as String).toLowerCase().contains(query))
      .where((m) => genre == null || (m['genres'] as List).contains(genre))
      .toList();
}

class _LibraryBackend {
  final requests = <http.Request>[];

  http.Response handle(http.Request request) {
    requests.add(request);
    return _vocabulary(request) ??
        _movies(request) ??
        _recommendations(request) ??
        (throw StateError(
          'Unexpected request: ${request.method} ${request.url}',
        ));
  }

  http.Response? _vocabulary(http.Request request) {
    if (request.url.path.endsWith('/genres')) {
      return jsonResponse([
        {'name': 'Drama'},
        {'name': 'Action'},
      ]);
    }
    if (request.url.path.endsWith('/tags')) {
      return jsonResponse([
        {'name': 'melancholic'},
        {'name': 'dark'},
      ]);
    }
    return null;
  }

  http.Response? _movies(http.Request request) {
    if (request.url.path.endsWith('/movies/count')) {
      final filtered = _filterCatalogue(request);
      return jsonResponse({
        'total': catalogue.length,
        'filtered': filtered.length,
      });
    }
    if (request.url.path.contains('/movies/')) {
      final id = int.tryParse(request.url.path.split('/').last);
      final movie = catalogue.firstWhere((m) => m['id'] == id);
      return jsonResponse({
        ...movie,
        'original_title': movie['title'],
        'overview': 'Synopsis de test.',
        'popularity': 10.0,
        'color_palette': null,
      });
    }
    if (request.url.path.endsWith('/movies')) {
      final filtered = _filterCatalogue(request);
      return jsonResponse(filtered);
    }
    return null;
  }

  http.Response? _recommendations(http.Request request) {
    if (request.url.path.endsWith('/recommend')) {
      final body = jsonDecode(request.body) as Map;
      final ids = (body['movie_ids'] as List).cast<int>();
      final exclude = (body['exclude_ids'] as List?)?.cast<int>() ?? [];
      final refs = catalogue.where((m) => ids.contains(m['id'])).toList();
      final recs = catalogue
          .where((m) => !ids.contains(m['id']) && !exclude.contains(m['id']))
          .take(2)
          .map(
            (m) => {
              ...m,
              'score': 0.8,
              'base_similarity': 0.8,
              'discovery_factor': 1.1,
              'sub_scores': {'Ambiance': 0.8},
              'explanation': 'Ambiance et rythme proches.',
            },
          )
          .toList();
      return jsonResponse({
        'reference_movie': refs.first,
        'reference_movies': refs,
        'recommendations': recs,
      });
    }
    return null;
  }
}

void _addingToWatchlistOffersExplained() {
  testWidgets(
    'Adding to Watchlist offers explained suggestions without saved films',
    (tester) async {
      viewport(tester, 390, 900);
      SharedPreferences.setMockInitialValues({
        ThemeController.preferenceKey: 'light',
      });
      SharedPreferences.resetStatic();
      final backend = _WatchlistBackend();
      await http.runWithClient(() async {
        await _signInAsGuest(tester, backend);
        await _saveFirstRecommendation(tester, backend);
        await _checkSuggestions(tester, backend);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => MockClient((r) async => backend.handle(r)));
    },
  );
}

Future<void> _signInAsGuest(
  WidgetTester tester,
  _WatchlistBackend backend,
) async {
  await tester.pumpWidget(const CineBookApp());
  await frames(tester);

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
}

Future<void> _saveFirstRecommendation(
  WidgetTester tester,
  _WatchlistBackend backend,
) async {
  await tapVisible(tester, find.widgetWithText(PosterPickTile, 'Alpha'));
  await tapVisible(tester, find.text('VOIR MA SÉLECTION'));
  await tapVisible(tester, find.byTooltip('Ajouter à la watchlist').first);
  await frames(tester);
}

Future<void> _checkSuggestions(
  WidgetTester tester,
  _WatchlistBackend backend,
) async {
  expect(find.text('Suggestions'), findsOneWidget);
  await tester.tap(find.text('Suggestions'));
  await frames(tester);

  expect(find.text('Suggestions Watchlist'), findsOneWidget);
  expect(find.byType(RecommendationCard), findsWidgets);
  // L'explication est repliée : « Pourquoi cette vibe ? » la déroule.
  expect(find.textContaining('Ambiance proche'), findsNothing);
  await tapVisible(tester, find.text('POURQUOI CETTE VIBE ?').first);
  expect(find.textContaining('Ambiance proche'), findsWidgets);
  final suggestionRequest = backend.requests.lastWhere(
    (r) => r.url.path.endsWith('/recommend'),
  );
  final payload = jsonDecode(suggestionRequest.body) as Map;
  expect(payload['movie_ids'], [2]);
  expect(payload['exclude_ids'], contains(2));
  expect(payload['discovery_slider'], 0.6);
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox.shrink());
}

class _WatchlistBackend {
  final requests = <http.Request>[];
  final saved = <Map<String, dynamic>>[];

  http.Response handle(http.Request request) {
    requests.add(request);
    return _catalogueRoutes(request) ??
        _recommendations(request) ??
        _account(request) ??
        (throw StateError(
          'Unexpected request: ${request.method} ${request.url}',
        ));
  }

  http.Response? _catalogueRoutes(http.Request request) {
    if (request.url.path.endsWith('/genres')) {
      return jsonResponse([
        {'name': 'Drama'},
        {'name': 'Action'},
      ]);
    }
    if (request.url.path.endsWith('/tags')) {
      return jsonResponse([
        {'name': 'melancholic'},
      ]);
    }
    if (request.url.path.endsWith('/movies/count')) {
      return jsonResponse({
        'total': catalogue.length,
        'filtered': catalogue.length,
      });
    }
    if (request.url.path.endsWith('/movies')) {
      return jsonResponse(catalogue);
    }
    return null;
  }

  http.Response? _recommendations(http.Request request) {
    if (request.url.path.endsWith('/recommend')) {
      final body = jsonDecode(request.body) as Map;
      final ids = (body['movie_ids'] as List).cast<int>();
      final exclude = (body['exclude_ids'] as List?)?.cast<int>() ?? [];
      final refs = catalogue.where((m) => ids.contains(m['id'])).toList();
      final recs = catalogue
          .where((m) => !ids.contains(m['id']) && !exclude.contains(m['id']))
          .take(3)
          .map(
            (m) => {
              ...m,
              'score': 0.82,
              'base_similarity': 0.8,
              'discovery_factor': 1.2,
              'sub_scores': {'Ambiance': 0.85},
              'explanation': 'Ambiance proche et pépite méconnue.',
            },
          )
          .toList();
      return jsonResponse({
        'reference_movie': refs.first,
        'reference_movies': refs,
        'recommendations': recs,
      });
    }
    return null;
  }

  http.Response? _account(http.Request request) {
    if (request.url.path.endsWith('/auth/login')) {
      return jsonResponse({
        'access_token': sessionToken,
        'user': {'id': 1, 'email': 'ux@example.test'},
      });
    }
    if (request.url.path.endsWith('/watchlist') && request.method == 'GET') {
      return jsonResponse(saved);
    }
    if (request.url.path.endsWith('/watchlist') && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map;
      final movie = catalogue.firstWhere((m) => m['id'] == body['movie_id']);
      final item = {
        'id': 1,
        'movie_id': movie['id'],
        'status': 'to_watch',
        'movie': movie,
      };
      saved.add(item);
      return jsonResponse(item, 201);
    }
    return null;
  }
}
