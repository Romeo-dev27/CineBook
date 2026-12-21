import 'dart:async';
import 'dart:convert';
import 'package:cinebook_frontend/models/admin_statistics.dart';
import 'package:cinebook_frontend/screens/admin_dashboard_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/admin/admin_statistics_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_credentials.dart';

// Tableau de bord statistique ADMIN : modèle, vue (valeurs, vide) et onglet (états, droits).
// Toutes les réponses sont simulées : aucun appel réseau réel.

http.Response _json(Object data, [int code = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

List<Map<String, Object>> _days(int n, Map<int, int> counts) => [
  for (var i = 0; i < n; i++)
    {
      'date': '2026-12-${(i + 1).toString().padLeft(2, '0')}',
      'count': counts[i] ?? 0,
    },
];

Map<String, Object> _payload() => {
  'generated_at': '2026-12-21T18:00:00Z',
  'users': {'total': 42, 'active': 40, 'inactive': 2, 'users': 39, 'admins': 3},
  'catalog': {'movies': 900, 'series': 100, 'total': 1000},
  'engagement': {
    'watchlist_total': 55,
    'favorites': 21,
    'watched': 20,
    'to_watch': 14,
    'history_total': 77,
  },
  'signups_by_day': _days(30, {28: 3, 29: 1}),
  'signups_last_7_days': 4,
  'signups_last_30_days': 4,
  'views_by_day': _days(14, {13: 5}),
  'watchlist_adds_by_day': _days(14, {12: 2}),
  'most_consulted': [
    {
      'movie_id': 1,
      'title': 'Film Alpha',
      'media_type': 'movie',
      'year': 2020,
      'count': 9,
    },
  ],
  'most_favorited': [
    {
      'movie_id': 100000005,
      'title': 'Série Beta',
      'media_type': 'tv',
      'year': 2019,
      'count': 4,
    },
  ],
};

Map<String, Object> _emptyPayload() => {
  'generated_at': '2026-12-21T18:00:00Z',
  'users': {'total': 1, 'active': 1, 'inactive': 0, 'users': 0, 'admins': 1},
  'catalog': {'movies': 0, 'series': 0, 'total': 0},
  'engagement': {
    'watchlist_total': 0,
    'favorites': 0,
    'watched': 0,
    'to_watch': 0,
    'history_total': 0,
  },
  'signups_by_day': _days(30, {}),
  'signups_last_7_days': 0,
  'signups_last_30_days': 0,
  'views_by_day': _days(14, {}),
  'watchlist_adds_by_day': _days(14, {}),
  'most_consulted': <Object>[],
  'most_favorited': <Object>[],
};

Future<void> _pumpView(
  WidgetTester tester,
  AdminStatistics stats, {
  Size size = const Size(1200, 2000),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(
        body: SingleChildScrollView(child: AdminStatisticsView(stats: stats)),
      ),
    ),
  );
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Ouvre l'écran ADMIN (ou USER) puis l'onglet « Statistiques ».
Future<List<String>> _openAdmin(
  WidgetTester tester,
  Future<http.Response> Function(http.Request) stats, {
  String role = 'ADMIN',
  Size size = const Size(1200, 1800),
  bool openTab = true,
  Future<void> Function()? then,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final calls = <String>[];
  final password = fakePassword();
  final token = fakeToken();
  await http.runWithClient(
    () async {
      final auth = AuthService();
      await auth.login('admin@example.test', password);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: AdminDashboardScreen(
            apiService: ApiService(),
            authService: auth,
          ),
        ),
      );
      await _frames(tester);
      if (openTab && role == 'ADMIN') {
        await tester.tap(find.text('Statistiques'));
        await _frames(tester);
      }
      if (then != null) await then();
    },
    () => MockClient((r) async {
      calls.add('${r.method} ${r.url.path}');
      final p = r.url.path;
      if (p.endsWith('/auth/login')) {
        return _json({
          'access_token': token,
          'user': {'id': 1, 'email': 'admin@example.test', 'role': role},
        });
      }
      if (p.endsWith('/admin/statistics')) return stats(r);
      if (p.endsWith('/admin/overview')) return _json(<String, Object>{});
      return _json(<Object>[]);
    }),
  );
  return calls;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });

  test('le modèle lit les valeurs exactes du serveur', () {
    final s = AdminStatistics.fromJson(_payload());
    expect(s.users.total, 42);
    expect(s.users.users + s.users.admins, 42);
    expect(s.catalog.total, 1000);
    expect(s.engagement.favorites, 21);
    expect(s.signupsByDay.length, 30);
    expect(s.signupsLast7Days, 4);
    expect(s.mostFavorited.single.isSeries, isTrue);
  });

  testWidgets('la vue affiche cartes, légendes des graphes et classements', (
    tester,
  ) async {
    await _pumpView(tester, AdminStatistics.fromJson(_payload()));
    expect(find.text('42'), findsWidgets);
    expect(find.text('Comptes USER'), findsOneWidget);
    expect(find.text('Administrateurs'), findsOneWidget);
    expect(find.text('Titres au catalogue'), findsOneWidget);
    expect(find.text('21'), findsOneWidget); // favoris
    expect(find.text('77'), findsOneWidget); // consultations
    expect(find.text('900 · 90 %'), findsOneWidget);
    expect(find.text('100 · 10 %'), findsOneWidget);
    expect(find.text('39 · 93 %'), findsOneWidget);
    expect(find.textContaining('4 sur 7 jours'), findsOneWidget);
    expect(find.text('Film Alpha'), findsOneWidget);
    expect(find.text('Série Beta · Série'), findsOneWidget);
    expect(find.text('9 utilisateurs'), findsOneWidget);
  });

  testWidgets(
    'sans aucune donnée : zéros réels et messages vides, pas de graphique inventé',
    (tester) async {
      await _pumpView(tester, AdminStatistics.fromJson(_emptyPayload()));
      expect(
        find.text('Aucune donnée.'),
        findsOneWidget,
      ); // catalogue vide (l'admin existe)
      expect(find.textContaining('Aucune inscription'), findsOneWidget);
      expect(find.textContaining('Aucune consultation'), findsWidgets);
      expect(find.text('Aucun favori enregistré.'), findsOneWidget);
    },
  );

  testWidgets('la vue tient sur 320 px et 390 px sans débordement', (
    tester,
  ) async {
    for (final size in const [Size(320, 2600), Size(390, 2600)]) {
      await _pumpView(tester, AdminStatistics.fromJson(_payload()), size: size);
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('l’onglet charge et affiche les statistiques, API disponible', (
    tester,
  ) async {
    final calls = await _openAdmin(tester, (r) async => _json(_payload()));
    expect(calls.where((c) => c == 'GET /api/admin/statistics').length, 1);
    expect(find.text('API disponible'), findsOneWidget);
    expect(find.text('Comptes USER'), findsOneWidget);
    expect(find.textContaining('Statistiques actualisées à'), findsOneWidget);
  });

  testWidgets(
    'une erreur serveur affiche « Réessayer » ; la relance recharge les chiffres',
    (tester) async {
      var fail = true;
      await _openAdmin(
        tester,
        (r) async => fail ? _json({'detail': 'x'}, 500) : _json(_payload()),
        then: () async {
          expect(find.text('Données indisponibles'), findsOneWidget);
          expect(find.text('Réessayer'), findsOneWidget);
          expect(find.text('Comptes USER'), findsNothing);
          fail = false;
          await tester.tap(find.text('Réessayer'));
          await _frames(tester);
          expect(find.text('Comptes USER'), findsOneWidget);
          expect(find.text('API disponible'), findsOneWidget);
        },
      );
    },
  );

  testWidgets(
    'pendant le chargement l’onglet montre un indicateur sans bloquer les autres onglets',
    (tester) async {
      final slow = Completer<http.Response>();
      await _openAdmin(tester, (r) => slow.future);
      expect(find.text('Actualisation…'), findsOneWidget);
      await tester.tap(find.text('Utilisateurs & Rôles'));
      await _frames(tester);
      expect(
        find.text('Promouvoir ADMIN'),
        findsNothing,
      ); // liste vide simulée, mais l'onglet répond
      expect(find.byType(TabBarView), findsOneWidget);
      slow.complete(_json(_payload()));
      await tester.pump();
    },
  );

  testWidgets(
    'un utilisateur non ADMIN n’obtient aucun accès et aucune requête de statistiques',
    (tester) async {
      final calls = await _openAdmin(
        tester,
        (r) async => _json(_payload()),
        role: 'USER',
      );
      expect(find.textContaining('Accès refusé'), findsOneWidget);
      expect(calls.where((c) => c.contains('/admin/')), isEmpty);
    },
  );

  testWidgets('les onglets ADMIN existants sont conservés', (tester) async {
    await _openAdmin(tester, (r) async => _json(_payload()), openTab: false);
    for (final tab in [
      'Vue d’ensemble',
      'Statistiques',
      'Catalogue & TMDb',
      'Utilisateurs & Rôles',
    ]) {
      expect(find.text(tab), findsOneWidget);
    }
  });
}
