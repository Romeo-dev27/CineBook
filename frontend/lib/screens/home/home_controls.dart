part of '../home_screen.dart';

extension _HomeControls on _HomeScreenState {
  Widget _buildControlsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepHeading(
          number: '01',
          eyebrow: 'TON POINT DE DÉPART',
          title: 'Choisis un film que tu aimes',
        ),
        const SizedBox(height: 10),
        Text(
          'Utilise la recherche en haut ou les suggestions ci-dessous. Tu peux combiner plusieurs films.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        if (_genres.isNotEmpty) _genreDropdown(),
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
            'SÉLECTION RAPIDE',
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 8),
          _quickPickChips(),
        ],
        const SizedBox(height: 18),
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
          title: 'Découvre les films proposés',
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

  Widget _quickPickChips() {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: _quickPicks.map((movie) {
        final isSelected = _selectedSeeds.any((seed) => seed.id == movie.id);
        return ActionChip(
          avatar: Icon(
            isSelected ? Icons.check : Icons.add,
            size: 13,
            color: isSelected ? _colors.onAccent : _colors.textMuted,
          ),
          label: Text(movie.title),
          backgroundColor: isSelected
              ? _colors.accent
              : _colors.surfaceElevated,
          side: BorderSide(color: isSelected ? _colors.accent : _colors.border),
          labelStyle: TextStyle(
            color: isSelected ? _colors.onAccent : _colors.textSecondary,
            fontSize: 10,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          ),
          onPressed: () => _toggleSeed(movie),
        );
      }).toList(),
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

  Widget _buildStepHeading({
    required String number,
    required String eyebrow,
    required String title,
  }) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          color: _colors.accent,
          alignment: Alignment.center,
          child: Text(
            number,
            style: TextStyle(
              color: _colors.onAccent,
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
      ],
    );
  }
}
