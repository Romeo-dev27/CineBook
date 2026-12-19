import 'dart:convert';

import 'package:cinebook_frontend/models/movie.dart';
import 'package:cinebook_frontend/screens/movie_detail_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/services/watch_country.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/library_movie_card.dart';
import 'package:cinebook_frontend/widgets/streaming_badges.dart';
import 'package:cinebook_frontend/widgets/tmdb_attribution.dart';
import 'package:cinebook_frontend/widgets/watch_country_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Disponibilités de streaming des films et des séries, par pays (Algérie par défaut, France).

Map<String, dynamic> offer(
  int id,
  String name, [
  String access = 'abonnement',
]) => {'id': id, 'name': name, 'logo_path': null, 'access': access};

Map<String, dynamic> title(
  int id,
  String name, {
  bool series = false,
  Map<String, dynamic>? byCountry,
  List<Map<String, dynamic>> legacy = const [],
}) => {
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
  'streaming_providers': legacy,
  'streaming_by_country': ?byCountry,
};

final Map<String, dynamic> breaking = title(
  1396,
  'Série Breaking',
  series: true,
  byCountry: {
    'DZ': [offer(8, 'Netflix')],
    'FR': [
      offer(337, 'Disney+'),
      offer(2, 'Apple TV Store', 'location'),
      offer(10, 'Amazon Video', 'achat'),
    ],
  },
);
final Map<String, dynamic> noDataSeries = title(
  3000,
  'Série Sans Offre',
  series: true,
  byCountry: {
    'DZ': <dynamic>[],
    'FR': [offer(234, 'Arte', 'gratuit')],
  },
);
final Map<String, dynamic> film = title(
  603,
  'Film Matrix',
  byCountry: {
    'DZ': <dynamic>[],
    'FR': [offer(8, 'Netflix')],
  },
);

