import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cinebook_frontend/widgets/poster_pick_tile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cinebook_frontend/screens/home_screen.dart';
import 'package:cinebook_frontend/screens/movie_library_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/services/theme_controller.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/watchlist_drawer.dart';
import 'support/fake_credentials.dart';

part 'landscape/drawer_tests.dart';

// Toutes les réponses sont simulées : aucun appel réseau réel.

const landscape = [Size(844, 390), Size(812, 375), Size(568, 320)];
const portrait = [Size(390, 844), Size(360, 640)];

String label(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

http.Response json_(Object data, [int code = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object> movie(int id) => {
  'id': id,
  'title': id == 1
      ? 'Dr. Strangelove or: How I Learned to Stop Worrying'
      : 'Film $id',
  'year': 2020,
  'vote_average': 8.5,
  'vote_count': 100,
  'pacing': 0.5,
  'genres': ['Drama', 'War'],
  'atmosphere_tags': <String>[],
  'streaming_providers': [
    {'id': 1, 'name': 'Netflix'},
    {'id': 2, 'name': 'Apple TV'},
    {'id': 3, 'name': 'Canal+'},
  ],
};

const user = {'id': 1, 'email': 'test@example.test', 'role': 'ADMIN'};

/// Backend simulé qui mémorise les requêtes reçues.
class Backend {
  Backend({this.watchlistSize = 5, this.removalFails = false});

  final int watchlistSize;
  final bool removalFails;
  final calls = <String>[];

  Future<http.Response> call(http.Request request) async {
    final path = request.url.path;
    calls.add('${request.method} $path?${request.url.query}');
    if (path.endsWith('/auth/login')) {
      return json_({'access_token': sessionToken, 'user': user});
    }
    if (path.endsWith('/health')) return json_({'status': 'healthy'});
    if (path.endsWith('/genres')) return json_(<Object>[]);
    if (path.endsWith('/tags')) return json_(<Object>[]);
    if (path.endsWith('/movies/count')) {
      return json_({'total': 8, 'filtered': 8});
    }
    if (path.endsWith('/movies')) {
      final skip = int.parse(request.url.queryParameters['skip'] ?? '0');
      final limit = int.parse(request.url.queryParameters['limit'] ?? '4');
      return json_([for (var i = 1; i <= limit; i++) movie(skip + i)]);
    }
    if (path.endsWith('/recommend')) {
      return json_({
        'reference_movie': movie(1),
        'recommendations': [
          for (var i = 2; i <= 5; i++) {...movie(i), 'score': 0.8},
        ],
      });
    }
    if (request.method == 'DELETE') {
      // Comme le backend : 200 avec un corps JSON.
      return removalFails
          ? json_({'detail': 'Panne simulée'}, 500)
          : json_({'status': 'success'});
    }
    if (path.endsWith('/watchlist')) {
      return json_([
        for (var i = 1; i <= watchlistSize; i++)
          {'id': i, 'movie_id': i, 'status': 'to_watch', 'movie': movie(i)},
      ]);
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

/// Fait défiler [scrollable] jusqu'à pouvoir toucher [target].
Future<void> reach(
  WidgetTester tester,
  Finder target,
  Finder scrollable, {
  double step = 150,
}) async {
  await tester.dragUntilVisible(
    target,
    scrollable,
    Offset(0, -step),
    maxIteration: 200,
  );
  await tester.ensureVisible(target);
  await frames(tester);
}

// Tout débordement RenderFlex fait échouer ces tests.
void screenTest(
  String description,
  Future<void> Function(WidgetTester tester, Backend backend) body, {
  int watchlistSize = 5,
  bool removalFails = false,
}) {
  testWidgets(description, (tester) async {
    final backend = Backend(
      watchlistSize: watchlistSize,
      removalFails: removalFails,
    );
    await http.runWithClient(
      () => body(tester, backend),
      () => MockClient(backend.call),
    );
  });
}

const filterTitle = 'FILTRER PAR PLATEFORME';
Future<void> openWithResults(WidgetTester tester, Size size) async {
  useViewport(tester, size);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: HomeScreen(themeController: ThemeController()),
    ),
  );
  await frames(tester);
  final chip = find.widgetWithText(PosterPickTile, 'Film 2');
  await reach(tester, chip, find.byType(CustomScrollView));
  await tester.tap(chip);
  await frames(tester);
  // Laisse le message « ajouté au mix » disparaître (lot 1).
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await frames(tester);
  expect(find.byType(SnackBar), findsNothing);
}

Future<void> scrollToEnd(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pump();
  }
  await frames(tester);
}

final search = find.widgetWithText(
  TextField,
  'Rechercher un film ou une série',
);
final loadMore = find.text('Charger plus de titres');
Future<void> openLibrary(WidgetTester tester, Size size) async {
  useViewport(tester, size);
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

bool askedNextPage(Backend backend) => backend.calls.any(
  (c) => c.contains('/movies?') && RegExp(r'skip=[1-9]').hasMatch(c),
);
final selected = <int>[];
var suggestions = 0;
Future<void> openDrawer(
  WidgetTester tester,
  Size size, {
  bool signedIn = true,
}) async {
  useViewport(tester, size);
  selected.clear();
  suggestions = 0;
  final auth = AuthService();
  if (signedIn) await auth.login('test@example.test', testPassword);
  final scaffold = GlobalKey<ScaffoldState>();
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(
        key: scaffold,
        endDrawer: WatchlistDrawer(
          authService: auth,
          onSelectMovie: (movie) => selected.add(movie.id),
          onOpenDetails: (_) {},
          onOpenSuggestions: () => suggestions++,
          onOpenProfile: () {},
          onOpenAdmin: () {},
        ),
      ),
    ),
  );
  scaffold.currentState!.openEndDrawer();
  await frames(tester);
}

final drawerScroll = find.descendant(
  of: find.byType(Drawer),
  matching: find.byType(CustomScrollView),
);
final firstTitle = movie(1)['title']! as String;
const removalError = 'Le film n’a pas pu être retiré. Réessaie.';

void main() {
  setUpAll(() async {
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
  group('Accueil', _accueilTests);
  group('Bibliothèque', _bibliothequeTests);
  group('Panneau Watchlist', _panneauWatchlistTests);
}

void _accueilTests() {
  for (final size in landscape) {
    screenTest('en paysage le filtre défile avec la page (${label(size)})', (
      tester,
      backend,
    ) async {
      await openWithResults(tester, size);
      final netflix = find.widgetWithText(ChoiceChip, 'Netflix');
      await reach(tester, netflix, find.byType(CustomScrollView));
      await tester.tap(netflix);
      await frames(tester);
      expect(
        backend.calls.any((c) => c.contains('provider=Netflix')) ||
            backend.calls.where((c) => c.startsWith('POST')).length > 1,
        isTrue,
        reason: '${backend.calls}',
      );

      await reach(tester, find.text('Film 5'), find.byType(CustomScrollView));
      expect(find.text('Film 5').hitTestable(), findsOneWidget);
      expect(find.text(filterTitle).hitTestable(), findsNothing);
    });
  }
  for (final size in portrait) {
    screenTest('en portrait le filtre reste épinglé (${label(size)})', (
      tester,
      backend,
    ) async {
      await openWithResults(tester, size);
      await scrollToEnd(tester);
      expect(find.text(filterTitle).hitTestable(), findsOneWidget);
    });
  }
}

void _bibliothequeTests() {
  for (final size in landscape) {
    screenTest('tout défile ensemble, pagination comprise (${label(size)})', (
      tester,
      backend,
    ) async {
      await openLibrary(tester, size);
      expect(search.hitTestable(), findsOneWidget);
      final scroll = find.byType(CustomScrollView);
      final visibleHeight = tester.getSize(scroll).height;
      expect(visibleHeight, greaterThan(size.height - 100));

      // Les filtres quittent l'écran et laissent toute la place aux cartes.
      await tester.drag(scroll, const Offset(0, -400));
      await frames(tester);
      expect(search.hitTestable(), findsNothing);
      await reach(tester, find.text('Film 3'), scroll, step: 100);
      expect(find.text('Film 3').hitTestable(), findsOneWidget);

      await reach(tester, loadMore, scroll, step: 400);
      await tester.tap(loadMore);
      await frames(tester);
      expect(askedNextPage(backend), isTrue, reason: '${backend.calls}');
    });
  }
  for (final size in portrait) {
    screenTest(
      'en portrait filtres et pagination restent fixes (${label(size)})',
      (tester, backend) async {
        await openLibrary(tester, size);
        expect(find.byType(CustomScrollView), findsNothing);
        await tester.drag(find.byType(GridView), const Offset(0, -600));
        await frames(tester);
        expect(search.hitTestable(), findsOneWidget);
        await tester.tap(loadMore);
        await frames(tester);
        expect(askedNextPage(backend), isTrue);
      },
    );
  }
  screenTest('la rotation conserve la recherche et les films', (
    tester,
    backend,
  ) async {
    await openLibrary(tester, const Size(390, 844));
    await tester.enterText(search, 'dune');
    await tester.pump(const Duration(milliseconds: 400));
    await frames(tester);
    final requests = backend.calls.length;

    tester.view.physicalSize = const Size(844, 390);
    await frames(tester);
    expect(find.text('dune'), findsOneWidget);
    expect(backend.calls.length, requests);
  });
}
