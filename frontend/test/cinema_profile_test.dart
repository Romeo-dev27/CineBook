import 'dart:async';
import 'dart:convert';
import 'package:cinebook_frontend/models/cinema_profile.dart';
import 'package:cinebook_frontend/screens/user_profile_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/cinema_profile_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_credentials.dart';

// Profil cinématographique : modèle, vue (données, état vide) et onglet (chargement, erreur).
// Toutes les réponses sont simulées : aucun appel réseau réel.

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

Map<String, Object> _fullPayload() => {
  'watchlist_total': 5,
  'library': {'movies': 3, 'series': 2},
  'favorites': {'movies': 2, 'series': 1},
  'watched': {'movies': 1, 'series': 0},
  'to_watch': {'movies': 0, 'series': 1},
  'history': {'movies': 4, 'series': 3},
  'favorite_genres': [
    {'name': 'Action', 'count': 2, 'percent': 66.7},
    {'name': 'Drame', 'count': 2, 'percent': 66.7},
  ],
  'favorites_preview': [
    _movie(1, 'Film Alpha'),
    _movie(2, 'Série Beta', type: 'tv'),
  ],
  'recent_history': [
    {
      'id': 1,
      'movie_id': 3,
      'viewed_at': '2026-01-02T10:00:00',
      'movie': _movie(3, 'Film Gamma'),
    },
  ],
};

Map<String, Object> _emptyPayload() => {
  'watchlist_total': 0,
  'library': {'movies': 0, 'series': 0},
  'favorites': {'movies': 0, 'series': 0},
  'watched': {'movies': 0, 'series': 0},
  'to_watch': {'movies': 0, 'series': 0},
  'history': {'movies': 0, 'series': 0},
  'favorite_genres': <Object>[],
  'favorites_preview': <Object>[],
  'recent_history': <Object>[],
};

Future<void> _pumpView(
  WidgetTester tester,
  CinemaProfile profile, {
  Size size = const Size(1000, 1600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(
        body: SingleChildScrollView(
          child: CinemaProfileView(
            profile: profile,
            onOpenDetails: (_) {},
            onOpenWatchlist: () {},
            onOpenHistory: () {},
          ),
        ),
      ),
    ),
  );
}

