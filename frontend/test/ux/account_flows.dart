part of '../ux_test.dart';

void _savingRequiresLoginAndThe() {
  testWidgets('Saving requires login and the saved film can be removed', (
    tester,
  ) async {
    viewport(tester, 390, 900);
    SharedPreferences.setMockInitialValues({
      ThemeController.preferenceKey: 'light',
    });
    SharedPreferences.resetStatic();
    final requests = <http.Request>[];
    await http.runWithClient(() async {
      await _askToSaveAsGuest(tester, requests);
      await _signInAndSave(tester, requests);
      await _removeFromDrawer(tester, requests);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => MockClient((r) async => _savingBackend(requests, r)));
  });
}

Future<void> _askToSaveAsGuest(
  WidgetTester tester,
  List<http.Request> requests,
) async {
  await openWithFirstFilm(tester);
  await tapVisible(tester, find.text('VOIR MA SÉLECTION'));
}

Future<void> _signInAndSave(
  WidgetTester tester,
  List<http.Request> requests,
) async {
  await tapVisible(tester, find.byTooltip('Ajouter à la watchlist'));
  expect(find.byType(AuthDialog), findsOneWidget);
  expect(
    requests.where(
      (r) => r.method == 'POST' && r.url.path.endsWith('/watchlist'),
    ),
    isEmpty,
  );
  await tester.tap(find.text('Continuer sans compte'));
  await frames(tester);
  expect(find.byType(RecommendationCard), findsOneWidget);
  await tapVisible(tester, find.byTooltip('Ajouter à la watchlist'));
  await tester.enterText(
    find.widgetWithText(TextField, 'Adresse Email'),
    'ux@example.test',
  );
  await tester.enterText(
    find.widgetWithText(TextField, 'Mot de passe (8 caractères min)'),
    testPassword,
  );
  await tapVisible(tester, find.text('SE CONNECTER'));
  expect(find.byTooltip('Watchlist (1)'), findsOneWidget);
  final saved = requests.singleWhere(
    (r) => r.method == 'POST' && r.url.path.endsWith('/watchlist'),
  );
  expect(jsonDecode(saved.body)['movie_id'], 3);
  expect(saved.headers['authorization'], 'Bearer $_uxToken');
}

Future<void> _removeFromDrawer(
  WidgetTester tester,
  List<http.Request> requests,
) async {
  await tester.tap(find.byTooltip('Watchlist (1)'));
  await frames(tester);
  expect(
    find.descendant(
      of: find.byType(Drawer),
      matching: find.text('Film découvert'),
    ),
    findsOneWidget,
  );
  await tapVisible(
    tester,
    find.descendant(
      of: find.byType(Drawer),
      matching: find.byTooltip('Retirer de la watchlist'),
    ),
  );
  expect(find.text('Votre Watchlist est vide'), findsOneWidget);
  expect(
    requests.any(
      (r) => r.method == 'DELETE' && r.url.path.endsWith('/watchlist/3'),
    ),
    isTrue,
  );
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox.shrink());
}

http.Response _savingBackend(List<http.Request> requests, http.Request r) {
  requests.add(r);
  if (r.method == 'POST' && r.url.path.endsWith('/watchlist')) {
    return jsonResponse({
      'id': 1,
      'movie_id': 3,
      'status': 'to_watch',
      'movie': {...movies.first, 'id': 3, 'title': 'Film découvert'},
    }, 201);
  }
  if (r.method == 'DELETE' && r.url.path.endsWith('/watchlist/3')) {
    return jsonResponse({'ok': true});
  }
  return respond(r);
}
