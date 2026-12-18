part of '../reliability_test.dart';

void _reveilDuServeurServeurDisponible() {
  testWidgets('serveur disponible : ni bannière ni requête en double', (
    tester,
  ) async {
    viewport(tester);
    final backend = Backend();
    final log = <String>[];
    await withClient(
      (r) {
        log.add(r.url.path);
        return backend(r);
      },
      () async {
        await tester.pumpWidget(const CineBookApp());
        await elapse(tester, 10);
        expect(waking, findsNothing);
        expect(down, findsNothing);
        for (final path in ['/health', '/movies', '/movies/count', '/genres']) {
          expect(count(log, path), 1, reason: path);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}

void _reveilDuServeurReveilApres() {
  testWidgets('réveil après plusieurs essais : tout est rechargé', (
    tester,
  ) async {
    viewport(tester);
    final backend = Backend();
    final log = <String>[];
    var up = false;
    var inFlight = 0;
    var maxInFlight = 0;
    await withClient(
      (r) async {
        log.add(r.url.path);
        if (r.url.path.endsWith('/health')) {
          maxInFlight = ++inFlight > maxInFlight ? inFlight : maxInFlight;
          await Future<void>.delayed(const Duration(seconds: 2));
          inFlight--;
        }
        if (!up) return http.Response('<html>Loading</html>', 503);
        return backend(r);
      },
      () async {
        await tester.pumpWidget(const CineBookApp());
        await elapse(tester, 2);
        expect(waking, findsNothing);
        await elapse(tester, 2);
        expect(waking, findsOneWidget);
        await elapse(tester, 12);
        up = true;
        await elapse(tester, 8);
        expect(count(log, '/health'), greaterThan(3));
        expect(maxInFlight, 1);
        expect(waking, findsNothing);
        expect(down, findsNothing);
        for (final path in ['/movies', '/movies/count', '/genres']) {
          expect(count(log, path), 2, reason: path);
        }
        expect(find.widgetWithText(PosterPickTile, 'Film 1'), findsOneWidget);
        expect(find.textContaining('2 FILMS'), findsOneWidget);
        expect(find.text('Suggestions par genre'), findsOneWidget);
        final checks = count(log, '/health');
        await elapse(tester, 30);
        expect(count(log, '/health'), checks);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}

void _reveilDuServeurIndisponibleApres() {
  testWidgets('indisponible après 90 s, puis relance manuelle', (tester) async {
    viewport(tester);
    final backend = Backend();
    final log = <String>[];
    var up = false;
    await withClient(
      (r) {
        log.add(r.url.path);
        return up ? backend(r) : Completer<http.Response>().future;
      },
      () async {
        await tester.pumpWidget(const CineBookApp());
        await elapse(tester, 88);
        expect(waking, findsOneWidget);
        expect(down, findsNothing);
        await elapse(tester, 4);
        expect(down, findsOneWidget);
        await elapse(tester, 20);
        final checks = count(log, '/health');
        await elapse(tester, 60);
        expect(count(log, '/health'), checks);
        expect(count(log, '/movies/count'), 1);

        up = true;
        await tester.tap(find.widgetWithText(TextButton, 'Réessayer'));
        await frames(tester);
        expect(down, findsNothing);
        expect(waking, findsNothing);
        expect(count(log, '/health'), checks + 1);
        for (final path in ['/movies', '/movies/count', '/genres']) {
          expect(count(log, path), 2, reason: path);
        }
        expect(find.widgetWithText(PosterPickTile, 'Film 1'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}

void _reveilDuServeurTests() {
  _reveilDuServeurServeurDisponible();
  _reveilDuServeurReveilApres();
  _reveilDuServeurIndisponibleApres();
}
