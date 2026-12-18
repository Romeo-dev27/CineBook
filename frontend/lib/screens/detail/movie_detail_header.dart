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
        _facts(colors, movie),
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
        if (movie.streamingProviders.isNotEmpty) ...[
          const SizedBox(height: 14),
          StreamingBadges(
            providers: movie.streamingProviders,
            logoSize: 20,
            showHeader: true,
          ),
        ],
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

  Widget _facts(CineBookColors colors, MovieBrief movie) {
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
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
