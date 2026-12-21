part of 'watchlist_drawer.dart';

extension _WatchlistDrawerItem on WatchlistDrawer {
  /// Les titres rangés dans les trois catégories de l'Espace Personnel
  /// (À regarder / Déjà vus / Favoris), chacune avec son compteur.
  List<Widget> _sectionedCards(
    BuildContext context,
    CineBookColors colors,
    List<WatchlistItem> items,
  ) {
    return [
      for (final section in watchlistSections) ...[
        _sectionHeader(colors, section, watchlistItemsOf(section.$1, items)),
        if (watchlistItemsOf(section.$1, items).isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              'Aucun titre dans « ${section.$2} ».',
              style: TextStyle(color: colors.textMuted, fontSize: 12),
            ),
          ),
        for (final item in watchlistItemsOf(section.$1, items))
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _buildWatchlistItemCard(context, colors, item),
          ),
        const SizedBox(height: 6),
      ],
    ];
  }

  Widget _sectionHeader(
    CineBookColors colors,
    (String, String, IconData) section,
    List<WatchlistItem> sectionItems,
  ) {
    final count = sectionItems.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(section.$3, color: colors.accent, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              section.$2,
              style: TextStyle(
                fontFamily: AppTheme.displayFont,
                fontSize: 18,
                color: colors.textPrimary,
              ),
            ),
          ),
          Text(
            '$count titre${count > 1 ? 's' : ''}',
            style: TextStyle(color: colors.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildWatchlistItemCard(
    BuildContext context,
    CineBookColors colors,
    WatchlistItem item,
  ) {
    final movie = item.movie;

    return Material(
      color: colors.background,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        onTap: onOpenDetails == null
            ? null
            : () {
                Navigator.of(context).pop();
                onOpenDetails!(movie);
              },
        borderRadius: BorderRadius.circular(4),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: colors.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardPoster(context, colors, movie),
                const SizedBox(width: 12),
                _cardDetails(context, colors, item, movie),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _cardPoster(
    BuildContext context,
    CineBookColors colors,
    MovieBrief movie,
  ) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: movie.posterUrl != null
          ? Image.network(
              movie.posterUrl!,
              width: 50,
              height: 75,
              cacheWidth: (50 * MediaQuery.devicePixelRatioOf(context)).round(),
              fit: BoxFit.cover,
              semanticLabel: 'Affiche de ${movie.title}',
              errorBuilder: (context, error, stackTrace) =>
                  _buildPlaceholder(colors),
            )
          : _buildPlaceholder(colors),
    );
  }

  Widget _cardDetails(
    BuildContext context,
    CineBookColors colors,
    WatchlistItem item,
    MovieBrief movie,
  ) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            movie.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppTheme.displayFont,
              color: colors.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                '${movie.isSeries ? 'Série · ' : ''}${movie.year}',
                style: TextStyle(color: colors.textSecondary, fontSize: 11),
              ),
              const SizedBox(width: 8),
              Icon(Icons.star, color: colors.gold, size: 12),
              const SizedBox(width: 3),
              Text(
                movie.voteAverage.toStringAsFixed(1),
                style: TextStyle(color: colors.textPrimary, fontSize: 11),
              ),
            ],
          ),
          if (movie
              .providersFor(WatchCountryScope.of(context))
              .any((p) => p.isBadge)) ...[
            const SizedBox(height: 6),
            StreamingBadges(
              providers: movie.providersFor(WatchCountryScope.of(context)),
              logoSize: 14,
              showHeader: false,
              maxBadges: 2,
            ),
          ],
          const SizedBox(height: 8),
          _statusRow(context, colors, item, movie),
        ],
      ),
    );
  }

  Widget _statusRow(
    BuildContext context,
    CineBookColors colors,
    WatchlistItem item,
    MovieBrief movie,
  ) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        InkWell(
          onTap: () {
            onSelectMovie(movie);
            Navigator.of(context).pop();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.1),
              border: Border.all(color: colors.accent.withValues(alpha: 0.45)),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_awesome, color: colors.accent, size: 12),
                const SizedBox(width: 4),
                Text(
                  'Recommander',
                  style: TextStyle(
                    color: colors.accent,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        IconButton(
          icon: Icon(Icons.delete_outline, color: colors.textMuted, size: 18),
          tooltip: 'Retirer de la watchlist',
          onPressed: () async {
            try {
              await authService.removeFromWatchlist(item.movieId);
            } catch (e) {
              if (context.mounted && errorMessageFor(e) != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Le film n’a pas pu être retiré. Réessaie.'),
                  ),
                );
              }
            }
          },
        ),
      ],
    );
  }

  Widget _buildPlaceholder(CineBookColors colors) {
    return Container(
      width: 50,
      height: 75,
      color: colors.posterPlaceholder,
      child: Icon(Icons.movie, color: colors.textMuted, size: 22),
    );
  }
}
