part of '../admin_dashboard_screen.dart';

extension _AdminMoviesTab on _AdminDashboardScreenState {
  Widget _buildMoviesTab(CineBookColors colors) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          // Clavier ouvert en paysage : la zone devient minuscule, on garde une
          // hauteur minimale et on défile au lieu de déborder.
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: SizedBox(
                height: math.max(constraints.maxHeight, 200),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _movieToolbar(),
                    const SizedBox(height: 14),
                    Expanded(
                      child: _isLoadingMovies
                          ? const Center(child: CircularProgressIndicator())
                          : ListView.separated(
                              itemCount: _movies.length,
                              separatorBuilder: (context, i) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, idx) {
                                final movie = _movies[idx];
                                return _movieRow(colors, movie);
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _movieToolbar() {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 420,
          child: TextField(
            controller: _movieSearchController,
            decoration: const InputDecoration(
              labelText: 'Rechercher dans le catalogue CineBook',
              prefixIcon: Icon(Icons.search, size: 18),
            ),
            onChanged: (_) {
              _movieDebounce?.cancel();
              _movieDebounce = Timer(
                const Duration(milliseconds: 300),
                _loadMovies,
              );
            },
          ),
        ),
        ElevatedButton.icon(
          onPressed: _openTmdbImportDialog,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Ajouter depuis TMDb'),
        ),
      ],
    );
  }

  Widget _movieRow(CineBookColors colors, MovieDetail movie) {
    return SectionCard(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          if (movie.posterUrl != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: Image.network(
                movie.posterUrl!,
                width: 40,
                height: 60,
                fit: BoxFit.cover,
                errorBuilder: (c, e, s) =>
                    const SizedBox(width: 40, height: 60),
              ),
            )
          else
            Container(
              width: 40,
              height: 60,
              color: colors.posterPlaceholder,
              child: Icon(Icons.movie_outlined, color: colors.textMuted),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${movie.title} (${movie.year})',
                  style: TextStyle(
                    fontFamily: AppTheme.displayFont,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'ID #${movie.id} • ★ ${movie.voteAverage.toStringAsFixed(1)} • ${movie.genres.join(', ')}',
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
          if (widget.onOpenDetails != null)
            IconButton(
              tooltip: 'Voir la fiche',
              icon: const Icon(Icons.visibility_outlined, size: 18),
              onPressed: () => widget.onOpenDetails!(movie),
            ),
          IconButton(
            tooltip: 'Modifier les métadonnées',
            icon: const Icon(Icons.edit_outlined, size: 18),
            onPressed: () => _openEditMovieDialog(movie),
          ),
          IconButton(
            tooltip: 'Retirer du catalogue',
            icon: Icon(Icons.delete_outline, color: colors.ruby, size: 19),
            onPressed: () => _confirmDeleteMovie(movie),
          ),
        ],
      ),
    );
  }
}
