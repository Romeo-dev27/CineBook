import 'dart:convert';

import 'package:cinebook_frontend/models/movie.dart';
import 'package:cinebook_frontend/screens/movie_detail_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/services/external_links.dart';
import 'package:cinebook_frontend/services/watch_country.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/streaming_badges.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// P1 : liens directs des plateformes (seulement si fournis et valides) et lien IMDb exact.

Map<String, dynamic> offer(int id, String name, {Object? url}) => {
  'id': id,
  'name': name,
  'logo_path': null,
  'access': 'abonnement',
  'url': ?url,
};

http.Response jsonResponse(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> title({
  required int id,
  required String name,
  bool series = false,
  Map<String, dynamic>? byCountry,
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
  'streaming_providers': <dynamic>[],
  'streaming_by_country': ?byCountry,
};

Widget host(Widget child) => WatchCountryScope(
  controller: WatchCountryController(),
  child: MaterialApp(
    theme: AppTheme.darkTheme,
    home: Scaffold(body: Center(child: child)),
  ),
);

late List<Uri> opened;

void _externalUrlTests() {
  group('Adresses externes', () {
    test('seul un lien https avec un hôte est accepté', () {
      expect(
        safeExternalUri('https://www.netflix.com/title/80057281'),
        Uri.parse('https://www.netflix.com/title/80057281'),
      );
      expect(safeExternalUri('  https://www.netflix.com/title/1  '), isNotNull);
    });

    test('les liens absents ou invalides sont refusés', () {
      for (final bad in <Object?>[
        null,
        '',
        '   ',
        42,
        'netflix.com/title/1',
        'http://www.netflix.com/title/1',
        'javascript:alert(1)',
        'https://',
        'ftp://x.com/a',
        '//netflix.com/x',
        'https://user:pw@www.netflix.com/title/1',
        'https://exa mple.com/%zz',
      ]) {
        expect(safeExternalUri(bad), isNull, reason: '$bad');
      }
    });

    test('identifiant IMDb : forme exacte seulement', () {
      expect(validImdbId('tt0133093'), 'tt0133093');
      expect(validImdbId('tt12345678'), 'tt12345678');
      for (final bad in <Object?>[
        null,
        '',
        '133093',
        'tt12',
        'nm0000206',
        'TT0133093',
        'tt0133093/x',
        'tt0133093?a=1',
        5,
      ]) {
        expect(validImdbId(bad), isNull, reason: '$bad');
        expect(imdbTitleUri(bad), isNull);
      }
    });

    test('URL IMDb : la fiche exacte du titre, jamais l’accueil', () {
      expect(
        imdbTitleUri('tt0903747').toString(),
        'https://www.imdb.com/title/tt0903747/',
      );
    });
  });
}

void _watchProviderModelTests() {
  group('Modèle WatchProvider', () {
    test('lit un lien direct valide', () {
      final p = WatchProvider.fromJson(
        offer(8, 'Netflix', url: 'https://www.netflix.com/title/1'),
      );
      expect(p.hasLink, isTrue);
      expect(p.url.toString(), 'https://www.netflix.com/title/1');
    });

    test('sans lien, ou avec un lien invalide : pas de lien, pas d’erreur', () {
      expect(WatchProvider.fromJson(offer(8, 'Netflix')).hasLink, isFalse);
      for (final bad in <Object>[
        'http://x.com/a',
        'javascript:alert(1)',
        '',
        7,
        'pas une url',
      ]) {
        expect(
          WatchProvider.fromJson(offer(8, 'Netflix', url: bad)).hasLink,
          isFalse,
          reason: '$bad',
        );
      }
    });

    test('le lien est propre au pays', () {
      final movie = MovieBrief.fromJson(
        title(
          id: 1396,
          name: 'Série',
          series: true,
          byCountry: {
            'DZ': [offer(8, 'Netflix', url: 'https://www.netflix.com/title/1')],
            'FR': [offer(8, 'Netflix')],
          },
        ),
      );
      expect(movie.providersFor('DZ').single.hasLink, isTrue);
      expect(movie.providersFor('FR').single.hasLink, isFalse);
    });
  });
}

void _platformBadgeTests() {
  group('Badges des plateformes', () {
    testWidgets('avec un lien direct valide : badge cliquable, lien ouvert', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          StreamingBadges(
            providers: [
              WatchProvider.fromJson(
                offer(8, 'Netflix', url: 'https://www.netflix.com/title/1'),
              ),
            ],
          ),
        ),
      );
      final link = find.byKey(const ValueKey('provider-link-8'));
      expect(link, findsOneWidget);
      await tester.tap(link);
      expect(opened.single.toString(), 'https://www.netflix.com/title/1');
    });

    testWidgets('sans lien : badge non cliquable', (tester) async {
      await tester.pumpWidget(
        host(
          StreamingBadges(
            providers: [WatchProvider.fromJson(offer(8, 'Netflix'))],
          ),
        ),
      );
      expect(find.text('Netflix'), findsOneWidget);
      expect(find.byKey(const ValueKey('provider-link-8')), findsNothing);
      await tester.tap(find.text('Netflix'));
      expect(opened, isEmpty);
    });

    testWidgets('lien invalide : badge affiché, non cliquable, sans erreur', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          StreamingBadges(
            providers: [
              WatchProvider.fromJson(
                offer(8, 'Netflix', url: 'javascript:alert(1)'),
              ),
              WatchProvider.fromJson(offer(337, 'Disney+', url: 42)),
            ],
          ),
        ),
      );
      expect(find.text('Netflix'), findsOneWidget);
      expect(find.text('Disney+'), findsOneWidget);
      expect(find.byKey(const ValueKey('provider-link-8')), findsNothing);
      expect(find.byKey(const ValueKey('provider-link-337')), findsNothing);
      expect(tester.takeException(), isNull);
      expect(opened, isEmpty);
    });

    testWidgets('mélange : seul le badge avec lien est cliquable', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          StreamingBadges(
            providers: [
              WatchProvider.fromJson(
                offer(8, 'Netflix', url: 'https://www.netflix.com/title/1'),
              ),
              WatchProvider.fromJson(offer(337, 'Disney+')),
            ],
          ),
        ),
      );
      expect(find.byKey(const ValueKey('provider-link-8')), findsOneWidget);
      expect(find.byKey(const ValueKey('provider-link-337')), findsNothing);
    });
  });
}

