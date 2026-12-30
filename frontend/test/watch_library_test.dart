import 'dart:async';
import 'dart:convert';
import 'package:cinebook_frontend/screens/user_profile_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/watch_status_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_credentials.dart';

// Bibliothèque personnelle « À regarder / Déjà vus / Favoris » : listes, changements de statut,
// double envoi, annulation, erreurs, et bouton de statut des fiches. Réponses simulées.

http.Response _json(Object data, [int code = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object> _movie(int id, String title, {String type = 'movie'}) => {
  'id': id,
  'media_type': type,
  'title': title,
  'year': 2020,
  'vote_average': 8.0,
  'vote_count': 10,
  'pacing': 0.5,
  'genres': ['Drame'],
  'atmosphere_tags': <String>[],
};

/// Faux serveur : une bibliothèque en mémoire, avec journal des requêtes.
class _Library {
  final items = <int, Map<String, Object>>{
    1: {
      'id': 1,
      'movie_id': 1,
      'status': 'to_watch',
      'movie': _movie(1, 'Film Alpha'),
    },
    2: {
      'id': 2,
      'movie_id': 2,
      'status': 'to_watch',
      'movie': _movie(2, 'Série Beta', type: 'tv'),
    },
    3: {
      'id': 3,
      'movie_id': 3,
      'status': 'watched',
      'movie': _movie(3, 'Film Gamma'),
    },
  };
  final calls = <String>[];
  bool failChanges = false;
  Completer<void>? gate;

  Future<http.Response> handle(http.Request r) async {
    final p = r.url.path;
    calls.add('${r.method} $p');
    if (p.endsWith('/auth/login')) {
      return _json({
        'access_token': fakeToken(),
        'user': {'id': 1, 'email': 'a@example.test', 'role': 'USER'},
      });
    }
    final id = int.tryParse(p.split('/').last);
    if (p.contains('/watchlist/') && id != null) {
      if (gate != null) await gate!.future;
      if (failChanges) return _json({'detail': 'x'}, 500);
      if (r.method == 'PATCH') {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        items[id] = {...items[id]!, 'status': body['status'] as String};
        return _json(items[id]!);
      }
      if (r.method == 'DELETE') {
        items.remove(id);
        return _json({'status': 'success'});
      }
    }
    if (p.endsWith('/watchlist') && r.method == 'POST') {
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      final mid = body['movie_id'] as int;
      if (gate != null) await gate!.future;
      if (failChanges) return _json({'detail': 'x'}, 500);
      items[mid] = {
        'id': mid,
        'movie_id': mid,
        'status': body['status'] as String,
        'movie': items[mid]?['movie'] ?? _movie(mid, 'Film $mid'),
      };
      return _json(items[mid]!, 201);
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
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _openLibrary(
  WidgetTester tester,
  _Library lib,
  Future<void> Function(AuthService auth) body, {
  Size size = const Size(1000, 1400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await http.runWithClient(() async {
    final auth = AuthService();
    await auth.login('a@example.test', fakePassword());
    await auth.refreshWatchlist();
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
    await _frames(tester);
    await tester.tap(find.text('Watchlist'));
    await _frames(tester);
    await body(auth);
  }, () => MockClient(lib.handle));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });

  _listTests();
  _changeSafetyTests();
  _layoutTests();
  _statusButtonTests();
  _changeFromDetailTests();
}

/// Listes, compteurs et changement de statut.
void _listTests() {
  testWidgets(
    'les listes À regarder / Déjà vus / Favoris affichent titres, séries et compteurs',
    (tester) async {
      final lib = _Library();
      await _openLibrary(tester, lib, (auth) async {
        expect(find.text('À regarder'), findsWidgets);
        expect(find.text('2 titres'), findsOneWidget);
        expect(find.text('Déjà vus'), findsOneWidget);
        expect(find.text('1 titre'), findsOneWidget);
        expect(find.text('Favoris'), findsOneWidget);
        expect(find.text('0 titre'), findsOneWidget);
        expect(find.text('Aucun titre dans « Favoris ».'), findsOneWidget);
        expect(find.text('Film Alpha'), findsOneWidget);
        expect(find.textContaining('Série Beta'), findsOneWidget);
        expect(
          find.textContaining('Série •'),
          findsOneWidget,
        ); // la série est identifiée
      });
    },
  );

  testWidgets(
    '« Marquer comme vu » déplace le titre, sans doublon, avec message et compteurs à jour',
    (tester) async {
      final lib = _Library();
      await _openLibrary(tester, lib, (auth) async {
        await tester.tap(find.byTooltip('Marquer comme vu').first);
        await _frames(tester);
        expect(lib.calls.where((c) => c.startsWith('PATCH')).length, 1);
        expect(lib.items[1]!['status'], 'watched');
        expect(lib.items.length, 3); // aucun titre dupliqué
        expect(find.text('1 titre'), findsOneWidget); // À regarder
        expect(find.text('2 titres'), findsOneWidget); // Déjà vus
        expect(find.textContaining('« Film Alpha » : vu'), findsOneWidget);
        expect(auth.watchStatusOf(1), 'watched');
      });
    },
  );

  testWidgets(
    'le compteur « Watchlist (N) » ne compte que les titres « À regarder »',
    (tester) async {
      final lib = _Library();
      lib.items[4] = {
        'id': 4,
        'movie_id': 4,
        'status': 'favorite',
        'movie': _movie(4, 'Film Delta'),
      };
      await _openLibrary(tester, lib, (auth) async {
        // 2 « À regarder », 1 « Vu », 1 « Favori » : seuls les 2 premiers comptent.
        expect(auth.watchlist.length, 4);
        expect(auth.toWatchCount, 2);

        await tester.tap(find.byTooltip('Marquer comme vu').first);
        await _frames(tester);
        expect(auth.toWatchCount, 1); // « Vu » n'est plus compté

        await auth.addToWatchlist(
          1,
          status: 'to_watch',
        ); // retour à « À regarder »
        expect(auth.toWatchCount, 2);

        await auth.removeFromWatchlist(2); // retrait
        expect(auth.toWatchCount, 1);
        expect(
          auth.watchlist.length,
          3,
        ); // « Vu » et « Favori » restent enregistrés
      });
    },
  );
}

/// Double toucher, annulation et échec serveur.
void _changeSafetyTests() {
  testWidgets('un double toucher n’envoie qu’une seule modification', (
    tester,
  ) async {
    final lib = _Library()..gate = Completer<void>();
    await _openLibrary(tester, lib, (auth) async {
      final button = find.byTooltip('Marquer comme vu').first;
      await tester.tap(button);
      await tester.pump();
      await tester.tap(button, warnIfMissed: false);
      await tester.pump();
      lib.gate!.complete();
      await _frames(tester);
      expect(lib.calls.where((c) => c.startsWith('PATCH')).length, 1);
    });
  });

  testWidgets('« Annuler » rétablit le statut précédent', (tester) async {
    final lib = _Library();
    await _openLibrary(tester, lib, (auth) async {
      await tester.tap(find.byTooltip('Marquer comme vu').first);
      await _frames(tester);
      expect(lib.items[1]!['status'], 'watched');
      await tester.tap(find.text('Annuler'));
      await _frames(tester);
      expect(lib.items[1]!['status'], 'to_watch');
      expect(lib.items.length, 3);
      expect(auth.watchStatusOf(1), 'to_watch');
    });
  });

  testWidgets(
    'un échec serveur affiche une erreur et laisse le titre à sa place',
    (tester) async {
      final lib = _Library()..failChanges = true;
      await _openLibrary(tester, lib, (auth) async {
        await tester.tap(find.byTooltip('Marquer comme vu').first);
        await _frames(tester);
        expect(find.textContaining('Le serveur a rencontré'), findsOneWidget);
        expect(auth.watchStatusOf(1), 'to_watch');
        expect(find.text('2 titres'), findsOneWidget);
      });
    },
  );
}

/// Bibliothèque vide et écran étroit.
void _layoutTests() {
  testWidgets('une bibliothèque vide affiche le message d’accueil', (
    tester,
  ) async {
    final lib = _Library()..items.clear();
    await _openLibrary(tester, lib, (auth) async {
      expect(find.textContaining('Votre Watchlist est vide'), findsOneWidget);
    });
  });

  testWidgets('les listes tiennent sur 320 px sans débordement', (
    tester,
  ) async {
    final lib = _Library();
    await _openLibrary(tester, lib, (auth) async {
      await tester.pump();
      expect(tester.takeException(), isNull);
    }, size: const Size(320, 640));
  });
}

/// Bouton de statut des fiches.
void _statusButtonTests() {
  group('bouton de statut des fiches', () {
    Future<void> pump(
      WidgetTester tester, {
      String? status,
      bool busy = false,
      required List<String> log,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Center(
              child: WatchStatusButton(
                status: status,
                busy: busy,
                onSelect: (s) => log.add('select:$s'),
                onRemove: () => log.add('remove'),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'sans statut : invite à ajouter, propose les 3 statuts sans « Retirer »',
      (tester) async {
        final log = <String>[];
        await pump(tester, log: log);
        expect(find.text('Ajouter à ma bibliothèque'), findsOneWidget);
        await tester.tap(find.byType(WatchStatusButton));
        await tester.pumpAndSettle();
        expect(find.text('À regarder'), findsOneWidget);
        expect(find.text('Vu'), findsOneWidget);
        expect(find.text('Favori'), findsOneWidget);
        expect(find.text('Retirer de ma bibliothèque'), findsNothing);
        await tester.tap(find.text('Vu'));
        await tester.pumpAndSettle();
        expect(log, ['select:watched']);
      },
    );

    testWidgets('avec statut : affiche le statut actuel et permet de retirer', (
      tester,
    ) async {
      final log = <String>[];
      await pump(tester, status: 'watched', log: log);
      expect(find.text('Vu'), findsOneWidget);
      await tester.tap(find.byType(WatchStatusButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retirer de ma bibliothèque'));
      await tester.pumpAndSettle();
      expect(log, ['remove']);
    });

    testWidgets('occupé : le bouton est désactivé (pas de double envoi)', (
      tester,
    ) async {
      final log = <String>[];
      await pump(tester, status: 'to_watch', busy: true, log: log);
      await tester.tap(find.byType(WatchStatusButton), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Retirer de ma bibliothèque'), findsNothing);
      expect(log, isEmpty);
    });

    testWidgets('étroit (320 px) : pas de débordement', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: Wrap(
                children: [
                  WatchStatusButton(
                    status: null,
                    onSelect: (_) {},
                    onRemove: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });
}

/// Changement de statut depuis une fiche.
void _changeFromDetailTests() {
  testWidgets(
    'changeWatchStatus depuis une fiche : ajoute puis annule, un seul statut par titre',
    (tester) async {
      final lib = _Library();
      tester.view.physicalSize = const Size(800, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await http.runWithClient(() async {
        final auth = AuthService();
        await auth.login('a@example.test', fakePassword());
        await auth.refreshWatchlist();
        late BuildContext ctx;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: Builder(
                builder: (c) {
                  ctx = c;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        // Titre absent : ajout « à regarder », puis passage à « vu » (remplacement, pas de doublon).
        expect(auth.watchStatusOf(9), isNull);
        expect(
          await changeWatchStatus(
            ctx,
            auth,
            movieId: 9,
            title: 'Nouveau',
            status: 'to_watch',
          ),
          isTrue,
        );
        expect(auth.watchStatusOf(9), 'to_watch');
        expect(
          await changeWatchStatus(
            ctx,
            auth,
            movieId: 9,
            title: 'Nouveau',
            status: 'watched',
          ),
          isTrue,
        );
        expect(auth.watchStatusOf(9), 'watched');
        expect(auth.watchlist.where((w) => w.movieId == 9).length, 1);
        await _frames(tester);
        // Le message de confirmation propose « Annuler » ; on déclenche son action.
        tester.widget<SnackBarAction>(find.byType(SnackBarAction)).onPressed();
        await _frames(tester);
        expect(auth.watchStatusOf(9), 'to_watch');
        // Retrait.
        expect(
          await changeWatchStatus(
            ctx,
            auth,
            movieId: 9,
            title: 'Nouveau',
            status: null,
          ),
          isTrue,
        );
        expect(auth.watchStatusOf(9), isNull);
        expect(lib.items.containsKey(9), isFalse);
      }, () => MockClient(lib.handle));
    },
  );
}
