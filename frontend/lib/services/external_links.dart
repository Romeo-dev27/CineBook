import 'package:url_launcher/url_launcher.dart';

/// Ouvre une adresse dans un nouvel onglet ou l'application externe. Remplaçable dans les tests.
typedef ExternalUrlOpener = Future<bool> Function(Uri uri);

Future<bool> _defaultOpener(Uri uri) {
  return launchUrl(
    uri,
    mode: LaunchMode.externalApplication,
    webOnlyWindowName: '_blank',
  );
}

/// Ouvreur utilisé par l'interface. Les tests y placent un faux pour ne rien ouvrir.
ExternalUrlOpener externalUrlOpener = _defaultOpener;

/// Adresse externe sûre : https uniquement, avec un hôte, sans identifiants intégrés.
/// Toute autre valeur (absente, http, javascript:, relative, mal formée) donne null :
/// on n'affiche alors aucun lien plutôt qu'un lien douteux.
Uri? safeExternalUri(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  if (text.isEmpty || RegExp(r'\s').hasMatch(text)) return null;
  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  if (uri.scheme != 'https' ||
      !RegExp(r'^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$').hasMatch(uri.host) ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

/// Identifiant IMDb exact (« tt » + 7 à 10 chiffres), sinon null.
String? validImdbId(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  return RegExp(r'^tt\d{7,10}$').hasMatch(text) ? text : null;
}

/// Lien vers la fiche IMDb exacte du titre, construit seulement depuis un identifiant valide.
Uri? imdbTitleUri(Object? imdbId) {
  final id = validImdbId(imdbId);
  return id == null ? null : Uri.parse('https://www.imdb.com/title/$id/');
}
