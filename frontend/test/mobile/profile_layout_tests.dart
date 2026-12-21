part of '../mobile_layout_test.dart';

void _identiteEtWatchlist(Size size) {
  final label = '${size.width.toInt()}x${size.height.toInt()}';
  for (final name in [longName, unbrokenName]) {
    profileTest(
      'carte d’identité avec un nom long ($label, ${name.substring(0, 10)})',
      (tester, backend) async {
        await openProfile(tester, size);
        expectInside(
          tester,
          find.byWidgetPredicate((w) => w is Text && w.data == name),
          size,
        );
        expectInside(tester, find.text('ADMIN'), size);
        expectInside(tester, find.text(longEmail), size);
      },
      name: name,
      role: 'ADMIN',
    );
  }
  profileTest('Watchlist : titre lisible et actions dessous ($label)', (
    tester,
    backend,
  ) async {
    await openProfile(tester, size, tab: 'Watchlist');
    final title = find.text(longTitle);
    expect(tester.getSize(title).width, greaterThan(150));
    for (final action in [
      find.byType(DropdownButton<String>),
      find.byTooltip('Ouvrir les détails'),
      find.byTooltip('Retirer de la Watchlist'),
    ]) {
      expectInside(tester, action, size);
      expect(
        tester.getTopLeft(action).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(title).dy),
      );
    }

    await tester.tap(find.byType(DropdownButton<String>));
    await frames(tester);
    await tester.tap(find.text('Vu').last);
    await frames(tester);
    expect(
      backend.calls.any((c) => c.startsWith('PATCH ')),
      isTrue,
      reason: '${backend.calls}',
    );

    // Le titre est passé dans « Déjà vus » : sur un petit écran, il faut défiler jusqu'à lui.
    // Le message de confirmation (avec « Annuler ») disparaît seul, puis on retire le titre.
    await tester.pump(const Duration(seconds: 6));
    await frames(tester);
    final remove = find.byTooltip('Retirer de la Watchlist');
    if (remove.evaluate().isEmpty) {
      await tester.dragUntilVisible(
        remove,
        find.byType(ListView).first,
        const Offset(0, -200),
      );
    }
    await tester.ensureVisible(remove);
    await frames(tester);
    await tester.tap(find.byTooltip('Retirer de la Watchlist'));
    await frames(tester);
    expect(backend.calls.any((c) => c.startsWith('DELETE ')), isTrue);
    // Le film disparaît réellement de l'écran.
    expect(find.byTooltip('Retirer de la Watchlist'), findsNothing);
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(find.textContaining('retiré de votre Watchlist'), findsOneWidget);
  });
}

void _retraitEtHistorique(Size size) {
  final label = '${size.width.toInt()}x${size.height.toInt()}';
  testWidgets('un retrait refusé conserve le film ($label)', (tester) async {
    final backend = Backend(removalFails: true);
    await http.runWithClient(() async {
      await openProfile(tester, size, tab: 'Watchlist');
      await tester.tap(find.byTooltip('Retirer de la Watchlist'));
      await frames(tester);
      expect(backend.calls.any((c) => c.startsWith('DELETE ')), isTrue);
      expect(find.text(longTitle), findsOneWidget);
      expect(
        find.textContaining('Le serveur a rencontré').hitTestable(),
        findsOneWidget,
      );
      final button = find.widgetWithIcon(IconButton, Icons.delete_outline);
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
    }, () => MockClient(backend.call));
  });
  profileTest('Récemment vus : titre et bouton lisibles ($label)', (
    tester,
    backend,
  ) async {
    await openProfile(tester, size, tab: 'Récemment vus');
    final title = find.text(historyTitle);
    final button = find.text('Effacer l’historique');
    expect(tester.getSize(title).width, greaterThan(200));
    expectInside(tester, title, size);
    expectInside(tester, button, size);
    // La liste reste visible sous l'en-tête.
    final item = find.textContaining(longTitle);
    expect(tester.getTopLeft(item).dy, lessThan(size.height));

    await tester.tap(button);
    await frames(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
  });
}

void _testsParTelephone(Size size) {
  _identiteEtWatchlist(size);
  _retraitEtHistorique(size);
}

void _profilSurTelephoneTests() {
  for (final size in phones) {
    _testsParTelephone(size);
  }
  profileTest('la disposition bureau est conservée', (tester, backend) async {
    await openProfile(tester, desktop, tab: 'Watchlist');
    expect(
      tester.getTopLeft(find.byType(DropdownButton<String>)).dx,
      greaterThanOrEqualTo(tester.getTopRight(find.text(longTitle)).dx),
    );

    final tab = find.text('Récemment vus');
    await tester.tap(tab);
    await frames(tester);
    expect(
      tester.getTopLeft(find.text('Effacer l’historique')).dx,
      greaterThan(tester.getTopRight(find.text(historyTitle)).dx),
    );
  });
}
