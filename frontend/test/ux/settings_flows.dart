part of '../ux_test.dart';

void _mixGenresStreamingOptionalSettings() {
  testWidgets(
    'Mix, genres, streaming, optional settings and reset remain usable',
    (tester) async {
      viewport(tester, 1440, 1000);
      SharedPreferences.setMockInitialValues({
        ThemeController.preferenceKey: 'light',
      });
      SharedPreferences.resetStatic();
      final requests = <http.Request>[];
      await http.runWithClient(
        () async {
          await _buildAMix(tester, requests);
          await _applyAndResetSettings(tester, requests);
          await _filterByPlatform(tester, requests);
          await _changeGenreThenClear(tester, requests);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient((r) async {
          requests.add(r);
          return respond(r);
        }),
      );
    },
  );
}

Future<void> _buildAMix(
  WidgetTester tester,
  List<http.Request> requests,
) async {
  await openWithFirstFilm(tester);
  await tapVisible(
    tester,
    find.widgetWithText(PosterPickTile, 'Deuxième film'),
  );
  expect(find.text('MIX DE 2 FILMS'), findsOneWidget);
  final payload = _lastRecommendation(requests);
  expect(payload['movie_ids'], [1, 2]);
}

Future<void> _applyAndResetSettings(
  WidgetTester tester,
  List<http.Request> requests,
) async {
  await tapVisible(tester, find.text('Affiner ma sélection (facultatif)'));
  expect(find.byType(Slider), findsNWidgets(6));
  await tapVisible(tester, find.text('3 films'));
  expect(find.text('APPLIQUER LES RÉGLAGES'), findsOneWidget);
  await tapVisible(tester, find.text('APPLIQUER LES RÉGLAGES'));
  expect((_lastRecommendation(requests))['top_n'], 3);
  await tapVisible(tester, find.text('Ambiance Pure'));
  tester.widget<Slider>(find.byType(Slider).last).onChanged!(0.8);
  await frames(tester);
  await tapVisible(tester, find.byTooltip('Réinitialiser les réglages'));
  await tapVisible(tester, find.text('APPLIQUER LES RÉGLAGES'));
  final reset = _lastRecommendation(requests);
  expect(reset['top_n'], 5);
  expect(reset['discovery_slider'], 0.3);
  expect(reset['weights'], {
    'atmosphere': 1.5,
    'visual': 1.2,
    'genre': 1.0,
    'era': 0.5,
    'pacing': 0.8,
  });
}

Future<void> _filterByPlatform(
  WidgetTester tester,
  List<http.Request> requests,
) async {
  await tapVisible(tester, find.text('Netflix'));
  expect((_lastRecommendation(requests))['provider'], 'Netflix');
  await tapVisible(tester, find.widgetWithText(ChoiceChip, 'Tous'));
  expect((_lastRecommendation(requests)).containsKey('provider'), isFalse);
}

Future<void> _changeGenreThenClear(
  WidgetTester tester,
  List<http.Request> requests,
) async {
  await tapVisible(tester, find.byType(DropdownButtonFormField<String>));
  await tester.tap(find.text('Drama').last);
  await frames(tester);
  expect(
    requests.any((r) => r.url.queryParameters['genre'] == 'Drama'),
    isTrue,
  );
  expect(find.widgetWithText(PosterPickTile, 'Deuxième film'), findsNothing);
  expect(find.text('MIX DE 2 FILMS'), findsOneWidget);
  await tapVisible(tester, find.text('Tout effacer'));
  expect(find.byType(ReferenceCard), findsNothing);
  expect(find.byType(RecommendationCard), findsNothing);
}

Map _lastRecommendation(List<http.Request> requests) {
  final request = requests.lastWhere((r) => r.url.path.endsWith('/recommend'));
  return jsonDecode(request.body) as Map;
}
