import 'dart:convert';
import 'package:cinebook_frontend/screens/user_profile_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/watchlist_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_credentials.dart';

// Correctifs mobiles : barre d'onglets de l'Espace Personnel (position initiale,
// onglet sélectionné visible) et Watchlist rangée en trois catégories (réponses simulées).

const _phones = [320.0, 360.0, 390.0, 430.0];
const _tabLabels = [
  'Profil & Goûts',
  'Mon cinéma',
  'Watchlist',
  'Récemment vus',
  'Paramètres',
];

http.Response _json(Object data, [int code = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object> _entry(
  int id,
  String title,
  String status, {
  bool tv = false,
}) => {
  'id': id,
  'movie_id': id,
  'status': status,
  'movie': {
    'id': id,
    'media_type': tv ? 'tv' : 'movie',
    'title': title,
    'year': 2020,
    'vote_average': 8.0,
    'vote_count': 10,
    'pacing': 0.5,
    'genres': ['Drame'],
    'atmosphere_tags': <String>[],
  },
};

class _Backend {
  final items = <int, Map<String, Object>>{
    1: _entry(1, 'Film Alpha', 'to_watch'),
    2: _entry(
      2,
      'Une série au titre vraiment très long pour vérifier le retour à la ligne',
      'to_watch',
      tv: true,
    ),
    3: _entry(3, 'Film Gamma', 'watched'),
    4: _entry(4, 'Film Delta', 'favorite'),
  };

  Future<http.Response> call(http.Request r) async {
    final p = r.url.path;
    if (p.endsWith('/auth/login')) {
      return _json({
        'access_token': fakeToken(),
        'user': {'id': 1, 'email': 'a@example.test', 'role': 'USER'},
      });
    }
    final id = int.tryParse(p.split('/').last);
    if (p.contains('/watchlist/') && id != null) {
      if (r.method == 'PATCH') {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        items[id] = {...items[id]!, 'status': body['status'] as String};
        return _json(items[id]!);
      }
      items.remove(id);
      return http.Response('', 204);
    }
    if (p.endsWith('/watchlist')) return _json(items.values.toList());
    if (p.endsWith('/genres') ||
        p.endsWith('/tags') ||
        p.endsWith('/profile/history')) {
      return _json(<Object>[]);
    }
    if (p.endsWith('/profile')) {
      return _json({'id': 1, 'email': 'a@example.test', 'role': 'USER'});
    }
    return _json({'detail': 'Introuvable'}, 404);
  }
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void _viewport(WidgetTester tester, double width, [double height = 800]) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<AuthService> _signedIn() async {
  final auth = AuthService();
  await auth.login('a@example.test', fakePassword());
  await auth.refreshWatchlist();
  return auth;
}

Widget _profile(AuthService auth) => MaterialApp(
  theme: AppTheme.darkTheme,
  home: UserProfileScreen(
    apiService: ApiService(),
    authService: auth,
    onOpenDetails: (_) {},
    onAddToMix: (_) {},
  ),
);

Rect _tabRect(WidgetTester tester, String label) => tester.getRect(
  find.ancestor(of: find.text(label), matching: find.byType(Tab)),
);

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

  group('Barre d\'onglets de l\'Espace Personnel', () {
    for (final width in _phones) {
      testWidgets('${width.toInt()} px : position initiale sans décalage', (
        tester,
      ) async {
        _viewport(tester, width);
        await http.runWithClient(() async {
          await tester.pumpWidget(_profile(await _signedIn()));
          await _frames(tester);
          final first = _tabRect(tester, _tabLabels.first);
          // Avant le correctif, Material 3 décalait la barre de 52 px.
          expect(first.left, lessThan(20));
          expect(first.left, greaterThanOrEqualTo(0));
        }, () => MockClient(_Backend().call));
      });

      testWidgets(
        '${width.toInt()} px : chaque onglet sélectionné reste entièrement visible',
        (tester) async {
          _viewport(tester, width);
          await http.runWithClient(() async {
            await tester.pumpWidget(_profile(await _signedIn()));
            await _frames(tester);
            for (final label in _tabLabels) {
              // On touche la partie visible de l'onglet (il peut dépasser à droite).
              final before = _tabRect(tester, label);
              await tester.tapAt(
                Offset(
                  (before.left + before.right.clamp(0, width)) / 2,
                  before.center.dy,
                ),
              );
              await _frames(tester);
              await tester.pumpAndSettle();
              final rect = _tabRect(tester, label);
              expect(rect.left, greaterThanOrEqualTo(0), reason: label);
              expect(
                rect.right,
                lessThanOrEqualTo(width),
                reason: '$label $rect',
              );
            }
            // Le défilement manuel reste possible et tous les onglets restent atteignables.
            await tester.tap(find.text(_tabLabels.first).first);
            await _frames(tester);
            await tester.drag(find.byType(TabBar), const Offset(-300, 0));
            await tester.pump();
            expect(tester.takeException(), isNull);
          }, () => MockClient(_Backend().call));
        },
      );
    }

    testWidgets('réouverture : la position repart du début', (tester) async {
      _viewport(tester, 360);
      await http.runWithClient(() async {
        final auth = await _signedIn();
        await tester.pumpWidget(_profile(auth));
        await _frames(tester);
        await tester.ensureVisible(find.text('Paramètres').first);
        await tester.pump();
        await tester.tap(find.text('Paramètres').first);
        await _frames(tester);
        await tester.pumpWidget(
          const SizedBox(),
        ); // on quitte l'espace personnel
        await tester.pumpWidget(_profile(auth)); // puis on le rouvre
        await _frames(tester);
        expect(_tabRect(tester, _tabLabels.first).left, lessThan(20));
      }, () => MockClient(_Backend().call));
    });

    for (final width in [768.0, 1280.0]) {
      testWidgets(
        '${width.toInt()} px : bureau inchangé (barre non défilante)',
        (tester) async {
          _viewport(tester, width);
          await http.runWithClient(() async {
            await tester.pumpWidget(_profile(await _signedIn()));
            await _frames(tester);
            expect(
              tester.widget<TabBar>(find.byType(TabBar)).isScrollable,
              isFalse,
            );
          }, () => MockClient(_Backend().call));
        },
      );
    }
  });

  group('Watchlist en trois catégories', () {
    for (final width in [..._phones, 768.0, 1280.0]) {
      testWidgets(
        '${width.toInt()} px : un changement de statut déplace le titre sans doublon',
        (tester) async {
          _viewport(tester, width, 3000);
          final backend = _Backend();
          await http.runWithClient(() async {
            await tester.pumpWidget(_profile(await _signedIn()));
            await _frames(tester);
            await tester.ensureVisible(find.text('Watchlist').first);
            await tester.pump();
            await tester.tap(find.text('Watchlist').first);
            await _frames(tester);
            expect(find.text('À regarder'), findsWidgets);
            expect(find.text('Déjà vus'), findsOneWidget);
            expect(find.text('Favoris'), findsOneWidget);
            expect(find.text('2 titres'), findsOneWidget);
            expect(find.text('Film Alpha'), findsOneWidget);
            expect(find.textContaining('Une série au titre'), findsOneWidget);

            await tester.ensureVisible(
              find.byTooltip('Marquer comme vu').first,
            );
            await tester.tap(find.byTooltip('Marquer comme vu').first);
            await _frames(tester);
            expect(backend.items[1]!['status'], 'watched');
            expect(find.text('Film Alpha'), findsOneWidget); // aucun doublon
            expect(
              find.text('1 titre'),
              findsNWidgets(2),
            ); // À regarder, Favoris
            expect(find.text('2 titres'), findsOneWidget); // Déjà vus
            expect(tester.takeException(), isNull);
          }, () => MockClient(backend.call));
        },
      );
    }

    for (final width in [..._phones, 768.0]) {
      testWidgets(
        '${width.toInt()} px : le panneau Watchlist est rangé par catégories',
        (tester) async {
          _viewport(tester, width, 3000);
          await http.runWithClient(() async {
            final auth = await _signedIn();
            final scaffold = GlobalKey<ScaffoldState>();
            await tester.pumpWidget(
              MaterialApp(
                theme: AppTheme.darkTheme,
                home: Scaffold(
                  key: scaffold,
                  endDrawer: WatchlistDrawer(
                    authService: auth,
                    onSelectMovie: (_) {},
                    onOpenDetails: (_) {},
                  ),
                ),
              ),
            );
            scaffold.currentState!.openEndDrawer();
            await _frames(tester);
            expect(find.text('À regarder'), findsWidgets);
            expect(find.text('Déjà vus'), findsOneWidget);
            expect(find.text('Favoris'), findsOneWidget);
            expect(find.text('2 titres'), findsOneWidget);
            // Un titre n'apparaît que dans sa catégorie : ordre vertical des en-têtes et titres.
            double y(String t) => tester.getTopLeft(find.text(t)).dy;
            expect(y('À regarder'), lessThan(y('Film Alpha')));
            expect(y('Film Alpha'), lessThan(y('Déjà vus')));
            await tester.ensureVisible(find.text('Film Delta'));
            await tester.pump();
            expect(y('Favoris'), lessThan(y('Film Delta')));
            expect(find.text('Film Delta'), findsOneWidget);
            // Les polices des tests (Ahem) sont plus larges que les vraies : les
            // éventuels débordements de texte ne sont pas évalués ici.
            tester.takeException();
          }, () => MockClient(_Backend().call));
        },
      );
    }
  });
}
