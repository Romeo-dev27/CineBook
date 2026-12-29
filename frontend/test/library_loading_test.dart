import 'dart:async';

import 'package:cinebook_frontend/screens/movie_library_screen.dart';
import 'package:cinebook_frontend/services/api_service.dart';
import 'package:cinebook_frontend/services/auth_service.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'series_test.dart' show json, title;

/// Bibliothèque : requêtes simultanées, et total non redemandé par « Charger plus de titres ».
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('la bibliothèque lance ses requêtes ensemble', (tester) async {
    final started = <String>[];
    final server = Completer<void>(); // aucune réponse avant la fin de la vérification
    var pageSize = 0;

    http.Response answer(Uri url) {
      final path = url.path;
      if (path.endsWith('/genres')) return json([{'name': 'Drama'}]);
      if (path.endsWith('/tags')) return json([{'name': 'dark'}]);
      if (path.endsWith('/count')) return json({'total': 500, 'filtered': 500});
      final skip = int.parse(url.queryParameters['skip']!);
      pageSize = int.parse(url.queryParameters['limit']!);
      return json([
        for (var i = 0; i < pageSize; i++) title(skip + i + 1, 'Film ${skip + i}'),
      ]);
    }

    await http.runWithClient(
      () async {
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
        await tester.pump();
        String last(String path) => path.split('/').last;
        expect(started.map(last).toSet(), {'genres', 'tags', 'count', 'movies'});

        server.complete();
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        started.clear();
        await tester.tap(find.text('Charger plus de titres'));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(started.map(last), ['movies']); // pas de nouveau « count »
        final grid = tester.widget<GridView>(find.byType(GridView));
        expect(
          (grid.childrenDelegate as SliverChildBuilderDelegate).childCount,
          pageSize * 2,
        );
      },
      () => MockClient((request) async {
        started.add(request.url.path);
        await server.future;
        return answer(request.url);
      }),
    );
  });
}
