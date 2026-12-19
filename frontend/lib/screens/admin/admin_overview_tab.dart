part of '../admin_dashboard_screen.dart';

extension _AdminOverviewTab on _AdminDashboardScreenState {
  Widget _buildOverviewTab(CineBookColors colors) {
    if (_isLoadingOverview) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_overviewError != null || _overview == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _overviewError ?? 'Impossible de charger les statistiques.',
              style: TextStyle(color: colors.ruby),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _loadOverview,
              child: const Text('Réessayer'),
            ),
          ],
        ),
      );
    }

    final ov = _overview!;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _overviewStats(colors, ov),
              const SizedBox(height: 20),
              SeriesImportPanel(
                loadLatest: _adminService.getLatestSeriesImport,
                start: (target) =>
                    _adminService.startSeriesImport(target: target),
                onFinished: _loadOverview,
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  SizedBox(
                    width: 500,
                    child: _buildBreakdownCard(
                      colors,
                      title: 'GENRES LES PLUS REPRÉSENTÉS',
                      stats: ov.topGenres,
                    ),
                  ),
                  SizedBox(
                    width: 500,
                    child: _buildBreakdownCard(
                      colors,
                      title: 'ATMOSPHÈRES DOMINANTES',
                      stats: ov.topAtmosphereTags,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _recentUsersCard(colors, ov),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overviewStats(CineBookColors colors, AdminOverview ov) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        _statCard(
          colors,
          'Utilisateurs inscrits',
          '${ov.totalUsers}',
          '${ov.activeUsers} actifs · ${ov.adminCount} admin(s)',
          Icons.people_outline,
        ),
        _statCard(
          colors,
          'Films et séries au catalogue',
          '${ov.totalMovies + ov.totalSeries}',
          '${ov.totalMovies} films · ${ov.totalSeries} séries · note moyenne ${ov.avgMovieRating.toStringAsFixed(2)}/10',
          Icons.movie_outlined,
        ),
        _statCard(
          colors,
          'Entrées Watchlist',
          '${ov.totalWatchlistItems}',
          '${ov.totalHistoryItems} consultations récentes',
          Icons.bookmarks_outlined,
        ),
      ],
    );
  }

  Widget _recentUsersCard(CineBookColors colors, AdminOverview ov) {
    return SectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'INSCRIPTIONS RÉCENTES',
            style: sectionLabelStyle(colors.accent),
          ),
          const SizedBox(height: 12),
          ...ov.recentUsers.map(
            (u) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: UserAvatar(
                avatarUrl: u.avatarUrl,
                initials: u.effectiveName.substring(0, 1).toUpperCase(),
                size: 36,
              ),
              title: Text(
                u.effectiveName,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                '${u.email} • Inscrit le ${_formatDate(u.createdAt)}',
                style: TextStyle(color: colors.textMuted, fontSize: 12),
              ),
              trailing: _roleChip(colors, u.role, u.isActive),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statCard(
    CineBookColors colors,
    String label,
    String value,
    String subtitle,
    IconData icon,
  ) {
    return Container(
      width: 320,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: colors.surfaceElevated,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: colors.border),
            ),
            child: Icon(icon, color: colors.gold, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontFamily: AppTheme.displayFont,
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(color: colors.textMuted, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBreakdownCard(
    CineBookColors colors, {
    required String title,
    required List<GenreCountStat> stats,
  }) {
    return SectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: sectionLabelStyle(colors.accent)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: stats
                .map(
                  (s) => Chip(
                    label: Text('${s.name} (${s.count})'),
                    backgroundColor: colors.background,
                    side: BorderSide(color: colors.border),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}