void _imdbLinkTests() {
  group('Fiche détaillée : lien IMDb', () {
    final film = title(id: 603, name: 'Film Matrix', byCountry: {});
    final serie = title(id: 1396, name: 'Série Breaking', series: true);

    MockClient backend({
      Map<String, dynamic>? links,
      int linksStatus = 200,
      bool linksThrow = false,
    }) => MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/external-links')) {
        if (linksThrow) throw http.ClientException('hors ligne');
        return jsonResponse(links ?? {}, linksStatus);
      }
      if (path.endsWith('/recommend')) {
        return jsonResponse({
          'reference_movie': film,
          'reference_movies': [film],
          'recommendations': <dynamic>[],
        });
      }
      final isSeries = path.endsWith('${100000000 + 1396}');
      return jsonResponse({
        ...(isSeries ? serie : film),
        'overview': 'Synopsis.',
        'popularity': 1.0,
        'color_palette': null,
        if (isSeries) ...{
          'number_of_seasons': 5,
          'number_of_episodes': 62,
          'status': 'Ended',
          'seasons': <dynamic>[],
        },
      });
    });

    Future<void> open(WidgetTester tester, int id, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        WatchCountryScope(
          controller: WatchCountryController(),
          child: MaterialApp(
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
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    for (final size in const [Size(1280, 900), Size(360, 740)]) {
      testWidgets('film, ${size.width.toInt()} px : lien vers le titre exact', (
        tester,
      ) async {
        await http.runWithClient(() async {
          await open(tester, 603, size);
          final link = find.byKey(const ValueKey('imdb-link'));
          expect(link, findsOneWidget);
          expect(
            find.text('Voir les critiques du film sur IMDb'),
            findsOneWidget,
          );
          await tester.ensureVisible(link);
          await tester.tap(link);
          expect(
            opened.single.toString(),
            'https://www.imdb.com/title/tt0133093/',
          );
          expect(tester.takeException(), isNull);
        }, () => backend(links: {'imdb_id': 'tt0133093'}));
      });
    }

    testWidgets('série : libellé adapté et lien vers son propre titre', (
      tester,
    ) async {
      await http.runWithClient(() async {
        await open(tester, 100001396, const Size(1280, 900));
        expect(
          find.text('Voir les critiques de la série sur IMDb'),
          findsOneWidget,
        );
        await tester.ensureVisible(find.byKey(const ValueKey('imdb-link')));
        await tester.tap(find.byKey(const ValueKey('imdb-link')));
        expect(
          opened.single.toString(),
          'https://www.imdb.com/title/tt0903747/',
        );
      }, () => backend(links: {'imdb_id': 'tt0903747'}));
    });

    final absent = <String, MockClient Function()>{
      'identifiant absent': () => backend(links: {'imdb_id': null}),
      'identifiant invalide': () =>
          backend(links: {'imdb_id': 'https://evil.example/'}),
      'réponse inattendue': () => backend(links: {'autre': 1}),
      'erreur serveur': () => backend(linksStatus: 500),
      'serveur injoignable': () => backend(linksThrow: true),
    };
    absent.forEach((label, makeClient) {
      testWidgets('$label : aucun lien, la fiche reste intacte', (
        tester,
      ) async {
        await http.runWithClient(() async {
          await open(tester, 603, const Size(360, 740));
          expect(find.byKey(const ValueKey('imdb-link')), findsNothing);
          expect(find.text('Film Matrix'), findsWidgets);
          expect(tester.takeException(), isNull);
          expect(opened, isEmpty);
        }, makeClient);
      });
    });
  });
}

