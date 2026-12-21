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

        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            for (final section in _librarySections) ...[
              _librarySectionHeader(colors, section, items),
              ..._librarySectionTiles(colors, section, items),
              const SizedBox(height: 18),
            ],
          ],
        );
      },
    );
  }

  static const _librarySections = watchlistSections;

  List<WatchlistItem> _itemsOf(String status, List<WatchlistItem> items) =>
      watchlistItemsOf(status, items);

  Widget _librarySectionHeader(
    CineBookColors colors,
    (String, String, IconData) section,
    List<WatchlistItem> items,
  ) {
    final count = _itemsOf(section.$1, items).length;
    // Sur téléphone, chaque catégorie a un bandeau distinct pour qu'on
    // distingue nettement les trois listes.
    final isPhone = MediaQuery.sizeOf(context).width < 600;
    final row = Row(
      children: [
        Icon(section.$3, color: colors.accent, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            section.$2,
            style: TextStyle(
              fontFamily: AppTheme.displayFont,
              fontSize: 22,
              color: colors.textPrimary,
            ),
          ),
        ),
        Text(
          '$count titre${count > 1 ? 's' : ''}',
          style: TextStyle(color: colors.textMuted, fontSize: 13),
        ),
      ],
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: isPhone
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.accent.withValues(alpha: 0.1),
                    border: Border(
                      left: BorderSide(color: colors.accent, width: 3),
                    ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: row,
                )
              : row,
        ),
      ),
    );
  }

  List<Widget> _librarySectionTiles(
    CineBookColors colors,
    (String, String, IconData) section,
    List<WatchlistItem> items,
  ) {
    final sectionItems = _itemsOf(section.$1, items);
    if (sectionItems.isEmpty) {
      return [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Aucun titre dans « ${section.$2} ».',
                style: TextStyle(color: colors.textSecondary),
              ),
            ),
          ),
        ),
      ];
    }
    return [
      for (final item in sectionItems)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: _watchlistTile(colors, item, item.movie),
            ),
          ),
        ),
    ];
  }

  /// Change le statut d'un titre : un seul envoi à la fois par titre, confirmation avec « Annuler ».
  Future<void> _changeLibraryStatus(
    WatchlistItem item,
    String newStatus, {
    bool isUndo = false,
  }) async {
    if (_changingMovieIds.contains(item.movieId) || item.status == newStatus) {
      return;
    }
    final previous = item.status;
    _update(() => _changingMovieIds.add(item.movieId));
    try {
      await widget.authService.updateWatchlistStatus(
        item.movieId,
        status: newStatus,
      );
      if (!mounted) return;
      _loadCinemaInBackground();
      final label = watchStatusLabels[newStatus]?.toLowerCase() ?? newStatus;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            persist: false,
            duration: const Duration(seconds: 6),
            content: Text(
              isUndo
                  ? 'Modification annulée pour « ${item.movie.title} ».'
                  : '« ${item.movie.title} » : $label.',
            ),
            action: isUndo
                ? null
                : SnackBarAction(
                    label: 'Annuler',
                    onPressed: () {
                      final current = widget.authService.watchlist
                          .where((w) => w.movieId == item.movieId)
                          .firstOrNull;
                      if (current != null) {
                        _changeLibraryStatus(current, previous, isUndo: true);
                      }
                    },
                  ),
          ),
        );
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      _changingMovieIds.remove(item.movieId);
      if (mounted) _update(() {});
    }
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
      if (item.status != 'favorite')
        IconButton(
          tooltip: item.status == 'watched'
              ? 'Remettre à regarder'
              : 'Marquer comme vu',
          icon: Icon(
            item.status == 'watched'
                ? Icons.bookmark_add_outlined
                : Icons.check_circle_outline,
            color: colors.accent,
            size: 20,
          ),
          onPressed: _changingMovieIds.contains(item.movieId)
              ? null
              : () => _changeLibraryStatus(
                  item,
                  item.status == 'watched' ? 'to_watch' : 'watched',
                ),
        ),
      DropdownButton<String>(
        value: const ['to_watch', 'watched', 'favorite'].contains(item.status)
            ? item.status
            : 'to_watch',
        underline: const SizedBox.shrink(),
        items: [
          for (final entry in watchStatusLabels.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: _changingMovieIds.contains(item.movieId)
            ? null
            : (newStatus) {
                if (newStatus != null) _changeLibraryStatus(item, newStatus);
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
