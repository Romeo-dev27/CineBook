part of '../home_screen.dart';

extension _HomeNavigation on _HomeScreenState {
  void _returnHome() {
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _openLibrary() {
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MovieLibraryScreen(
          apiService: _apiService,
          authService: _authService,
          initialTotal: _catalogueCount,
          onOpenDetails: _openMovieDetails,
          onOpenHome: _returnHome,
          onOpenWatchlist: _openWatchlistFromRoute,
        ),
      ),
    );
  }

  void _openLibraryFromRoute() {
    _returnHome();
    _openLibrary();
  }

  void _openWatchlistFromRoute() {
    _returnHome();
    _scaffoldKey.currentState?.openEndDrawer();
  }

  void _openMovieDetails(MovieBrief movie) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MovieDetailScreen(
          movieId: movie.id,
          initialMovie: movie,
          apiService: _apiService,
          authService: _authService,
          onAddToMix: _addSeedAndShowResults,
          onOpenDetails: _openMovieDetails,
          onOpenLibrary: _openLibraryFromRoute,
          onOpenWatchlist: _openWatchlistFromRoute,
        ),
      ),
    );
  }

  void _openWatchlistSuggestions() {
    if (!_authService.isAuthenticated) {
      AuthDialog.show(context, _authService);
      return;
    }
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WatchlistSuggestionsScreen(
          apiService: _apiService,
          authService: _authService,
          onAddToMix: _addSeedAndShowResults,
          onOpenDetails: _openMovieDetails,
          onOpenLibrary: _openLibraryFromRoute,
          onOpenWatchlist: _openWatchlistFromRoute,
        ),
      ),
    );
  }

  void _openUserProfile() {
    if (!_authService.isAuthenticated) {
      AuthDialog.show(context, _authService);
      return;
    }
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => UserProfileScreen(
          apiService: _apiService,
          authService: _authService,
          onOpenDetails: _openMovieDetails,
          onAddToMix: _addSeedAndShowResults,
          onOpenAdmin: _authService.isAdmin ? _openAdminDashboard : null,
        ),
      ),
    );
  }

  void _openAdminDashboard() {
    if (!_authService.isAdmin) return;
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AdminDashboardScreen(
          apiService: _apiService,
          authService: _authService,
          onOpenDetails: _openMovieDetails,
          onCatalogueChanged: () {
            _loadQuickPicks();
            _loadCatalogueCount();
          },
        ),
      ),
    );
  }
}
