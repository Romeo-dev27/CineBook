part of '../home_screen.dart';

extension _HomeLoading on _HomeScreenState {
  /// Charge l'accueil et vérifie en parallèle que le backend est réveillé.
  /// Un seul démarrage à la fois ; les ressources ne sont relancées qu'une fois
  /// le backend disponible et les premières requêtes terminées.
  Future<void> _startHome({bool isRetry = false}) async {
    if (_wakeUp != null) return;
    final wakeUp = BackendWakeUp(_apiService.isBackendHealthy);
    _update(() {
      _wakeUp = wakeUp;
      _serverNotice = isRetry ? _ServerNotice.waking : _ServerNotice.none;
    });
    _slowStartTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) _update(() => _serverNotice = _ServerNotice.waking);
    });

    final firstLoad = _loadHomeResources(onSuccess: wakeUp.markAvailable);
    final available = await wakeUp.start();
    _slowStartTimer?.cancel();
    if (!mounted) return;
    _update(() {
      _serverNotice = available
          ? _ServerNotice.none
          : _ServerNotice.unavailable;
    });
    final loaded = await firstLoad;
    if (available && !loaded && mounted) await _loadHomeResources();
    if (mounted) _update(() => _wakeUp = null);
  }

  /// Suggestions, nombre de films et genres. Vrai si les trois ont abouti.
  Future<bool> _loadHomeResources({VoidCallback? onSuccess}) async {
    Future<bool> track(Future<bool> load) async {
      final loaded = await load;
      if (loaded) onSuccess?.call();
      return loaded;
    }

    final results = await Future.wait([
      track(_loadQuickPicks()),
      track(_loadCatalogueCount()),
      track(_loadGenres()),
    ]);
    return results.every((loaded) => loaded);
  }

  void _retrySuggestions() {
    if (_serverNotice == _ServerNotice.unavailable) {
      _startHome(isRetry: true);
    } else {
      _loadQuickPicks();
    }
  }

  Future<bool> _loadGenres() async {
    final genres = await _apiService.getGenres();
    if (mounted && genres.isNotEmpty) _update(() => _genres = genres);
    return genres.isNotEmpty;
  }

  Future<bool> _loadQuickPicks() async {
    final request = ++_browseRequest;
    _update(() {
      _isLoadingQuickPicks = true;
      _browseError = null;
    });
    try {
      final movies = await _apiService.getMovies(
        limit: 12,
        genre: _selectedGenre,
      );
      if (mounted && request == _browseRequest) {
        _update(() {
          _quickPicks = movies;
          _isLoadingQuickPicks = false;
        });
      }
      return true;
    } catch (_) {
      if (mounted && request == _browseRequest) {
        _update(() {
          _isLoadingQuickPicks = false;
          _browseError = 'Impossible de charger les suggestions.';
        });
      }
      return false;
    }
  }

  Future<bool> _loadCatalogueCount() async {
    try {
      final count = await _apiService.getMovieCount(mediaType: 'movie');
      if (mounted) _update(() => _catalogueCount = count.total);
      return true;
    } catch (_) {
      // Une valeur déjà chargée reste affichée ; sinon le compteur reste masqué.
      return false;
    }
  }
}
