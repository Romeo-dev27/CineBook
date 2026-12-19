part of '../user_profile_screen.dart';

extension _ProfileHistoryTab on _UserProfileScreenState {
  Widget _buildHistoryTab(CineBookColors colors) {
    // Sur écran étroit, le bouton passe sous le titre.
    final header = _historyHeader(colors);

    final status = _historyStatus(colors);

    Widget tile(BuildContext context, int index) {
      final h = _history[index];
      return _buildMiniMovieTile(
        colors: colors,
        movie: h.movie,
        subtitle:
            'Consulté le ${_formatDate(h.viewedAt)} • ${h.movie.genres.take(2).join(' · ')}',
      );
    }

    Widget gap(BuildContext context, int index) => const SizedBox(height: 10);

    // Écran bas (paysage) : l'en-tête défile avec la liste.
    final isShort = MediaQuery.sizeOf(context).height < 500;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 20, vertical: isShort ? 0 : 20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: isShort
              ? CustomScrollView(
                  slivers: [
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                    SliverToBoxAdapter(child: header),
                    const SliverToBoxAdapter(child: SizedBox(height: 16)),
                    if (status != null)
                      SliverToBoxAdapter(child: status)
                    else
                      SliverList.separated(
                        itemCount: _history.length,
                        separatorBuilder: gap,
                        itemBuilder: tile,
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    const SizedBox(height: 16),
                    Expanded(
                      child:
                          status ??
                          ListView.separated(
                            itemCount: _history.length,
                            separatorBuilder: gap,
                            itemBuilder: tile,
                          ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _historyHeader(CineBookColors colors) {
    // Sur écran étroit, le bouton passe sous le titre.
    return LayoutBuilder(
      builder: (context, constraints) {
        final heading = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Fiches récemment consultées',
              style: TextStyle(
                fontFamily: AppTheme.displayFont,
                fontSize: 22,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Historique des fiches de films explorées sur CineBook (distinct des films visionnés).',
              style: TextStyle(color: colors.textMuted, fontSize: 12),
            ),
          ],
        );
        final clearButton = _history.isEmpty
            ? null
            : OutlinedButton.icon(
                onPressed: _clearHistory,
                icon: Icon(
                  Icons.delete_sweep_outlined,
                  color: colors.ruby,
                  size: 18,
                ),
                label: Text(
                  'Effacer l’historique',
                  style: TextStyle(color: colors.ruby),
                ),
              );
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              if (clearButton != null) ...[
                const SizedBox(height: 8),
                clearButton,
              ],
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: heading),
            ?clearButton,
          ],
        );
      },
    );
  }

  Widget? _historyStatus(CineBookColors colors) {
    return _historyError != null
        ? Center(
            child: LoadErrorNotice(
              message: 'Historique non chargé. $_historyError',
              onRetry: _isRetryingHistory ? null : _retryHistory,
            ),
          )
        : _history.isEmpty
        ? Center(
            child: Text(
              'Aucune fiche de film consultée récemment.',
              style: TextStyle(color: colors.textSecondary),
            ),
          )
        : null;
  }

  Widget _buildMiniMovieTile({
    required CineBookColors colors,
    required MovieBrief movie,
    required String subtitle,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          _posterThumb(colors, movie.posterUrl),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              onTap: () => widget.onOpenDetails(movie),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${movie.title} (${movie.year})${movie.isSeries ? ' · Série' : ''}',
                    style: TextStyle(
                      fontFamily: AppTheme.displayFont,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.textSecondary, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Ajouter au mix',
            icon: Icon(Icons.auto_awesome, color: colors.accent, size: 18),
            onPressed: () => widget.onAddToMix(movie),
          ),
          IconButton(
            tooltip: 'Ouvrir les détails',
            icon: const Icon(Icons.chevron_right),
            onPressed: () => widget.onOpenDetails(movie),
          ),
        ],
      ),
    );
  }

  Widget _posterThumb(CineBookColors colors, String? url) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: url != null
          ? Image.network(
              url,
              width: 44,
              height: 66,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) =>
                  _placeholderPoster(colors),
            )
          : _placeholderPoster(colors),
    );
  }

  Widget _placeholderPoster(CineBookColors colors) {
    return Container(
      width: 44,
      height: 66,
      color: colors.posterPlaceholder,
      child: Icon(Icons.movie_outlined, color: colors.textMuted, size: 20),
    );
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return 'Récemment';
    final local = dt.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }
}
