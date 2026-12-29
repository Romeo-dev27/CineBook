part of '../reliability_test.dart';

void _historiqueEnEchec() {
  testWidgets('un historique en échec n’est pas un historique vide', (
    tester,
  ) async {
    viewport(tester);
    final backend = Backend();
    var fail = true;
    await withClient(
      (r) async => fail && r.url.path.endsWith('/profile/history')
          ? json_({'detail': 'x'}, 500)
          : backend(r),
      () async {
        await tester.pumpWidget(profile(await signedIn()));
        await frames(tester);
        await tester.tap(find.text('Récemment vus'));
        await frames(tester);
        await frames(tester);
        const empty = 'Aucune fiche de film consultée récemment.';
        expect(find.textContaining('Historique non chargé'), findsOneWidget);
        expect(find.text(empty), findsNothing);
        fail = false;
        await tester.tap(find.text('Réessayer'));
        await frames(tester);
        expect(find.text(empty), findsOneWidget);
        expect(find.textContaining('Historique non chargé'), findsNothing);
      },
    );
  });
}

void _retraitRefuseResteVisible() {
  testWidgets('un retrait refusé reste visible et le film reste listé', (
    tester,
  ) async {
    viewport(tester);
    final backend = Backend();
    var fail = true;
    await withClient(
      (r) async {
        if (r.method == 'DELETE') {
          return fail ? json_({'detail': 'x'}, 500) : json_({'ok': true});
        }
        if (r.url.path.endsWith('/watchlist')) {
          return json_([watchlistItem(7)]);
        }
        return backend(r);
      },
      () async {
        final auth = await signedIn();
        await tester.pumpWidget(profile(auth));
        await frames(tester);
        await tester.tap(find.text('Watchlist'));
        await frames(tester);
        await frames(tester);
        await tester.tap(find.byTooltip('Retirer de la Watchlist'));
        await frames(tester);
        expect(find.textContaining('Le serveur a rencontré'), findsOneWidget);
        expect(auth.watchlistedMovieIds, {7});
        expect(find.byTooltip('Retirer de la Watchlist'), findsOneWidget);
        fail = false;
        await tester.tap(find.byTooltip('Retirer de la Watchlist'));
        await frames(tester);
        await frames(tester);
        expect(auth.watchlist, isEmpty);
        expect(
          find.textContaining('retiré de votre Watchlist'),
          findsOneWidget,
        );
      },
    );
  });
}

void _suggestionsWatchlistSignalees() {
  testWidgets('les suggestions « Watchlist » signalent leur origine', (
    tester,
  ) async {
    viewport(tester);
    final backend = Backend();
    final sent = <Map<String, dynamic>>[];
    await withClient(
      (r) async {
        if (r.url.path.endsWith('/watchlist')) {
          return json_([watchlistItem(1), watchlistItem(2)]);
        }
        if (r.url.path.endsWith('/recommend')) {
          sent.add(jsonDecode(r.body) as Map<String, dynamic>);
          return json_({'detail': 'x'}, 500);
        }
        return backend(r);
      },
      () async {
        final auth = await signedIn();
        await auth.refreshWatchlist();
        await tester.pumpWidget(
          app(
            WatchlistSuggestionsScreen(
              apiService: ApiService(),
              authService: auth,
              onAddToMix: (_) {},
              onOpenDetails: (_) {},
              onOpenLibrary: () {},
              onOpenWatchlist: () {},
            ),
          ),
        );
        await frames(tester);
        expect(sent.last['from_watchlist'], isTrue);
        expect(sent.last['movie_ids'], [1, 2]);
      },
    );
  });
}

void _watchlistNonChargee() {
  testWidgets('une Watchlist non chargée n’est pas présentée comme vide', (
    tester,
  ) async {
    viewport(tester);
    final backend = Backend();
    await withClient(
      (r) async => r.url.path.endsWith('/watchlist')
          ? json_({'detail': 'x'}, 500)
          : backend(r),
      () async {
        await tester.pumpWidget(
          app(
            WatchlistSuggestionsScreen(
              apiService: ApiService(),
              authService: await signedIn(),
              onAddToMix: (_) {},
              onOpenDetails: (_) {},
              onOpenLibrary: () {},
              onOpenWatchlist: () {},
            ),
          ),
        );
        await frames(tester);
        expect(find.textContaining('n’a pas pu être chargée'), findsOneWidget);
        expect(find.textContaining('Ajoutez un film'), findsNothing);
      },
    );
  });
}

void _profilWatchlistEtBibliothequePagination() {
  testWidgets('pagination en échec : films conservés, relance sans doublon', (
    tester,
  ) async {
    viewport(tester);
    final backend = Backend();
    var fail = true;
    int? pageSize;
    await withClient(
      (r) async {
        if (r.url.path.endsWith('/movies/count')) {
          return json_({'total': 100, 'filtered': 100});
        }
        if (!r.url.path.endsWith('/movies')) return backend(r);
        final skip = int.parse(r.url.queryParameters['skip']!);
        pageSize = int.parse(r.url.queryParameters['limit']!);
        if (skip > 0 && fail) return json_({'detail': 'x'}, 500);
        // La page suivante recouvre d'un film la précédente.
        final start = skip == 0 ? 1 : skip;
        return json_([for (var i = 0; i < pageSize!; i++) movie(start + i)]);
      },
      () async {
        await tester.pumpWidget(
          app(
            MovieLibraryScreen(
              apiService: ApiService(),
              authService: AuthService(),
              onOpenDetails: (_) {},
              onOpenHome: () {},
              onOpenWatchlist: () {},
            ),
          ),
        );
        await frames(tester);
        int shown() =>
            (tester.widget<GridView>(find.byType(GridView)).childrenDelegate
                    as SliverChildBuilderDelegate)
                .childCount!;
        expect(shown(), pageSize);
        await tester.tap(find.text('Charger plus de titres'));
        await frames(tester);
        expect(shown(), pageSize);
        expect(find.textContaining('La suite n’a pas pu'), findsOneWidget);
        fail = false;
        await tester.tap(find.text('Réessayer de charger la suite'));
        await frames(tester);
        expect(shown(), pageSize! * 2 - 1);
        expect(find.textContaining('La suite n’a pas pu'), findsNothing);
      },
    );
  });
}

void _profilWatchlistEtBibliothequeTests() {
  _historiqueEnEchec();
  _retraitRefuseResteVisible();
  _watchlistNonChargee();
  _suggestionsWatchlistSignalees();
  _profilWatchlistEtBibliothequePagination();
}
