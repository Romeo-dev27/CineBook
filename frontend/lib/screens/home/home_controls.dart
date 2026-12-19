part of '../home_screen.dart';

extension _HomeControls on _HomeScreenState {
  /// Mobile : choix puis sélection dans une seule colonne.
  Widget _buildControlsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPickerSection(),
        const SizedBox(height: 18),
        _buildSelectionSection(),
      ],
    );
  }

  /// Étape 1 : choisir un film de départ (recherche, genre, rail d'affiches).
  Widget _buildPickerSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPickerHeading(),
        const SizedBox(height: 10),
        Text(
          'Utilise la recherche en haut ou les suggestions ci-dessous. Tu peux combiner plusieurs films.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        if (_genres.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: _genreDropdown(),
            ),
          ),
        if (_isLoadingQuickPicks || (_browseError != null && _wakeUp != null))
          const Padding(
            padding: EdgeInsets.all(16),
            child: LinearProgressIndicator(),
          )
        else if (_browseError != null) ...[
          Text(
            _browseError!,
            style: TextStyle(color: _colors.ruby, fontSize: 12),
          ),
          TextButton.icon(
            onPressed: _retrySuggestions,
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('Réessayer les suggestions'),
          ),
        ] else if (_quickPicks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Aucune suggestion pour ce genre. Essaie un autre genre ou la recherche en haut.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (!_isLoadingQuickPicks && _quickPicks.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            'PROPOSITIONS · TOUCHE UNE AFFICHE',
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 10),
          _quickPickRail(),
        ],
      ],
    );
  }

  /// Étape 2 : film(s) de référence, bouton de lancement et réglages.
  Widget _buildSelectionSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_selectedSeeds.length == 1) ...[
          ReferenceCard(
            movie: _selectedSeeds.first,
            onClear: _clearSeeds,
            onOpenDetails: () => _openMovieDetails(_selectedSeeds.first),
          ),
          const SizedBox(height: 22),
        ] else if (_selectedSeeds.length > 1) ...[
          _buildBlendedSeedsCard(),
          const SizedBox(height: 22),
        ],
        _buildStepHeading(
          number: '02',
          eyebrow: 'TA SÉLECTION',
          title: 'Lance ta séance',
        ),
        const SizedBox(height: 10),
        _selectionStatus(),
        const SizedBox(height: 14),
        _recommendButton(),
        const SizedBox(height: 14),
        _advancedSettings(),
      ],
    );
  }

  Widget _genreDropdown() {
    return DropdownButtonFormField<String>(
      initialValue: _selectedGenre ?? '',
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Suggestions par genre'),
      items: [
        const DropdownMenuItem(value: '', child: Text('Tous les genres')),
        ..._genres.map(
          (genre) => DropdownMenuItem(value: genre, child: Text(genre)),
        ),
      ],
      onChanged: (genre) {
        _update(() => _selectedGenre = genre == '' ? null : genre);
        _loadQuickPicks();
      },
    );
  }

  /// Rail d'affiches : toucher une affiche l'ajoute ou la retire de la
  /// sélection. Remplace les anciennes puces de titres, illisibles de loin.
  Widget _quickPickRail() {
    const gap = 12.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = _quickPicks.length;
        // Largeur des affiches : on les agrandit pour remplir la ligne sans
        // vide à droite (bornée), sinon on garde la taille minimale et le
        // rail défile horizontalement (petits écrans).
        final fitted = (constraints.maxWidth - gap * (count - 1)) / count;
        final tileWidth = fitted.clamp(
          PosterPickTile.minWidth,
          PosterPickTile.maxWidth,
        );
        final contentWidth = tileWidth * count + gap * (count - 1);
        PosterPickTile tile(int index) {
          final movie = _quickPicks[index];
          return PosterPickTile(
            movie: movie,
            width: tileWidth,
            selected: _selectedSeeds.any((seed) => seed.id == movie.id),
            onTap: () => _toggleSeed(movie),
          );
        }

        return SizedBox(
          height: PosterPickTile.heightFor(tileWidth),
          child: contentWidth <= constraints.maxWidth + 0.5
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < count; i++) ...[
                      if (i > 0) const SizedBox(width: gap),
                      tile(i),
                    ],
                  ],
                )
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: count,
                  separatorBuilder: (_, _) => const SizedBox(width: gap),
                  itemBuilder: (context, index) => tile(index),
                ),
        );
      },
    );
  }

  Widget _selectionStatus() {
    return Semantics(
      liveRegion: true,
      child: Text(
        _selectedSeeds.isEmpty
            ? 'Choisis un premier film pour commencer.'
            : _isLoading
            ? 'Recherche de films similaires…'
            : _settingsChanged
            ? 'Réglages modifiés : applique-les pour actualiser les résultats.'
            : _errorMessage != null
            ? 'La sélection n’a pas pu être chargée. Réessaie.'
            : '${_response?.recommendations.length ?? 0} films proposés · ${_selectedSeeds.length} film(s) de référence',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  }

  Widget _recommendButton() {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton.icon(
        icon: _isLoading
            ? SizedBox(
                width: 17,
                height: 17,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: _colors.onAccent,
                ),
              )
            : Icon(
                Icons.auto_awesome,
                size: 18,
                color: _selectedSeeds.isEmpty
                    ? _colors.textMuted
                    : _colors.onAccent,
              ),
        label: Text(
          _isLoading
              ? 'RECHERCHE EN COURS…'
              : _selectedSeeds.isEmpty
              ? 'CHOISIS UN FILM POUR COMMENCER'
              : _settingsChanged
              ? 'APPLIQUER LES RÉGLAGES'
              : _errorMessage != null
              ? 'RÉESSAYER'
              : 'VOIR MA SÉLECTION',
        ),
        onPressed: _isLoading || _selectedSeeds.isEmpty
            ? null
            : () {
                if (_settingsChanged ||
                    _errorMessage != null ||
                    _response == null) {
                  _fetchRecommendations(showResults: true);
                } else {
                  _showResults();
                }
              },
      ),
    );
  }

  Widget _advancedSettings() {
    return ExpansionTile(
      key: const PageStorageKey('recommendation-settings'),
      tilePadding: EdgeInsets.zero,
      title: Text(
        'Affiner ma sélection (facultatif)',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      subtitle: Text(
        'Ambiance, couleurs, genres, époque, rythme',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            'Les réglages équilibrés suffisent pour commencer. Après une modification, clique sur « Appliquer les réglages ».',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        WeightSliders(
          weights: _weights,
          discoverySlider: _discoverySlider,
          topN: _topN,
          onWeightsChanged: _updateWeights,
          onDiscoveryChanged: (value) => _update(() {
            _discoverySlider = value;
            _settingsChanged = true;
          }),
          onTopNChanged: (value) => _update(() {
            _topN = value;
            _settingsChanged = true;
          }),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _selectedSeeds.isEmpty || _isLoading
              ? null
              : () => _fetchRecommendations(showResults: true),
          icon: const Icon(Icons.tune, size: 16),
          label: const Text('Appliquer les réglages'),
        ),
      ],
    );
  }

  /// Titre de l'étape 1 avec une loupe : elle ouvre, juste à côté du titre,
  /// un champ pour chercher un autre film (même recherche que le haut de page).
  Widget _buildPickerHeading() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 560;
        final open = _inlineSearchOpen;
        final toggle = IconButton(
          tooltip: open ? 'Fermer la recherche' : 'Rechercher un autre film',
          icon: Icon(open ? Icons.close : Icons.search, size: 20),
          color: _colors.accent,
          onPressed: _toggleInlineSearch,
        );
        final field = SizedBox(
          width: wide ? 320 : double.infinity,
          child: MovieSearchBar(
            apiService: _apiService,
            selectedSeeds: _selectedSeeds,
            autofocus: true,
            onEscape: _closeInlineSearch,
            onMovieSelected: (movie) {
              _closeInlineSearch();
              if (!_selectedSeeds.any((seed) => seed.id == movie.id)) {
                _toggleSeed(movie, showResults: true);
              }
            },
          ),
        );
        final heading = _buildStepHeading(
          number: '01',
          eyebrow: 'TON POINT DE DÉPART',
          title: 'Choisis un film que tu aimes',
          trailing: [
            if (open && wide) ...[const SizedBox(width: 12), field],
            toggle,
          ],
        );
        if (!open || wide) return heading;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [heading, const SizedBox(height: 8), field],
        );
      },
    );
  }

  void _toggleInlineSearch() {
    _update(() => _inlineSearchOpen = !_inlineSearchOpen);
  }

  void _closeInlineSearch() {
    if (mounted && _inlineSearchOpen) {
      _update(() => _inlineSearchOpen = false);
    }
  }

  Widget _buildStepHeading({
    required String number,
    required String eyebrow,
    required String title,
    List<Widget> trailing = const [],
  }) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: _colors.accent, width: 1.5),
          ),
          alignment: Alignment.center,
          child: Text(
            number,
            style: TextStyle(
              color: _colors.accent,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                eyebrow,
                style: TextStyle(
                  color: _colors.accent,
                  fontSize: 8,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.6,
                ),
              ),
              const SizedBox(height: 3),
              Text(title, style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
        ),
        ...trailing,
      ],
    );
  }
}
