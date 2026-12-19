part of '../home_screen.dart';

extension _HomeActions on _HomeScreenState {
  void _addSeedAndShowResults(MovieBrief movie) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    _update(() {
      if (!_selectedSeeds.any((seed) => seed.id == movie.id)) {
        _selectedSeeds.add(movie);
      }
    });
    _fetchRecommendations(showResults: true);
  }

  void _addSeedFromDrawer(MovieBrief movie) {
    _update(() {
      if (!_selectedSeeds.any((s) => s.id == movie.id)) {
        _selectedSeeds.add(movie);
      }
    });
  }

  void _clearSeeds() {
    _update(() {
      _selectedSeeds.clear();
      _response = null;
      _errorMessage = null;
      _isLoading = false;
      _recommendationRequest++;
    });
  }

  void _updateWeights(RecommendationWeights weights) {
    _update(() {
      _weights = weights;
      _settingsChanged = true;
      if (!_hasActiveWeight) {
        // Plus aucun critère : les résultats affichés et la requête en cours
        // ne correspondent plus aux réglages.
        _recommendationRequest++;
        _response = null;
        _errorMessage = null;
        _isLoading = false;
      }
    });
  }

  void _showResults() {
    FocusScope.of(context).unfocus();
    final target = _resultsKey.currentContext;
    if (target != null && target.mounted) {
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
  }

  /// [showResults] : après un choix fait en haut de page (recherche), amène
  /// l'utilisateur aux recommandations dès qu'elles sont prêtes.
  void _toggleSeed(MovieBrief movie, {bool showResults = false}) {
    final exists = _selectedSeeds.any((m) => m.id == movie.id);
    _update(() {
      if (exists) {
        _selectedSeeds.removeWhere((m) => m.id == movie.id);
      } else {
        _selectedSeeds.add(movie);
      }
    });

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              exists ? Icons.remove_circle_outline : Icons.auto_awesome,
              color: _colors.gold,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                exists
                    ? '"${movie.title}" retiré du mix.'
                    : '"${movie.title}" ajouté au mix ! (${_selectedSeeds.length} film${_selectedSeeds.length > 1 ? 's' : ''})',
              ),
            ),
          ],
        ),
        backgroundColor: _colors.surfaceElevated,
        duration: const Duration(seconds: 3),
        // Un SnackBar avec action reste affiché par défaut.
        persist: false,
        action: _selectedSeeds.isEmpty
            ? null
            : SnackBarAction(
                label: 'Voir',
                textColor: _colors.goldLight,
                onPressed: _showResults,
              ),
      ),
    );

    if (_selectedSeeds.isNotEmpty) {
      _fetchRecommendations(showResults: showResults);
    } else {
      _clearSeeds();
    }
  }

  Future<void> _fetchRecommendations({bool showResults = false}) async {
    if (_selectedSeeds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Veuillez sélectionner au moins un film de référence.',
          ),
          backgroundColor: _colors.ruby,
        ),
      );
      return;
    }

    if (!_hasActiveWeight) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(_HomeScreenState._zeroWeightsMessage),
          backgroundColor: _colors.ruby,
        ),
      );
      return;
    }

    final request = ++_recommendationRequest;
    _update(() {
      _isLoading = true;
      _errorMessage = null;
      _settingsChanged = false;
    });
    try {
      final res = await _apiService.getRecommendations(
        movieIds: _selectedSeeds.map((m) => m.id).toList(),
        topN: _topN,
        weights: _weights,
        discoverySlider: _discoverySlider,
        provider: _selectedProvider == 'Tous' ? null : _selectedProvider,
      );
      if (mounted && request == _recommendationRequest) {
        _update(() {
          _response = res;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && request == _recommendationRequest) {
        _update(() {
          _errorMessage = ApiException.from(e).message;
          _isLoading = false;
        });
      }
    }
    if (showResults && mounted && request == _recommendationRequest) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && request == _recommendationRequest) _showResults();
      });
    }
  }

  Future<void> _handleToggleWatchlist(RecommendationItem movie) async {
    if (!_authService.isAuthenticated) {
      final loggedIn = await AuthDialog.show(context, _authService);
      if (loggedIn != true || !mounted) return;
    }

    final isAlreadySaved = _authService.isMovieInWatchlist(movie.id);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();

    try {
      if (isAlreadySaved) {
        await _authService.removeFromWatchlist(movie.id);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Film retiré de votre Watchlist : "${movie.title}"',
              ),
              backgroundColor: _colors.surfaceElevated,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } else {
        await _authService.addToWatchlist(movie.id);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  Icon(Icons.bookmark, color: _colors.gold, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('"${movie.title}" ajouté à votre Watchlist !'),
                  ),
                ],
              ),
              backgroundColor: _colors.surfaceElevated,
              duration: const Duration(seconds: 4),
              persist: false,
              action: SnackBarAction(
                label: 'Suggestions',
                textColor: _colors.goldLight,
                onPressed: _openWatchlistSuggestions,
              ),
            ),
          );
        }
      }
    } catch (e) {
      final message = errorMessageFor(e);
      if (mounted && message != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), backgroundColor: _colors.ruby),
        );
      }
    }
  }
}
