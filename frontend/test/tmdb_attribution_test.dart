import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cinebook_frontend/theme/app_theme.dart';
import 'package:cinebook_frontend/widgets/tmdb_attribution.dart';

void main() {
  testWidgets('la mention TMDB est affichée et lisible', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const Scaffold(body: TmdbAttribution()),
      ),
    );

    expect(find.byKey(const ValueKey('tmdb-attribution')), findsOneWidget);
    expect(find.textContaining('TMDB'), findsOneWidget);
  });
}
