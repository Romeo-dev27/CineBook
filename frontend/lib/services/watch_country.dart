import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pays des disponibilités de streaming (données TMDb Watch Providers).
class WatchCountry {
  static const String algeria = 'DZ';
  static const String france = 'FR';

  /// Pays pris en charge par l'application, dans l'ordre d'affichage.
  static const List<String> supported = [algeria, france];

  /// Algérie par défaut ; la France reste disponible comme alternative.
  static const String defaultCode = algeria;

  static String label(String code) => switch (code) {
    algeria => 'Algérie',
    france => 'France',
    _ => code,
  };

  static String normalize(String? code) {
    final upper = code?.toUpperCase();
    return supported.contains(upper) ? upper! : defaultCode;
  }
}

/// Pays choisi par l'utilisateur, conservé sur l'appareil (même principe que ThemeController).
class WatchCountryController extends ChangeNotifier {
  static const String preferenceKey = 'cinebook.watchCountry';

  final SharedPreferences? _preferences;
  String _country = WatchCountry.defaultCode;
  bool _loaded = false;
  bool _disposed = false;

  WatchCountryController({SharedPreferences? preferences})
    : _preferences = preferences;

  String get country => _country;

  Future<void> load() async {
    if (_loaded) return;
    final preferences = await _getPreferences();
    _country = WatchCountry.normalize(preferences.getString(preferenceKey));
    _loaded = true;
    _notify();
  }

  Future<void> setCountry(String code) async {
    final next = WatchCountry.normalize(code);
    if (next == _country) return;
    _country = next;
    _notify();
    final preferences = await _getPreferences();
    await preferences.setString(preferenceKey, next);
  }

  Future<SharedPreferences> _getPreferences() async {
    return _preferences ?? await SharedPreferences.getInstance();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Met le pays choisi à disposition de tout l'arbre de widgets : les badges se redessinent
/// aussitôt quand le pays change, sans nouvel appel au serveur.
class WatchCountryScope extends InheritedNotifier<WatchCountryController> {
  const WatchCountryScope({
    super.key,
    required WatchCountryController controller,
    required super.child,
  }) : super(notifier: controller);

  /// Pays courant ; l'Algérie si aucun sélecteur n'est présent (tests, écrans isolés).
  static String of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<WatchCountryScope>();
    return scope?.notifier?.country ?? WatchCountry.defaultCode;
  }

  static WatchCountryController? controllerOf(BuildContext context) {
    return context.getInheritedWidgetOfExactType<WatchCountryScope>()?.notifier;
  }
}
