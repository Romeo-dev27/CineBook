import 'dart:convert';

import 'package:cinebook_frontend/models/user.dart';
import 'package:cinebook_frontend/services/admin_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/admin/catalog_import_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_credentials.dart';
import 'support/test_helpers.dart';

/// Import ADMIN en masse : choix du type et de la quantité, suivi, reprise.

CatalogImportJob job(
  String status, {
  String type = 'movie',
  int? quantity = 10,
  int imported = 0,
  int skipped = 0,
  int failed = 0,
  int inCatalog = 1000,
  int target = 1010,
  String? message,
}) => CatalogImportJob(
  id: 1,
  mediaType: type,
  status: status,
  target: target,
  quantity: quantity,
  imported: imported,
  skipped: skipped,
  failed: failed,
  inCatalog: inCatalog,
  message: message,
);

Finder key(String name) => find.byKey(ValueKey('catalog-import-$name'));

/// Imports lancés pendant le test en cours (vidé avant chaque test).
final _started = <(String, int)>[];

Future<void> _mount(
  WidgetTester tester, {
  Future<CatalogImportJob?> Function()? loadLatest,
  Future<CatalogImportJob> Function(String, int)? start,
  VoidCallback? onFinished,
  Size size = const Size(900, 700),
}) async {
  viewport(tester, size);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(
        body: SingleChildScrollView(
          child: CatalogImportPanel(
            loadLatest: loadLatest ?? () async => null,
            start:
                start ??
                (type, quantity) async {
                  _started.add((type, quantity));
                  return job('completed', type: type, quantity: quantity);
                },
            onFinished: onFinished,
            pollEvery: const Duration(milliseconds: 100),
          ),
        ),
      ),
    ),
  );
  await frames(tester);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await frames(tester);
}

bool _canStart(WidgetTester tester) =>
    tester.widget<ElevatedButton>(key('button')).onPressed != null;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });
  setUpAll(loadAppFonts);
  setUp(_started.clear);

  _choiceTests();
  _progressTests();
  _robustnessTests();
  _dataTests();
}

/// Choix du type et de la quantité.
void _choiceTests() {
  testWidgets('films ou séries, +10 ou +100', (tester) async {
    await _mount(tester);
    expect(find.text('Importer 10 films'), findsOneWidget);
    await _tap(tester, key('button'));

    await _tap(tester, find.text('Séries'));
    await _tap(tester, key('quantity-100'));
    expect(find.text('Importer 100 séries'), findsOneWidget);
    await _tap(tester, key('button'));
    expect(_started, [('movie', 10), ('tv', 100)]);
  });

  testWidgets('quantité libre : refusée hors de 1 à 500', (tester) async {
    await _mount(tester);
    await _tap(tester, key('quantity-custom'));
    expect(_canStart(tester), isFalse); // champ vide

    for (final bad in ['0', '501', '99999999999999999999']) {
      await tester.enterText(key('custom'), bad);
      await tester.pump();
      expect(_canStart(tester), isFalse, reason: bad);
      expect(find.text('Entre 1 et 500'), findsOneWidget);
    }
    await tester.enterText(key('custom'), '-25a'); // seuls les chiffres restent
    await tester.pump();
    expect(find.text('Importer 25 films'), findsOneWidget);
    await tester.enterText(key('custom'), '500');
    await tester.pump();
    await _tap(tester, key('button'));
    expect(_started, [('movie', 500)]);
  });
}

/// Suivi et reprise d'un import.
void _progressTests() {
  testWidgets(
    'suit la progression au-delà de 1 000 titres, même après une coupure',
    (tester) async {
      CatalogImportJob? latest;
      var offline = false;
      var finished = 0;
      await _mount(
        tester,
        loadLatest: () async => offline ? throw Exception('coupure') : latest,
        start: (type, quantity) async => latest = job(
          'running',
          imported: 4,
          skipped: 1000,
          failed: 1,
          inCatalog: 1004,
        ),
        onFinished: () => finished++,
      );
      await tester.tap(key('button'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Import en cours (films)…'), findsOneWidget);
      expect(find.text('4 / 10 · 1004 au catalogue'), findsOneWidget);
      expect(
        find.text('4 ajoutés · 1000 déjà présents (ignorés) · 1 en erreur'),
        findsOneWidget,
      );
      expect(
        tester.widget<LinearProgressIndicator>(key('progress')).value,
        closeTo(0.4, 1e-9),
      );
      expect(_canStart(tester), isFalse); // pas de second lancement

      offline = true;
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      offline = false;
      latest = job('completed', imported: 10, inCatalog: 1010);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.text('Import terminé (films)'), findsOneWidget);
      expect(finished, 1);
      expect(
        _canStart(tester),
        isTrue,
      ); // on peut continuer à agrandir le catalogue
    },
  );

  testWidgets('un import interrompu se reprend avec le reste à importer', (
    tester,
  ) async {
    await _mount(
      tester,
      loadLatest: () async =>
          job('interrupted', type: 'tv', quantity: 100, imported: 37),
    );
    expect(find.text('Import interrompu (séries)'), findsOneWidget);
    expect(find.text('Reprendre : 63 séries'), findsOneWidget);
    await _tap(tester, key('resume'));
    expect(_started, [('tv', 63)]);
  });
}

/// Erreurs et petits écrans.
void _robustnessTests() {
  testWidgets('une erreur de lancement est affichée et on peut réessayer', (
    tester,
  ) async {
    await _mount(tester, start: (_, _) async => throw Exception('refusé'));
    final before = tester.widgetList(find.byType(Text)).length;
    await _tap(tester, key('button'));
    expect(tester.widgetList(find.byType(Text)).length, before + 1);
    expect(_canStart(tester), isTrue);
  });

  testWidgets('mobile : pas de débordement', (tester) async {
    await _mount(
      tester,
      loadLatest: () async => job(
        'failed',
        quantity: 500,
        imported: 12,
        message: 'TMDb ne répond plus.',
      ),
      size: const Size(320, 568),
    );
    await _tap(tester, key('quantity-custom'));
    expect(find.text('TMDb ne répond plus.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// Modèle et appel de l'API.
void _dataTests() {
  test(
    'progression : quantité demandée, ou total visé pour un ancien import',
    () {
      expect(job('running', quantity: 100, imported: 25).progress, 0.25);
      final legacy = CatalogImportJob.fromJson({
        'id': 1,
        'media_type': 'tv',
        'status': 'interrupted',
        'target': 1000,
        'in_catalog': 1500,
      });
      expect(legacy.progress, 1.0);
      expect(legacy.remaining, 0);
    },
  );

  test('le service envoie le type et la quantité à la bonne route', () async {
    http.Request? sent;
    final token = fakeToken();
    await http.runWithClient(
      () async {
        final auth = AuthService();
        await auth.login('admin@example.test', fakePassword());
        final result = await AdminService(auth).startImport('tv', 42);
        expect((result.mediaType, result.quantity), ('tv', 42));
      },
      () => MockClient((request) async {
        if (request.url.path.endsWith('/auth/login')) {
          return http.Response(
            jsonEncode({
              'access_token': token,
              'user': {'id': 1, 'email': 'admin@example.test', 'role': 'ADMIN'},
            }),
            200,
          );
        }
        sent = request;
        return http.Response(
          jsonEncode({
            'id': 7,
            'media_type': 'tv',
            'status': 'running',
            'target': 1042,
            'quantity': 42,
          }),
          202,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    expect(sent!.method, 'POST');
    expect(sent!.url.path, endsWith('/admin/catalog/import'));
    expect(jsonDecode(sent!.body), {'media_type': 'tv', 'quantity': 42});
  });
}
