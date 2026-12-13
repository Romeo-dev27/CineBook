part of '../ux_test.dart';

void _clearingASelectionInvalidatesAn() {
  testWidgets('Clearing a selection invalidates an in-flight recommendation', (
    tester,
  ) async {
    viewport(tester, 1440);
    final delayed = Completer<http.Response>();
    http.Request? pending;
    await http.runWithClient(
      () async {
        await openWithFirstFilm(tester);
        await tapVisible(
          tester,
          find.byTooltip('Retirer ce film de référence'),
        );
        delayed.complete(respond(pending!));
        await frames(tester);
        expect(find.byType(RecommendationCard), findsNothing);
        expect(find.text('Tes découvertes apparaîtront ici'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient((r) {
        if (r.url.path.endsWith('/recommend')) {
          pending = r;
          return delayed.future;
        }
        return Future.value(respond(r));
      }),
    );
  });
}

void _allWeightsAtZeroClear() {
  testWidgets(
    'All weights at zero clear stale results and block the API request',
    (tester) async {
      viewport(tester, 1440, 1000);
      var recommendCalls = 0;
      await http.runWithClient(
        () async {
          await openWithFirstFilm(tester);
          expect(find.byType(RecommendationCard), findsOneWidget);
          expect(recommendCalls, 1);

          await openSettingsAndZeroWeights(tester);
          expect(find.byType(RecommendationCard), findsNothing);
          expect(find.text('Aucun critère actif'), findsOneWidget);

          await tapVisible(tester, find.text('APPLIQUER LES RÉGLAGES'));
          expect(
            find.descendant(
              of: find.byType(SnackBar),
              matching: find.text(zeroWeightsMessage),
            ),
            findsOneWidget,
          );
          expect(recommendCalls, 1);

          // Un seul critère réactivé suffit pour relancer une recherche.
          tester.widget<Slider>(find.byType(Slider).first).onChanged!(1.0);
          await frames(tester);
          expect(find.text('Aucun critère actif'), findsNothing);
          await tapVisible(tester, find.text('APPLIQUER LES RÉGLAGES'));
          expect(recommendCalls, 2);
          expect(find.byType(RecommendationCard), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient((r) async {
          if (r.url.path.endsWith('/recommend')) recommendCalls++;
          return respond(r);
        }),
      );
    },
  );
}

void _allWeightsAtZeroInvalidate() {
  testWidgets('All weights at zero invalidate an in-flight recommendation', (
    tester,
  ) async {
    viewport(tester, 1440, 1000);
    final delayed = Completer<http.Response>();
    http.Request? pending;
    await http.runWithClient(
      () async {
        await openWithFirstFilm(tester);
        expect(find.text('RECHERCHE EN COURS…'), findsOneWidget);
        await openSettingsAndZeroWeights(tester);
        expect(find.text('RECHERCHE EN COURS…'), findsNothing);
        delayed.complete(respond(pending!));
        await frames(tester);
        expect(find.byType(RecommendationCard), findsNothing);
        expect(find.text('Aucun critère actif'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient((r) {
        if (r.url.path.endsWith('/recommend')) {
          pending = r;
          return delayed.future;
        }
        return Future.value(respond(r));
      }),
    );
  });
}

void _aBusinessMessage() {
  for (final (label, detail, expected) in [
    (
      'a business message',
      'La somme des pondérations doit être strictement positive.',
      'La somme des pondérations doit être strictement positive.',
    ),
    (
      'a validation list',
      [
        {
          'loc': ['body', 'weights'],
          'msg': 'Input error',
          'type': 'value',
        },
      ],
      'Erreur lors du calcul',
    ),
  ]) {
    testWidgets('HTTP 422 with $label is displayed and can be retried', (
      tester,
    ) async {
      viewport(tester, 1440, 1000);
      var reject = true;
      await http.runWithClient(
        () async {
          await openWithFirstFilm(tester);
          expect(
            find.text('Erreur moteur de recommandation : $expected'),
            findsOneWidget,
          );
          expect(find.byType(RecommendationCard), findsNothing);
          expect(find.text('RECHERCHE EN COURS…'), findsNothing);
          reject = false;
          await tapVisible(tester, find.text('RÉESSAYER'));
          expect(find.byType(RecommendationCard), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        () => MockClient(
          (r) async => r.url.path.endsWith('/recommend') && reject
              ? jsonResponse({'detail': detail}, 422)
              : respond(r),
        ),
      );
    });
  }
}
