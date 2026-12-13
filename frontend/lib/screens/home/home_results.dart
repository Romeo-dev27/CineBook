part of '../home_screen.dart';

extension _HomeResults on _HomeScreenState {
  Widget _buildResultsPanel() {
    return Container(
      key: _resultsKey,
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: _colors.border.withValues(alpha: 0.6)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(32, 4, 32, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildStreamingFilterBar(),
          const SizedBox(height: 14),
          Expanded(
            child: SingleChildScrollView(
              controller: _resultsPanelController,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _buildResultsChildren(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultsSection() {
    return Column(
      key: _resultsKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStreamingFilterBar(),
        const SizedBox(height: 16),
        ..._buildResultsChildren(),
      ],
    );
  }

  List<Widget> _buildResultsChildren() {
    if (_errorMessage != null) {
      return [_errorState()];
    }

    if (_isLoading) {
      return [_loadingState()];
    }

    if (_response == null || _response!.recommendations.isEmpty) {
      return _emptyResults();
    }

    final recs = _response!.recommendations;

    final String title;
    final String subtitle;
    if (_selectedSeeds.length > 1) {
      title =
          'Top ${recs.length} Recommandations pour votre mix (${_selectedSeeds.length} films)';
      subtitle =
          'Inspirées de : ${_selectedSeeds.map((s) => s.title).join(' + ')}';
    } else {
      final refTitle = _selectedSeeds.isNotEmpty
          ? _selectedSeeds.first.title
          : _response!.referenceMovie.title;
      title = 'Top ${recs.length} Recommandations pour "$refTitle"';
      subtitle =
          'Des films proches par leur ambiance, leur style et leur rythme. Le signet les sauvegarde dans ta Watchlist ; « Ajouter au mix » les utilise comme référence.';
    }

    return [
      _resultsHeader(title, subtitle),
      if (_selectedProvider != 'Tous') ...[
        const SizedBox(height: 14),
        _providerBanner(),
      ],
      const SizedBox(height: 20),
      ...List.generate(recs.length, (index) {
        final item = recs[index];
        final isSeed = _selectedSeeds.any((s) => s.id == item.id);
        return RecommendationCard(
          key: ValueKey('recommendation-${item.id}'),
          item: item,
          rank: index + 1,
          isWatchlisted: _authService.isMovieInWatchlist(item.id),
          onToggleWatchlist: () => _handleToggleWatchlist(item),
          isSelectedSeed: isSeed,
          onToggleSeed: () => _toggleSeed(item.toMovieBrief()),
          onOpenDetails: () => _openMovieDetails(item.toMovieBrief()),
        );
      }),
    ];
  }

  List<Widget> _emptyResults() {
    final hasNoCriteria = _selectedSeeds.isNotEmpty && !_hasActiveWeight;
    final isFiltered =
        !hasNoCriteria &&
        _selectedProvider != 'Tous' &&
        _selectedSeeds.isNotEmpty;
    final emptyTitle = hasNoCriteria
        ? 'Aucun critère actif'
        : isFiltered
        ? 'Aucun film trouvé sur $_selectedProvider pour cette sélection'
        : _selectedSeeds.isEmpty
        ? 'Tes découvertes apparaîtront ici'
        : 'Aucun résultat pour cette sélection';
    final emptyDescription = hasNoCriteria
        ? _HomeScreenState._zeroWeightsMessage
        : isFiltered
        ? 'Essayez de repasser sur « Tous » ou d’ajuster vos curseurs pour élargir la recherche.'
        : _selectedSeeds.isEmpty
        ? 'Recherche un titre en haut ou choisis une suggestion. Aucun compte nécessaire.'
        : 'Essaie un autre film ou ajuste les réglages.';
    return [
      Container(
        padding: const EdgeInsets.symmetric(vertical: 56),
        alignment: Alignment.center,
        child: Column(
          children: [
            Icon(Icons.theaters_outlined, color: _colors.textMuted, size: 52),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Text(
                emptyTitle,
                style: TextStyle(
                  color: _colors.textPrimary,
                  fontFamily: AppTheme.displayFont,
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Text(
                emptyDescription,
                style: TextStyle(
                  color: _colors.textSecondary,
                  fontSize: 13,
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            if (isFiltered) ...[
              const SizedBox(height: 18),
              OutlinedButton.icon(
                icon: Icon(Icons.refresh, size: 16, color: _colors.accent),
                label: Text(
                  'Afficher toutes les plateformes',
                  style: TextStyle(color: _colors.accent),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: _colors.accent),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                onPressed: () {
                  _update(() => _selectedProvider = 'Tous');
                  _fetchRecommendations();
                },
              ),
            ],
          ],
        ),
      ),
    ];
  }

  Widget _errorState() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _colors.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: _colors.ruby.withValues(alpha: 0.5)),
      ),
      child: Column(
        children: [
          Icon(Icons.error_outline, color: _colors.ruby, size: 32),
          const SizedBox(height: 10),
          Text(
            _errorMessage!,
            textAlign: TextAlign.center,
            style: TextStyle(color: _colors.textPrimary, fontSize: 14),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _fetchRecommendations,
            icon: Icon(Icons.refresh, size: 16, color: _colors.accent),
            label: Text('Réessayer', style: TextStyle(color: _colors.accent)),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: _colors.accent),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _loadingState() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 72),
      alignment: Alignment.center,
      child: Column(
        children: [
          CircularProgressIndicator(color: _colors.accent),
          const SizedBox(height: 20),
          Text(
            'La projection se prépare...',
            style: TextStyle(
              color: _colors.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Nous cherchons des films proches de ta sélection.',
            style: TextStyle(color: _colors.textMuted, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _resultsHeader(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'TA SÉANCE SUR MESURE',
          style: TextStyle(
            color: _colors.accent,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          title,
          style: TextStyle(
            color: _colors.textPrimary,
            fontFamily: AppTheme.displayFont,
            fontSize: 26,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: TextStyle(
            color: _colors.textSecondary,
            fontSize: 13,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _providerBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _colors.surface,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: _getProviderBorderColor(_selectedProvider)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildChoiceChipAvatar(_selectedProvider, true) ??
              const SizedBox.shrink(),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              'Filtre actif : $_selectedProvider',
              style: TextStyle(
                color: _colors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: () {
              _update(() => _selectedProvider = 'Tous');
              _fetchRecommendations();
            },
            borderRadius: BorderRadius.circular(2),
            child: Icon(Icons.close, size: 15, color: _colors.textSecondary),
          ),
        ],
      ),
    );
  }
}
