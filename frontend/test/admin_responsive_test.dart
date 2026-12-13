import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cinebook_frontend/screens/admin_dashboard_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';

// Toutes les réponses sont simulées : aucun appel réseau réel.

const small = [
  Size(320, 568),
  Size(360, 640),
  Size(390, 844),
  Size(568, 320),
  Size(844, 390),
];
const desktop = Size(1440, 1000);

const longName = 'Jean-Christophe Alexandre de la Fontaine';
const longEmail = 'prenom.nom.tres.long@universite-exemple.test';
const longTitle =
    'Dr. Strangelove or: How I Learned to Stop Worrying and Love the Bomb';

String label(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

http.Response json_(Object data, [int code = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object> account(int id) => {
  'id': id,
  'email': id == 2 ? longEmail : 'user$id@example.test',
  'display_name': id == 2 ? longName : 'Utilisateur $id',
  'role': id == 1 ? 'ADMIN' : 'USER',
  'is_active': true,
  'created_at': '2026-01-02T10:00:00',
  'watchlist_count': 12,
};

Map<String, Object> movie(int id) => {
  'id': id,
  'title': 'Film $id',
  'year': 2020,
  'vote_average': 7.0,
  'vote_count': 10,
  'pacing': 0.5,
  'genres': ['Drama'],
  'atmosphere_tags': <String>[],
};

Map<String, Object> result(int id, {bool known = false}) => {
  'tmdb_id': id,
  'title': known ? 'Déjà là' : longTitle,
  'year': 1964,
  'vote_average': 8.1,
  'vote_count': 10,
  'already_in_catalog': known,
};

/// Backend simulé qui mémorise les requêtes reçues.
class Backend {
  Backend({this.importFails = false});

  final bool importFails;
  final calls = <String>[];

  bool asked(String method, String part) =>
      calls.any((c) => c.startsWith('$method ') && c.contains(part));

  Future<http.Response> call(http.Request request) async {
    final path = request.url.path;
    calls.add('${request.method} $path?${request.url.query} ${request.body}');
    if (path.endsWith('/auth/login')) {
      return json_({'access_token': 'token', 'user': account(1)});
    }
    if (path.endsWith('/admin/overview')) return json_(<String, Object>{});
    if (path.endsWith('/admin/users')) {
      return json_([account(1), account(2)]);
    }
    if (path.contains('/admin/users/')) return json_(account(2));
    if (path.endsWith('/admin/movies')) return json_([movie(1)]);
    if (path.endsWith('/admin/tmdb/search')) {
      return json_([result(5), result(6, known: true)]);
    }
    if (path.endsWith('/admin/movies/import-tmdb')) {
      return importFails
          ? json_({'detail': 'Import refusé'}, 400)
          : json_(movie(9), 201);
    }
    if (path.endsWith('/tags')) return json_(<Object>[]);
    return json_({'detail': 'Introuvable'}, 404);
  }
}

Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  // ensureVisible inutile ferait aussi défiler les onglets horizontalement.
  if (finder.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(finder);
    await frames(tester);
  }
  await tester.tap(finder);
  await frames(tester);
}

Future<void> openTab(WidgetTester tester, Size size, String tab) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final auth = AuthService();
  await auth.login('user1@example.test', 'password123');
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: AdminDashboardScreen(apiService: ApiService(), authService: auth),
    ),
  );
  await frames(tester);
  await tapVisible(tester, find.text(tab));
}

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

  // Tout débordement RenderFlex fait échouer ces tests.
  void adminTest(
    String description,
    Future<void> Function(WidgetTester tester, Backend backend) body, {
    bool importFails = false,
  }) {
    testWidgets(description, (tester) async {
      final backend = Backend(importFails: importFails);
      await http.runWithClient(
        () => body(tester, backend),
        () => MockClient(backend.call),
      );
    });
  }

  group('Utilisateurs', () {
    const tab = 'Utilisateurs & Rôles';

    /// Bouton [text] de la fiche du second compte.
    Finder buttonOfSecond(String text) =>
        find.widgetWithText(OutlinedButton, text).last;

    Future<void> scrollToSecond(WidgetTester tester, Finder target) async {
      // La liste est paresseuse : on défile jusqu'à construire la fiche.
      final scroll = find.byType(CustomScrollView).evaluate().isNotEmpty
          ? find.byType(CustomScrollView)
          : find.byType(ListView);
      for (var i = 0; i < 40 && find.text(longName).evaluate().isEmpty; i++) {
        await tester.drag(scroll.last, const Offset(0, -100));
        await frames(tester);
      }
      await tester.ensureVisible(target);
      await frames(tester);
    }

    for (final size in small) {
      adminTest('infos lisibles et actions accessibles (${label(size)})', (
        tester,
        backend,
      ) async {
        await openTab(tester, size, tab);

        await scrollToSecond(tester, buttonOfSecond('Désactiver'));
        expect(tester.getSize(find.text(longName)).width, greaterThan(150));
        for (final action in ['Désactiver', 'Promouvoir ADMIN']) {
          final rect = tester.getRect(buttonOfSecond(action));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(size.width));
        }

        await tapVisible(tester, buttonOfSecond('Désactiver'));
        await tapVisible(
          tester,
          find.widgetWithText(ElevatedButton, 'Désactiver'),
        );
        expect(backend.asked('PATCH', '/users/2/status'), isTrue);
        // Laisse la notification disparaître avant le bouton suivant.
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await frames(tester);

        await scrollToSecond(tester, buttonOfSecond('Promouvoir ADMIN'));
        await tapVisible(tester, buttonOfSecond('Promouvoir ADMIN'));
        await tapVisible(tester, find.text('Confirmer'));
        expect(backend.asked('PATCH', '/users/2/role'), isTrue);
      });
    }

    adminTest('les actions sur son propre compte restent désactivées', (
      tester,
      backend,
    ) async {
      await openTab(tester, const Size(390, 844), tab);
      expect(find.text('(Vous)'), findsOneWidget);
      final own = find.widgetWithText(OutlinedButton, 'Rétrograder USER');
      expect(tester.widget<OutlinedButton>(own).onPressed, isNull);
    });

    adminTest('la disposition bureau est conservée', (tester, backend) async {
      await openTab(tester, desktop, tab);
      final name = tester.getCenter(find.text(longName));
      final button = tester.getCenter(buttonOfSecond('Désactiver'));
      expect(
        button.dx,
        greaterThan(tester.getTopRight(find.text(longName)).dx),
      );
      expect((button.dy - name.dy).abs(), lessThan(30));
    });
  });

  group('Import TMDb', () {
    Future<void> openImport(WidgetTester tester, Size size) async {
      await openTab(tester, size, 'Catalogue & TMDb');
      await tapVisible(tester, find.text('Ajouter depuis TMDb'));
    }

    final titleField = find.widgetWithText(TextField, 'Titre TMDb');
    final yearField = find.widgetWithText(TextField, 'Année');
    final title = find.text('$longTitle (1964)');

    Future<void> search(WidgetTester tester) async {
      await tester.ensureVisible(titleField);
      await tester.enterText(titleField, 'dune');
      await tester.ensureVisible(yearField);
      await tester.enterText(yearField, '1964');
      await tapVisible(tester, find.text('Chercher'));
    }

    for (final size in small) {
      adminTest('champs, titres et import utilisables (${label(size)})', (
        tester,
        backend,
      ) async {
        await openImport(tester, size);
        expect(tester.getSize(titleField).width, greaterThan(200));
        expect(tester.getSize(yearField).width, greaterThan(80));

        await search(tester);
        expect(backend.asked('GET', 'query=dune&year=1964'), isTrue);
        await tester.ensureVisible(title);
        await frames(tester);
        expect(tester.getSize(title).width, greaterThan(150));
        await tester.ensureVisible(find.text('Déjà présent'));

        await tapVisible(tester, find.text('Importer'));
        expect(backend.asked('POST', '"tmdb_id":5'), isTrue);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.textContaining('importé dans CineBook'), findsOneWidget);
      });

      adminTest('clavier ouvert sans débordement (${label(size)})', (
        tester,
        backend,
      ) async {
        await openImport(tester, size);
        await search(tester);
        final keyboard = size.height >= 500 ? 260.0 : size.height / 2;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await frames(tester);
        await tester.ensureVisible(titleField);
        await frames(tester);
        expect(titleField.hitTestable(), findsOneWidget);
        await tester.ensureVisible(find.text('Importer'));
        await frames(tester);
        expect(find.text('Importer').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Fermer'));
        await frames(tester);
        expect(find.byType(AlertDialog), findsNothing);
      });
    }

    adminTest('un import refusé affiche l’erreur et garde le dialogue', (
      tester,
      backend,
    ) async {
      await openImport(tester, const Size(320, 568));
      await search(tester);
      await tapVisible(tester, find.text('Importer'));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('Import'), findsWidgets);
      expect(backend.asked('POST', 'import-tmdb'), isTrue);
      final button = find.widgetWithText(ElevatedButton, 'Importer');
      expect(tester.widget<ElevatedButton>(button).onPressed, isNotNull);
    }, importFails: true);

    adminTest('la disposition bureau est conservée', (tester, backend) async {
      await openImport(tester, desktop);
      expect(tester.getCenter(yearField).dy, tester.getCenter(titleField).dy);
      await search(tester);
      expect(
        tester.getCenter(find.text('Importer')).dx,
        greaterThan(tester.getTopRight(title).dx),
      );
    });
  });
}