http.Response json(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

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

/// Application minimale : le pays est fourni par le même mécanisme que dans l'application.
Widget app(WatchCountryController controller, Widget home) => WatchCountryScope(
  controller: controller,
  child: MaterialApp(theme: AppTheme.darkTheme, home: home),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });

  group('Modèles', () {
    test('les plateformes sont lues par pays, avec leur type d’offre', () {
      final movie = MovieBrief.fromJson(breaking);
      expect(movie.providersFor('DZ').map((p) => p.name), ['Netflix']);
      expect(movie.providersFor('FR').map((p) => '${p.name}/${p.access}'), [
        'Disney+/abonnement',
        'Apple TV Store/location',
        'Amazon Video/achat',
      ]);
      expect(movie.providersFor('fr'), isNotEmpty);
    });

    test('un pays sans donnée ne reprend jamais celles d’un autre pays', () {
      final movie = MovieBrief.fromJson(noDataSeries);
      expect(movie.providersFor('DZ'), isEmpty);
      expect(movie.providersFor('FR').single.name, 'Arte');
      expect(movie.providersFor('US'), isEmpty);
    });

    test('un ancien serveur sans données par pays garde son unique liste', () {
      final movie = MovieBrief.fromJson(
        title(1, 'Ancien', legacy: [offer(8, 'Netflix')]),
      );
      expect(movie.streamingByCountry, isEmpty);
      expect(movie.providersFor('DZ').single.name, 'Netflix');
    });

    test('abonnement et gratuit sont des badges, location et achat non', () {
      final access = [
        'abonnement',
        'gratuit',
        'gratuit avec pub',
        'location',
        'achat',
      ];
      final flags = access
          .map((a) => WatchProvider.fromJson(offer(1, 'X', a)))
          .map((p) => [p.isBadge, p.isRental, p.isPurchase])
          .toList();
      expect(flags, [
        [true, false, false],
        [true, false, false],
        [true, false, false],
        [false, true, false],
        [false, false, true],
      ]);
      // ancien format sans « access » : abonnement
      expect(
        WatchProvider.fromJson({'id': 1, 'name': 'Netflix'}).isBadge,
        isTrue,
      );
    });

    test('une valeur « par pays » mal formée donne une table vide', () {
      final movie = MovieBrief.fromJson({
        ...title(1, 'X'),
        'streaming_by_country': 'oups',
      });
      expect(movie.streamingByCountry, isEmpty);
    });
  });

  group('Pays choisi', () {
    test(
      'Algérie par défaut, choix conservé, valeur inconnue ignorée',
      () async {
        final controller = WatchCountryController();
        await controller.load();
        expect(controller.country, 'DZ');
        await controller.setCountry('FR');
        expect(controller.country, 'FR');

        final other = WatchCountryController();
        await other.load();
        expect(other.country, 'FR');
        await other.setCountry('US');
        expect(other.country, 'DZ');
      },
    );

    testWidgets(
      'sans sélecteur dans l’arbre, le pays par défaut est l’Algérie',
      (tester) async {
        late String seen;
        await tester.pumpWidget(
          Builder(
            builder: (context) {
              seen = WatchCountryScope.of(context);
              return const SizedBox.shrink();
            },
          ),
        );
        expect(seen, 'DZ');
      },
    );

    testWidgets(
      'le sélecteur propose l’Algérie et la France et change le pays',
      (tester) async {
        final controller = WatchCountryController();
        await tester.pumpWidget(
          app(
            controller,
            const Scaffold(body: Center(child: WatchCountrySelector())),
          ),
        );
        expect(find.text('DZ'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('watch-country-selector')));
        await tester.pumpAndSettle();
        expect(find.text('Algérie'), findsOneWidget);
        await tester.tap(find.text('France'));
        await tester.pumpAndSettle();
        expect(controller.country, 'FR');
        expect(find.text('FR'), findsOneWidget);
      },
    );
  });

  group('Badges', () {
    Widget host(List<WatchProvider> providers) => MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(body: StreamingBadges(providers: providers)),
    );

    testWidgets('location et achat ne font jamais un badge', (tester) async {
      final all = MovieBrief.fromJson(breaking).providersFor('FR');
      await tester.pumpWidget(host(all));
      expect(find.text('Disney+'), findsOneWidget);
      expect(find.text('Apple TV Store'), findsNothing);
      expect(find.text('Amazon Video'), findsNothing);
    });

    testWidgets('uniquement location et achat : aucun badge', (tester) async {
      await tester.pumpWidget(
        host([WatchProvider.fromJson(offer(2, 'Apple TV Store', 'location'))]),
      );
      expect(find.text('DISPONIBLE SUR'), findsNothing);
    });

    testWidgets('les offres de location et d’achat ont leur bloc séparé', (
      tester,
    ) async {
      final all = MovieBrief.fromJson(breaking).providersFor('FR');
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(body: StoreOffers(providers: all)),
        ),
      );
      expect(find.textContaining('En location'), findsOneWidget);
      expect(find.textContaining('Apple TV Store'), findsOneWidget);
      expect(find.textContaining('À l’achat'), findsOneWidget);
      expect(find.textContaining('Amazon Video'), findsOneWidget);
      expect(find.textContaining('Disney+'), findsNothing);
    });

    testWidgets('la mention JustWatch accompagne les disponibilités', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(
            body: Column(children: [JustWatchAttribution(), TmdbAttribution()]),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('justwatch-attribution')),
        findsOneWidget,
      );
      expect(find.textContaining('JustWatch'), findsNWidgets(2));
    });
  });

  group('Cartes de la bibliothèque', () {
    Widget card(WatchCountryController controller, Map<String, dynamic> data) =>
        app(
          controller,
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                height: 560,
                child: LibraryMovieCard(
                  movie: MovieBrief.fromJson(data),
                  onOpenDetails: () {},
                ),
              ),
            ),
          ),
        );

    testWidgets('la série change de plateforme quand le pays change', (
      tester,
    ) async {
      final controller = WatchCountryController();
      await tester.pumpWidget(card(controller, breaking));
      expect(find.text('Netflix'), findsOneWidget);
      expect(find.text('Disney+'), findsNothing);

      await controller.setCountry('FR');
      await tester.pump();
      expect(find.text('Disney+'), findsOneWidget);
      expect(find.text('Netflix'), findsNothing);
      expect(
        find.text('Apple TV Store'),
        findsNothing,
      ); // pas de location sur une carte
    });

    testWidgets('aucun faux badge : pas de donnée pour le pays choisi', (
      tester,
    ) async {
      final controller = WatchCountryController();
      await tester.pumpWidget(card(controller, noDataSeries));
      expect(
        find.text('Arte'),
        findsNothing,
      ); // seule la France en a, pas l’Algérie
      await controller.setCountry('FR');
      await tester.pump();
      expect(find.text('Arte'), findsOneWidget);
    });

    testWidgets('un film sans donnée ne montre aucun badge ni erreur', (
      tester,
    ) async {
      final controller = WatchCountryController();
      await tester.pumpWidget(card(controller, film));
      expect(find.text('Netflix'), findsNothing); // film : données FR seulement
      expect(tester.takeException(), isNull);
      await controller.setCountry('FR');
      await tester.pump();
      expect(find.text('Netflix'), findsOneWidget);
    });
  });

  group('Fiche détaillée', () {
    Future<void> openDetail(
      WidgetTester tester,
      WatchCountryController controller,
      int id,
      Size size,
      List<Map<String, dynamic>> catalogue,
    ) async {
      viewport(tester, size);
      await tester.pumpWidget(
        app(
          controller,
          MovieDetailScreen(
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

    MockClient backend(List<Map<String, dynamic>> catalogue) =>
        MockClient((request) async {
          final id = int.tryParse(request.url.path.split('/').last);
          final found = catalogue.where((m) => m['id'] == id);
          if (request.url.path.endsWith('/recommend')) {
            return json({
              'reference_movie': catalogue.first,
              'reference_movies': [catalogue.first],
              'recommendations': <dynamic>[],
            });
          }
          if (found.isEmpty) return json({'detail': 'introuvable'}, 404);
          return json({
            ...found.first,
            'overview': 'Synopsis de test.',
            'popularity': 10.0,
            'color_palette': null,
            if (found.first['media_type'] == 'tv') ...{
              'number_of_seasons': 5,
              'number_of_episodes': 62,
              'status': 'Ended',
              'seasons': <dynamic>[],
            },
          });
        });

    testWidgets(
      'Algérie : badge, source JustWatch ; France : location et achat à part',
      (tester) async {
        final catalogue = [breaking, noDataSeries, film];
        final controller = WatchCountryController();
        for (final size in const [Size(1280, 900), Size(360, 740)]) {
          await http.runWithClient(() async {
            await openDetail(tester, controller, 100001396, size, catalogue);
            expect(find.text('Netflix'), findsOneWidget);
            expect(find.byKey(const ValueKey('store-offers')), findsNothing);
            expect(
              find.byKey(const ValueKey('justwatch-attribution')),
              findsOneWidget,
            );

            await controller.setCountry(
              'FR',
            ); // changement de pays sans recharger la page
            await tester.pump();
            expect(find.text('Disney+'), findsOneWidget);
            expect(find.text('Netflix'), findsNothing);
            expect(find.byKey(const ValueKey('store-offers')), findsOneWidget);
            expect(find.textContaining('Apple TV Store'), findsOneWidget);
            expect(find.textContaining('Amazon Video'), findsOneWidget);
            expect(tester.takeException(), isNull);

            await controller.setCountry('DZ');
            await tester.pumpWidget(const SizedBox.shrink());
          }, () => backend(catalogue));
        }
      },
    );

    testWidgets('série sans disponibilité : ni badge, ni source, ni erreur', (
      tester,
    ) async {
      final catalogue = [breaking, noDataSeries, film];
      final controller = WatchCountryController();
      await http.runWithClient(() async {
        await openDetail(
          tester,
          controller,
          100003000,
          const Size(1280, 900),
          catalogue,
        );
        expect(find.text('Arte'), findsNothing);
        expect(
          find.byKey(const ValueKey('justwatch-attribution')),
          findsNothing,
        );
        expect(find.text('DISPONIBLE SUR'), findsNothing);
        expect(find.text('Synopsis de test.'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => backend(catalogue));
    });
  });

  group('Appels au serveur', () {
    test('le pays n’est envoyé que pour le filtre « plateforme »', () async {
      final seen = <Uri>[];
      final client = MockClient((request) async {
        seen.add(request.url);
        return json(<dynamic>[]);
      });
      await http.runWithClient(() async {
        final api = ApiService(watchCountry: () => 'FR');
        await api.getMovies(provider: 'Netflix');
        await api.getMovies();
      }, () => client);
      expect(seen[0].queryParameters['provider'], 'Netflix');
      expect(seen[0].queryParameters['country'], 'FR');
      expect(seen[1].queryParameters.containsKey('country'), isFalse);
    });
  });
}
