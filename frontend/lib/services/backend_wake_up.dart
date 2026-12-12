import 'dart:async';

/// Attend que le backend réponde, sans jamais superposer deux vérifications.
class BackendWakeUp {
  static const Duration window = Duration(seconds: 90);
  static const Duration retryDelay = Duration(seconds: 3);

  final Future<bool> Function() _check;
  final Completer<bool> _result = Completer<bool>();
  Timer? _deadline;
  Timer? _retry;

  BackendWakeUp(this._check);

  /// Vrai dès que le backend répond, faux après [window] ou [cancel].
  Future<bool> start() {
    _deadline = Timer(window, () => _finish(false));
    _attempt();
    return _result.future;
  }

  /// Une autre requête a réussi : inutile de continuer à vérifier.
  void markAvailable() => _finish(true);

  void cancel() => _finish(false);

  Future<void> _attempt() async {
    final healthy = await _check();
    if (_result.isCompleted) return;
    if (healthy) {
      _finish(true);
    } else {
      _retry = Timer(retryDelay, _attempt);
    }
  }

  void _finish(bool available) {
    _deadline?.cancel();
    _retry?.cancel();
    if (!_result.isCompleted) _result.complete(available);
  }
}
