part of '../home_screen.dart';

extension _HomeMix on _HomeScreenState {
  Widget _buildBlendedSeedsCard() {
    final allGenres = <String>{};
    for (final movie in _selectedSeeds) {
      allGenres.addAll(movie.genres);
    }
    final avgPacing =
        _selectedSeeds.map((movie) => movie.pacing).reduce((a, b) => a + b) /
        _selectedSeeds.length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _colors.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: _colors.accent.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hub_outlined, color: _colors.accent, size: 17),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'MIX DE ${_selectedSeeds.length} FILMS',
                  style: TextStyle(
                    color: _colors.accent,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                  ),
                ),
              ),
              TextButton(
                onPressed: _clearSeeds,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                ),
                child: const Text('Tout effacer'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Ces films sont combinés pour trouver des points communs. Retire une référence pour ajuster le mix.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _selectedSeeds
                .map(
                  (movie) => InputChip(
                    label: Text(movie.title, overflow: TextOverflow.ellipsis),
                    onDeleted: () => _toggleSeed(movie),
                    deleteButtonTooltipMessage: 'Retirer ${movie.title}',
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 12),
          _mixPosters(),
          const SizedBox(height: 12),
          _mixSummary(allGenres, avgPacing),
        ],
      ),
    );
  }

  Widget _mixPosters() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: _selectedSeeds.map((movie) {
          return Padding(
            padding: const EdgeInsets.only(right: 9),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: movie.posterUrl != null
                  ? Image.network(
                      movie.posterUrl!,
                      width: 54,
                      height: 80,
                      cacheWidth: (54 * MediaQuery.devicePixelRatioOf(context))
                          .round(),
                      fit: BoxFit.cover,
                      semanticLabel: 'Affiche de ${movie.title}',
                      errorBuilder: (context, error, stackTrace) =>
                          _buildMixPlaceholder(),
                    )
                  : _buildMixPlaceholder(),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _mixSummary(Set<String> allGenres, double avgPacing) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: _colors.surfaceElevated,
            border: Border.all(color: _colors.border),
          ),
          child: Text(
            'Rythme moyen : ${(avgPacing * 100).toInt()}%',
            style: TextStyle(
              color: _colors.cyan,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ...allGenres
            .take(4)
            .map(
              (genre) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _colors.surfaceElevated,
                  border: Border.all(color: _colors.border),
                ),
                child: Text(
                  genre,
                  style: TextStyle(color: _colors.textSecondary, fontSize: 10),
                ),
              ),
            ),
      ],
    );
  }

  Widget _buildMixPlaceholder() {
    return Container(
      width: 54,
      height: 80,
      color: _colors.posterPlaceholder,
      child: Icon(Icons.movie, size: 19, color: _colors.textMuted),
    );
  }
}
