import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

/// Délai des requêtes ordinaires.
const Duration defaultRequestTimeout = Duration(seconds: 15);

/// Connexion et inscription : Render Free peut mettre environ une minute à se réveiller.
const Duration authRequestTimeout = Duration(seconds: 75);

enum ApiErrorKind {
  network,
  timeout,

  /// 401 sur une route publique ou à la connexion (identifiants refusés).
  unauthorized,

  /// 401 sur une requête authentifiée : la session courante vient d'être fermée.
  sessionExpired,

  /// Réponse arrivée après une déconnexion ou un changement de compte.
  sessionChanged,
  validation,
  request,
  server,
  invalidResponse,
  unknown,
}

/// Erreur dont le message peut être affiché tel quel à l'utilisateur.
class ApiException implements Exception {
  final ApiErrorKind kind;
  final String message;

  const ApiException(this.kind, this.message);

  /// Classe une erreur quelconque sans jamais reprendre son texte technique.
  factory ApiException.from(Object error) {
    if (error is ApiException) return error;
    if (error is TimeoutException) {
      return const ApiException(
        ApiErrorKind.timeout,
        'Le serveur met trop de temps à répondre. Il est peut-être en train de démarrer : réessayez dans un instant.',
      );
    }
    if (error is http.ClientException) {
      return const ApiException(
        ApiErrorKind.network,
        'Connexion au serveur impossible. Vérifiez votre connexion Internet puis réessayez.',
      );
    }
    if (error is FormatException || error is TypeError) {
      return const ApiException(
        ApiErrorKind.invalidResponse,
        'Le serveur a renvoyé une réponse inattendue. Réessayez dans un instant.',
      );
    }
    return const ApiException(
      ApiErrorKind.unknown,
      'Une erreur inattendue est survenue. Réessayez.',
    );
  }

  /// Traduit une réponse HTTP en échec. Les messages métier du backend (4xx)
  /// sont conservés ; le corps des erreurs serveur n'est jamais affiché.
  factory ApiException.fromResponse(
    http.Response response,
    String fallback, {
    String serverMessage =
        'Le serveur a rencontré un problème. Réessayez dans un instant.',
  }) {
    final status = response.statusCode;
    if (status >= 500) return ApiException(ApiErrorKind.server, serverMessage);
    final kind = switch (status) {
      401 => ApiErrorKind.unauthorized,
      422 => ApiErrorKind.validation,
      >= 400 => ApiErrorKind.request,
      _ => ApiErrorKind.invalidResponse,
    };
    return ApiException(kind, responseDetail(response) ?? fallback);
  }

  /// Vrai si l'utilisateur est déjà prévenu (session expirée) ou n'est plus
  /// concerné (compte quitté) : l'écran ne doit pas ajouter son propre message.
  bool get isSessionEnd =>
      kind == ApiErrorKind.sessionExpired ||
      kind == ApiErrorKind.sessionChanged;

  @override
  String toString() => message;
}

/// Message à afficher pour une erreur, ou `null` si la session vient de se fermer.
String? errorMessageFor(Object error) {
  final apiError = ApiException.from(error);
  return apiError.isSessionEnd ? null : apiError.message;
}

/// Champ `detail` de FastAPI, s'il est lisible par un utilisateur.
String? responseDetail(http.Response response) {
  try {
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final detail = decoded is Map ? decoded['detail'] : null;
    if (detail is String && detail.trim().isNotEmpty) return detail;
    if (detail is List) {
      // Pydantic préfixe ainsi les messages écrits dans nos validateurs ;
      // ses propres messages, en anglais et techniques, sont écartés.
      const prefix = 'Value error, ';
      final messages = detail
          .whereType<Map>()
          .map((item) => item['msg'])
          .whereType<String>()
          .where((message) => message.startsWith(prefix))
          .map((message) => message.substring(prefix.length))
          .toSet();
      if (messages.isNotEmpty) return messages.join('\n');
    }
  } catch (_) {
    // Corps HTML ou illisible : l'appelant utilise son message par défaut.
  }
  return null;
}
