part of '../user_profile_screen.dart';

extension _ProfileWatchlistTab on _UserProfileScreenState {
  Widget _buildWatchlistTab(CineBookColors colors) {
    return ListenableBuilder(
      listenable: widget.authService,
      builder: (context, _) {
        final items = widget.authService.watchlist;
        if (widget.authService.watchlistLoadFailed) {
          return Center(
            child: SingleChildScrollView(
              child: LoadErrorNotice(
                message: 'Votre Watchlist n’a pas pu être chargée.',
                onRetry: widget.authService.retryWatchlist,
              ),
            ),
          );
        }
        if (widget.authService.isRefreshingWatchlist) {
          return const Center(child: CircularProgressIndicator());
        }
        if (items.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Votre Watchlist est vide. Ajoutez des films depuis la découverte ou la bibliothèque.',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.textSecondary),
              ),
            ),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.all(20),
          itemCount: items.length,
          separatorBuilder: (context, index) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final item = items[index];
            final movie = item.movie;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 920),
                child: _watchlistTile(colors, item, movie),
              ),
            );
          },
        );
      },
    );
  }

  Widget _watchlistTile(
    CineBookColors colors,
    WatchlistItem item,
    MovieBrief movie,
  ) {
    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final poster = _posterThumb(colors, movie.posterUrl);
          final details = _watchlistDetails(colors, movie);
          final actions = _watchlistActions(colors, item, movie);
          // Sur écran étroit, les actions passent sous le titre.
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    poster,
                    const SizedBox(width: 14),
                    Expanded(child: details),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
              ],
            );
          }
          return Row(
            children: [
              poster,
              const SizedBox(width: 14),
              Expanded(child: details),
              ...actions,
            ],
          );
        },
      ),
    );
  }

  InkWell _watchlistDetails(CineBookColors colors, MovieBrief movie) {
    return InkWell(
      onTap: () => widget.onOpenDetails(movie),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            movie.title,
            style: TextStyle(
              fontFamily: AppTheme.displayFont,
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${movie.isSeries ? 'Série • ' : ''}${movie.year} • ${movie.genres.take(3).join(' · ')} • ★ ${movie.voteAverage.toStringAsFixed(1)}',
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
        ],
      ),
    );
  }

  List<Widget> _watchlistActions(
    CineBookColors colors,
    WatchlistItem item,
    MovieBrief movie,
  ) {
    return <Widget>[
      DropdownButton<String>(
        value: const ['to_watch', 'watched', 'favorite'].contains(item.status)
            ? item.status
            : 'to_watch',
        underline: const SizedBox.shrink(),
        items: const [
          DropdownMenuItem(value: 'to_watch', child: Text('À voir')),
          DropdownMenuItem(value: 'watched', child: Text('Vu')),
          DropdownMenuItem(value: 'favorite', child: Text('Favori')),
        ],
        onChanged: (newStatus) async {
          if (newStatus == null) return;
          try {
            await widget.authService.updateWatchlistStatus(
              item.movieId,
              status: newStatus,
            );
            if (mounted) _loadCinemaInBackground();
          } catch (e) {
            if (mounted) {
              _showError(e);
            }
          }
        },
      ),
      IconButton(
        tooltip: 'Ouvrir les détails',
        icon: const Icon(Icons.open_in_new, size: 18),
        onPressed: () => widget.onOpenDetails(movie),
      ),
      IconButton(
        tooltip: 'Retirer de la Watchlist',
        icon: Icon(Icons.delete_outline, color: colors.ruby, size: 19),
        onPressed: _removingMovieIds.contains(item.movieId)
            ? null
            : () => _removeFromWatchlist(item),
      ),
    ];
  }
}
