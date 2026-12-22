import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Assistants communs aux tests de widgets (écran simulé, avance du temps, polices).

/// Simule un écran de la taille donnée (pixels logiques, densité 1) pour la durée du test.
void viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Laisse passer les animations et les chargements asynchrones (≈ 400 ms simulées).
Future<void> frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

/// Charge les polices de l'application pour que les mesures de texte soient réalistes.
Future<void> loadAppFonts() async {
  for (final font in {
    'DM Sans': 'assets/fonts/DMSans.ttf',
    'Bodoni Moda': 'assets/fonts/BodoniModa.ttf',
  }.entries) {
    await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
  }
}
