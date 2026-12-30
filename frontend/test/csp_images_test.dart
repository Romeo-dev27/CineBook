import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Sources autorisées par une directive de la Content-Security-Policy de Vercel.
List<String> _cspSources(String directive) {
  final config =
      jsonDecode(File('vercel.json').readAsStringSync())
          as Map<String, dynamic>;
  final csp =
      (config['headers'] as List)
              .expand((rule) => rule['headers'] as List)
              .firstWhere((h) => h['key'] == 'Content-Security-Policy')['value']
          as String;
  return csp
      .split(';')
      .map((d) => d.trim().split(RegExp(r'\s+')))
      .firstWhere((d) => d.first == directive)
      .skip(1)
      .toList();
}

void main() {
  // Flutter Web télécharge les octets de l'affiche (connect-src). Sans l'API ImageDecoder
  // (Safari et tous les navigateurs iOS, Firefox), il les décode ensuite dans une balise
  // <img src="blob:..."> : sans « blob: » dans img-src, aucune affiche ne s'affiche sur iPhone.
  test('la CSP autorise les affiches sur iOS : blob: dans img-src', () {
    expect(_cspSources('img-src'), contains('blob:'));
  });

  test('la CSP autorise le téléchargement des affiches TMDb', () {
    expect(_cspSources('connect-src'), contains('https://image.tmdb.org'));
  });

  test(
    'blob: reste interdit pour les scripts, et img-src sans joker global',
    () {
      expect(_cspSources('script-src'), isNot(contains('blob:')));
      expect(_cspSources('img-src'), isNot(contains('*')));
    },
  );

  // Un site quelconque hébergé chez Vercel ou Render ne doit pouvoir ni fournir un script
  // à CineBook, ni recevoir des données depuis la page.
  test('la CSP ne fait confiance à aucun hébergement partagé', () {
    expect(_cspSources('script-src'), isNot(contains("'unsafe-inline'")));
    for (final source in [
      ..._cspSources('script-src'),
      ..._cspSources('connect-src'),
    ]) {
      expect(source, isNot(contains('*')));
    }
  });

  test('la CSP autorise les appels au backend de production', () {
    expect(
      _cspSources('connect-src'),
      contains('https://cinebook-backend-plpt.onrender.com'),
    );
  });
}
