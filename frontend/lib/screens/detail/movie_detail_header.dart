part of '../movie_detail_screen.dart';

extension _MovieDetailHeader on _MovieDetailScreenState {
  Widget _buildHeader(CineBookColors colors, MovieBrief movie) {
    final detail = _detail;
    final isDesktop = MediaQuery.sizeOf(context).width >= 760;
    final poster = _poster(colors, movie, isDesktop);

    final info = _info(colors, movie, detail, isDesktop);

    if (isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          poster,
          const SizedBox(width: 24),
          Expanded(child: info),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [poster, const SizedBox(height: 18), info],
    );
  }

  Widget _poster(CineBookColors colors, MovieBrief movie, bool isDesktop) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        width: isDesktop ? 260 : 170,
        height: (isDesktop ? 260 : 170) * 1.5,
        child: movie.posterUrl != null
            ? Image.network(
                movie.posterUrl!,
                fit: BoxFit.cover,
                cacheWidth:
                    ((isDesktop ? 260 : 170) *
                            MediaQuery.devicePixelRatioOf(context))
                        .round(),
                semanticLabel: 'Affiche de ${movie.title}',
                errorBuilder: (context, error, stackTrace) =>
                    _buildPlaceholder(colors),
              )
            : _buildPlaceholder(colors),
      ),
    );
  }

  /// Disponibilités dans le pays choisi : badges (abonnement, gratuit), puis location et achat à part.
  /// Aucune donnée pour ce pays : rien n'est affiché (ce n'est pas une erreur).
  List<Widget> _availability(MovieBrief movie, MovieDetail? detail) {
    final country = WatchCountryScope.of(context);
    // La fiche détaillée (location/achat compris) arrive après le résumé : on prend la plus complète.
    final providers = (detail ?? movie).providersFor(country);
    final hasBadges = providers.any((p) => p.isBadge);
    final hasStores = providers.any((p) => p.isRental || p.isPurchase);
    if (!hasBadges && !hasStores) return const [];
    return [
      const SizedBox(height: 14),
      if (hasBadges)
        StreamingBadges(providers: providers, logoSize: 20, showHeader: true),
      if (hasStores) ...[
        if (hasBadges) const SizedBox(height: 6),
        StoreOffers(providers: providers),
      ],
      const JustWatchAttribution(),
    ];
  }

  /// Lien discret vers la fiche IMDb exacte du titre (critiques, distribution, notes).
  /// Affiché seulement quand l'identifiant IMDb est connu et valide.
  Widget _imdbLink(CineBookColors colors, MovieBrief movie) {
    final uri = _imdbUri!;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Semantics(
          link: true,
          label:
              'Voir les critiques de ${movie.title} sur IMDb (nouvel onglet)',
          excludeSemantics: true,
          child: externalLink(
            uri: uri,
            builder: (context, onTap) => InkWell(
              key: const ValueKey('imdb-link'),
              borderRadius: BorderRadius.circular(3),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.rate_review_outlined,
                      size: 14,
                      color: colors.cyan,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        movie.isSeries
                            ? 'Voir les critiques de la série sur IMDb'
                            : 'Voir les critiques du film sur IMDb',
                        style: TextStyle(
                          color: colors.cyan,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.open_in_new, size: 12, color: colors.cyan),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _info(
    CineBookColors colors,
    MovieBrief movie,
    MovieDetail? detail,
    bool isDesktop,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          movie.title,
          style: TextStyle(
            fontFamily: AppTheme.displayFont,
            color: colors.textPrimary,
            fontSize: isDesktop ? 34 : 26,
            fontWeight: FontWeight.w600,
            height: 1.1,
          ),
        ),
        if (detail?.originalTitle != null &&
            detail!.originalTitle != movie.title) ...[
          const SizedBox(height: 6),
          Text(
            detail.originalTitle!,
            style: TextStyle(color: colors.textMuted, fontSize: 12),
          ),
        ],
        const SizedBox(height: 10),
        _facts(colors, movie, detail),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ...movie.genres.map((genre) => _buildChip(colors, genre)),
            ...movie.atmosphereTags
                .take(6)
                .map((tag) => _buildChip(colors, tag)),
          ],
        ),
        ..._availability(movie, detail),
        if (_imdbUri != null) _imdbLink(colors, movie),
        if (detail?.overview != null && detail!.overview!.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            detail.overview!,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 13,
              height: 1.6,
            ),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          'Rythme : ${movie.pacing < 0.34
              ? 'contemplatif'
              : movie.pacing < 0.67
              ? 'modéré'
              : 'soutenu'}',
          style: TextStyle(
            color: colors.cyan,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (detail?.colorPalette != null) ...[
          const SizedBox(height: 10),
          _paletteChips(colors, detail!),
        ],
      ],
    );
  }

  Widget _facts(CineBookColors colors, MovieBrief movie, MovieDetail? detail) {
    final seasons = detail?.numberOfSeasons;
    final episodes = detail?.numberOfEpisodes;
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (movie.isSeries)
          Container(
            key: const ValueKey('series-label'),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: colors.accent.withValues(alpha: 0.6)),
            ),
            child: Text(
              'SÉRIE',
              style: TextStyle(
                color: colors.accent,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
              ),
            ),
          ),
        Text(
          '${movie.year}',
          style: TextStyle(color: colors.textSecondary, fontSize: 12),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star_rounded, color: colors.gold, size: 16),
            const SizedBox(width: 4),
            Text(
              '${movie.voteAverage.toStringAsFixed(1)}/10',
              style: TextStyle(color: colors.textPrimary, fontSize: 12),
            ),
          ],
        ),
        Text(
          '${movie.voteCount} avis',
          style: TextStyle(color: colors.textMuted, fontSize: 11),
        ),
        if (seasons != null && seasons > 0)
          Text(
            '$seasons saison${seasons > 1 ? 's' : ''}'
            '${episodes != null && episodes > 0 ? ' · $episodes épisode${episodes > 1 ? 's' : ''}' : ''}',
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
        if (detail?.statusLabel != null && movie.isSeries)
          _buildChip(colors, detail!.statusLabel!),
      ],
    );
  }

  /// Liste des saisons d'une série (la saison 0 de TMDb correspond aux « Épisodes spéciaux »).
  Widget _seasonsSection(CineBookColors colors, MovieDetail detail) {
    final seasons = detail.seasons.where((s) => s.episodeCount > 0).toList();
    if (seasons.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('seasons-section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'SAISONS ET ÉPISODES',
          style: TextStyle(
            color: colors.accent,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final season in seasons)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceElevated,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      season.seasonNumber == 0
                          ? 'Épisodes spéciaux'
                          : 'Saison ${season.seasonNumber}',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${season.episodeCount} épisode${season.episodeCount > 1 ? 's' : ''}'
                      '${season.airDate != null && season.airDate!.length >= 4 ? ' · ${season.airDate!.substring(0, 4)}' : ''}',
                      style: TextStyle(color: colors.textMuted, fontSize: 11),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _paletteChips(CineBookColors colors, MovieDetail detail) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _buildChip(
          colors,
          'Chaleur ${(detail.colorPalette!.warmth * 100).toInt()}%',
        ),
        _buildChip(
          colors,
          'Luminosité ${(detail.colorPalette!.avgBrightness * 100).toInt()}%',
        ),
        _buildChip(
          colors,
          'Contraste ${(detail.colorPalette!.contrast * 100).toInt()}%',
        ),
      ],
    );
  }

  Widget _buildChip(CineBookColors colors, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: colors.border),
      ),
      child: Text(
        label,
        style: TextStyle(color: colors.textSecondary, fontSize: 10),
      ),
    );
  }

  Widget _buildPlaceholder(CineBookColors colors) {
    return ColoredBox(
      color: colors.posterPlaceholder,
      child: Center(
        child: Icon(Icons.movie_outlined, color: colors.textMuted, size: 32),
      ),
    );
  }
}
