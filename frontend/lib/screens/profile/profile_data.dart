part of '../user_profile_screen.dart';

extension _ProfileData on _UserProfileScreenState {
  void _syncFromUser(User? user) {
    if (user == null) return;
    _displayNameController.text = user.displayName ?? '';
    _selectedAvatar = user.avatarUrl;
    if (user.avatarUrl != null &&
        (user.avatarUrl!.startsWith('http://') ||
            user.avatarUrl!.startsWith('https://'))) {
      _avatarUrlController.text = user.avatarUrl!;
    } else {
      _avatarUrlController.clear();
    }
    _selectedGenres = user.preferredGenres.toSet();
    _selectedMoods = user.preferredMoods.toSet();
    _selectedAtmospheres = user.preferredAtmospheres.toSet();
  }

  Future<void> _loadData() async {
    _update(() {
      _isLoading = true;
      _profileError = null;
    });
    _loadCinemaInBackground();
    // Chaque chargement est indépendant : un échec n'efface pas les autres.
    await Future.wait([
      _loadProfile(),
      _loadHistory(),
      widget.apiService.getGenres().then((genres) => _availableGenres = genres),
      widget.apiService.getTags().then((tags) => _availableTags = tags),
    ]);
    if (mounted) _update(() => _isLoading = false);
  }

  /// Indépendant du reste : un serveur lent sur les statistiques ne bloque pas les autres onglets.
  Future<void> _loadCinemaInBackground() async {
    await _loadCinemaProfile();
    if (mounted) _update(() {});
  }

  Future<void> _loadProfile() async {
    try {
      final user = await widget.authService.fetchProfile();
      if (mounted) _syncFromUser(user);
    } catch (e) {
      _profileError = ApiException.from(e).message;
    }
  }

  Future<void> _loadHistory() async {
    try {
      _history = await widget.authService.fetchViewingHistory();
      _historyError = null;
    } catch (e) {
      _historyError = ApiException.from(e).message;
    }
  }

  Future<void> _retryHistory() async {
    if (_isRetryingHistory) return;
    _update(() => _isRetryingHistory = true);
    await _loadHistory();
    if (mounted) _update(() => _isRetryingHistory = false);
  }

  Future<void> _removeFromWatchlist(WatchlistItem item) async {
    if (_removingMovieIds.contains(item.movieId)) return;
    _update(() => _removingMovieIds.add(item.movieId));
    try {
      await widget.authService.removeFromWatchlist(item.movieId);
      if (mounted) {
        _showMessage('"${item.movie.title}" retiré de votre Watchlist.');
        _loadCinemaInBackground();
      }
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      _removingMovieIds.remove(item.movieId);
      if (mounted) _update(() {});
    }
  }

  void _showError(Object error) {
    final message = errorMessageFor(error);
    if (message != null) _showMessage(message, isError: true);
  }

  void _showMessage(String message, {bool isError = false}) {
    final colors = context.cineColors;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? colors.ruby : colors.surfaceElevated,
      ),
    );
  }
}