Future<void> _openCinemaTab(
  WidgetTester tester,
  Future<http.Response> Function(http.Request) handler,
) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final password = fakePassword();
  final token = fakeToken();
  await http.runWithClient(
    () async {
      final auth = AuthService();
      await auth.login('test@example.test', password);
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
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.tap(find.text('Mon cinéma'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    },
    () => MockClient((r) async {
      if (r.url.path.endsWith('/auth/login')) {
        return _json({
          'access_token': token,
          'user': {'id': 1, 'email': 'test@example.test', 'role': 'USER'},
        });
      }
      return handler(r);
    }),
  );
}

Future<http.Response> _backend(
  http.Request r,
  Object cinema, [
  int code = 200,
]) async {
  final p = r.url.path;
  if (p.endsWith('/profile/cinema')) return _json(cinema, code);
  if (p.endsWith('/genres') ||
      p.endsWith('/tags') ||
      p.endsWith('/profile/history')) {
    return _json(<Object>[]);
  }
  if (p.endsWith('/watchlist')) return _json(<Object>[]);
  if (p.endsWith('/profile')) {
    return _json({'id': 1, 'email': 'test@example.test', 'role': 'USER'});
  }
  return _json({'detail': 'Introuvable'}, 404);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
  });

  test('le modèle lit les chiffres exacts du serveur', () {
    final p = CinemaProfile.fromJson(_fullPayload());
    expect(p.favorites.movies, 2);
    expect(p.favorites.series, 1);
    expect(p.history.total, 7);
    expect(p.favoriteGenres.first.percent, 66.7);
    expect(p.favoritesPreview.length, 2);
    expect(p.recentHistory.single.movie.title, 'Film Gamma');
    expect(p.isEmpty, isFalse);
  });

  test('un profil vide est reconnu comme vide', () {
    expect(CinemaProfile.fromJson(_emptyPayload()).isEmpty, isTrue);
    expect(const CinemaProfile().isEmpty, isTrue);
  });

  testWidgets('la vue affiche cartes, genres, favoris et historique', (
    tester,
  ) async {
    await _pumpView(tester, CinemaProfile.fromJson(_fullPayload()));
    expect(find.text('Films favoris'), findsOneWidget);
    expect(find.text('Séries favorites'), findsOneWidget);
    expect(find.text('Fiches consultées'), findsOneWidget);
    expect(find.text('1 à regarder · 1 vu · 3 favoris'), findsOneWidget);
    expect(find.text('Ma bibliothèque'), findsOneWidget);
    expect(find.text('7'), findsOneWidget); // 4 films + 3 séries consultés
    expect(find.text('Action'), findsOneWidget);
    expect(find.text('2 · 67 %'), findsNWidgets(2));
    expect(find.text('Film Alpha'), findsOneWidget);
    expect(find.text('Série Beta'), findsOneWidget);
    expect(find.text('Film Gamma'), findsOneWidget);
    expect(find.text('Voir toute ma bibliothèque'), findsOneWidget);
  });

  testWidgets('la vue tient sur un petit téléphone sans débordement', (
    tester,
  ) async {
    for (final size in const [Size(320, 568), Size(390, 844)]) {
      await _pumpView(
        tester,
        CinemaProfile.fromJson(_fullPayload()),
        size: size,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Films favoris'), findsOneWidget);
    }
  });

  testWidgets('la vue sans aucune donnée explique quoi faire', (tester) async {
    await _pumpView(tester, CinemaProfile.fromJson(_emptyPayload()));
    expect(
      find.text('Votre profil cinématographique est vide'),
      findsOneWidget,
    );
    expect(find.text('Films favoris'), findsNothing);
  });

  testWidgets(
    'sans favori mais avec de l’historique : message sur les genres',
    (tester) async {
      final payload = _fullPayload()
        ..['favorites'] = {'movies': 0, 'series': 0}
        ..['favorite_genres'] = <Object>[]
        ..['favorites_preview'] = <Object>[];
      await _pumpView(tester, CinemaProfile.fromJson(payload));
      expect(find.textContaining('Marquez des titres comme'), findsOneWidget);
      expect(find.text('Aucun favori pour le moment.'), findsOneWidget);
    },
  );

  testWidgets('l’onglet affiche les statistiques reçues du serveur', (
    tester,
  ) async {
    await _openCinemaTab(tester, (r) => _backend(r, _fullPayload()));
    expect(find.text('Films favoris'), findsOneWidget);
    expect(find.text('Film Alpha'), findsOneWidget);
  });

  testWidgets('l’onglet gère un nouvel utilisateur sans donnée', (
    tester,
  ) async {
    await _openCinemaTab(tester, (r) => _backend(r, _emptyPayload()));
    expect(
      find.text('Votre profil cinématographique est vide'),
      findsOneWidget,
    );
  });

  testWidgets(
    'une erreur serveur est signalée avec « Réessayer », sans faux zéros',
    (tester) async {
      await _openCinemaTab(tester, (r) => _backend(r, {'detail': 'x'}, 500));
      expect(
        find.textContaining('Profil cinématographique non chargé'),
        findsOneWidget,
      );
      expect(find.text('Réessayer'), findsOneWidget);
      expect(find.text('Films favoris'), findsNothing);
    },
  );

  testWidgets(
    'des statistiques lentes ne bloquent pas le reste de l’Espace Personnel',
    (tester) async {
      final slow = Completer<http.Response>();
      await _openCinemaTab(tester, (r) {
        if (r.url.path.endsWith('/profile/cinema')) return slow.future;
        return _backend(r, _fullPayload());
      });
      // L'onglet « Mon cinéma » patiente avec son propre indicateur...
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      // ... mais les autres onglets sont déjà utilisables.
      await tester.tap(find.text('Watchlist'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.textContaining('Votre Watchlist est vide'), findsOneWidget);
      slow.complete(_json(_fullPayload()));
      await tester.pump();
    },
  );
}
