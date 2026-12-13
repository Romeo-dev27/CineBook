part of '../landscape_test.dart';

void _listeUtilisableEtActionsAccessibles(Size size) {
  screenTest('liste utilisable et actions accessibles (${label(size)})', (
    tester,
    backend,
  ) async {
    await openDrawer(tester, size);
    expect(tester.getSize(drawerScroll).height, greaterThan(200));

    final remove = find.byTooltip('Retirer de la watchlist').first;
    await reach(tester, remove, drawerScroll);
    expect(find.text(firstTitle), findsOneWidget);
    await tester.tap(remove);
    await frames(tester);
    expect(backend.calls.any((c) => c.startsWith('DELETE ')), isTrue);
    // Le film disparaît réellement du panneau.
    expect(find.text(firstTitle), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(Drawer), findsOneWidget);

    await reach(tester, find.text('Film 5'), drawerScroll);
    expect(find.text('Film 5').hitTestable(), findsOneWidget);
    for (final action in ['Mon Profil', 'Administration']) {
      await reach(tester, find.text(action), drawerScroll);
      expect(find.text(action).hitTestable(), findsOneWidget);
    }
    await reach(tester, find.text('Se déconnecter'), drawerScroll);
    expect(find.byTooltip('Fermer la Watchlist').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Se déconnecter'));
    await frames(tester);
    expect(find.byType(Drawer), findsNothing);
  });
  screenTest('suggestions et « Recommander » fonctionnent (${label(size)})', (
    tester,
    backend,
  ) async {
    await openDrawer(tester, size);
    final recommend = find.text('Recommander').first;
    await reach(tester, recommend, drawerScroll);
    await tester.tap(recommend);
    await frames(tester);
    expect(selected, [1]);

    await openDrawer(tester, size);
    await tester.tap(find.text('Suggestions pour ma Watchlist'));
    await frames(tester);
    expect(suggestions, 1);
  });
  screenTest('Watchlist vide (${label(size)})', (tester, backend) async {
    await openDrawer(tester, size);
    final empty = find.text('Votre Watchlist est vide');
    await reach(tester, empty, drawerScroll);
    expect(empty.hitTestable(), findsOneWidget);
    await reach(tester, find.text('Se déconnecter'), drawerScroll);
  }, watchlistSize: 0);
}

void _visiteurSansCompte(Size size) {
  screenTest('visiteur sans compte (${label(size)})', (tester, backend) async {
    await openDrawer(tester, size, signedIn: false);
    final button = find.text('Continuer sans compte');
    await reach(
      tester,
      button,
      find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(SingleChildScrollView),
      ),
    );
    await tester.tap(button);
    await frames(tester);
    expect(find.byType(Drawer), findsNothing);
  });
}

void _listeEnPaysage(Size size) {
  _listeUtilisableEtActionsAccessibles(size);
  _visiteurSansCompte(size);
}

void _panneauWatchlistTests() {
  for (final size in [...landscape, ...portrait]) {
    screenTest('un retrait refusé conserve le film (${label(size)})', (
      tester,
      backend,
    ) async {
      await openDrawer(tester, size);
      final remove = find.byTooltip('Retirer de la watchlist').first;
      if (size.height < 500) {
        await reach(tester, remove, drawerScroll);
      }
      await tester.tap(remove);
      await frames(tester);
      expect(backend.calls.any((c) => c.startsWith('DELETE ')), isTrue);
      // Panneau toujours ouvert, film toujours affiché.
      expect(find.byType(Drawer), findsOneWidget);
      expect(find.text(firstTitle), findsOneWidget);
      // Un seul message, réellement visible : au premier plan et dans le
      // panneau, pas seulement présent dans l'arbre.
      expect(find.byType(SnackBar), findsOneWidget);
      final message = find.text(removalError);
      expect(message.hitTestable(), findsOneWidget);
      final panel = tester.getRect(find.byType(Drawer));
      final text = tester.getRect(message);
      expect(panel.contains(text.topLeft), isTrue, reason: '$text $panel');
      expect(panel.contains(text.bottomRight), isTrue);
      expect((Offset.zero & size).contains(text.bottomRight), isTrue);

      // Même durée qu'avant (4 s par défaut), puis disparition.
      await tester.pump(const Duration(seconds: 2));
      expect(message, findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await frames(tester);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(Drawer), findsOneWidget);
    }, removalFails: true);
  }
  for (final size in landscape) {
    _listeEnPaysage(size);
  }
  for (final size in portrait) {
    screenTest(
      'en portrait les actions restent fixes en bas (${label(size)})',
      (tester, backend) async {
        await openDrawer(tester, size);
        expect(drawerScroll, findsNothing);
        expect(find.text('Se déconnecter').hitTestable(), findsOneWidget);
        final list = find.descendant(
          of: find.byType(Drawer),
          matching: find.byType(ListView),
        );
        expect(tester.getSize(list).height, greaterThan(150));

        await tester.tap(find.byTooltip('Retirer de la watchlist').first);
        await frames(tester);
        expect(find.text(firstTitle), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        await reach(tester, find.text('Film 5'), list);
        expect(find.text('Se déconnecter').hitTestable(), findsOneWidget);
      },
    );
  }
}