void _imdbApiTests() {
  group('ApiService.getImdbUri : réponses du serveur', () {
    Future<Uri?> fetch(http.Response Function() answer) => http.runWithClient(
      () => ApiService(baseUrl: 'http://test/api').getImdbUri(7),
      () => MockClient((request) async {
        expect(request.url.path, '/api/movies/7/external-links');
        return answer();
      }),
    );

    test('identifiant valide : URL exacte de la fiche', () async {
      final uri = await fetch(() => jsonResponse({'imdb_id': 'tt0133093'}));
      expect(uri.toString(), 'https://www.imdb.com/title/tt0133093/');
    });

    test('identifiant absent, vide ou mal formé : aucun lien', () async {
      for (final body in [
        <String, dynamic>{},
        {'imdb_id': null},
        {'imdb_id': ''},
        {'imdb_id': 'tt12'},
        {'imdb_id': 133093},
        {'imdb_id': 'https://evil.example/x'},
      ]) {
        expect(await fetch(() => jsonResponse(body)), isNull, reason: '$body');
      }
    });

    test(
      'réponse non JSON, liste, 404 ou 500 : aucun lien, aucune erreur',
      () async {
        expect(await fetch(() => http.Response('<html>', 200)), isNull);
        expect(await fetch(() => jsonResponse([1, 2])), isNull);
        expect(await fetch(() => jsonResponse({'detail': 'x'}, 404)), isNull);
        expect(await fetch(() => jsonResponse({'detail': 'x'}, 500)), isNull);
      },
    );

    test('réseau coupé : aucun lien, aucune exception', () async {
      final uri = await http.runWithClient(
        () => ApiService(baseUrl: 'http://test/api').getImdbUri(7),
        () => MockClient((_) async => throw http.ClientException('hors ligne')),
      );
      expect(uri, isNull);
    });
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
    opened = [];
    externalUrlOpener = (uri) async {
      opened.add(uri);
      return true;
    };
  });

  _externalUrlTests();

  _watchProviderModelTests();

  _platformBadgeTests();

  _imdbLinkTests();

  _imdbApiTests();
}
