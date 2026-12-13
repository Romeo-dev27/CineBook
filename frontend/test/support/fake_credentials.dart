/// Identifiants factices des tests : générés à l'exécution, jamais écrits en dur.
library;

import 'dart:math';

final Random _random = Random.secure();

String _suffix() =>
    List.generate(12, (_) => _random.nextInt(36).toRadixString(36)).join();

/// Mot de passe conforme à la politique du serveur (8 caractères minimum).
String fakePassword() => 'Pw-${_suffix()}';

/// Jeton opaque renvoyé par les faux serveurs.
String fakeToken() => 'session-${_suffix()}';

/// Valeurs partagées par un fichier de test : stables pendant son exécution.
final String testPassword = fakePassword();
final String otherPassword = fakePassword();
final String sessionToken = fakeToken();
final String renewedToken = fakeToken();
