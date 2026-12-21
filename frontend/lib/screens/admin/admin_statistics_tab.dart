part of '../admin_dashboard_screen.dart';

extension _AdminStatisticsTab on _AdminDashboardScreenState {
  Future<void> _loadStatistics() async {
    _update(() {
      _isLoadingStats = true;
      _statsError = null;
    });
    try {
      final stats = await _adminService.getStatistics();
      if (mounted) {
        _update(() {
          _statistics = stats;
          _statsLoadedAt = DateTime.now();
          _isLoadingStats = false;
        });
      }
    } catch (e) {
      if (mounted) {
        _update(() {
          // Jamais de chiffres périmés présentés comme à jour.
          _statistics = null;
          _statsError = ApiException.from(e).message;
          _isLoadingStats = false;
        });
      }
    }
  }

  Widget _buildStatisticsTab(CineBookColors colors) {
    final stats = _statistics;
    final Widget content;
    if (_isLoadingStats && stats == null) {
      content = const Padding(
        padding: EdgeInsets.only(top: 80),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (stats == null) {
      content = Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Center(
          child: LoadErrorNotice(
            message: _statsError ?? 'Impossible de charger les statistiques.',
            onRetry: _isLoadingStats ? null : _loadStatistics,
          ),
        ),
      );
    } else {
      content = AdminStatisticsView(stats: stats);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_statusBar(colors), const SizedBox(height: 16), content],
          ),
        ),
      ),
    );
  }

  /// État du système : disponibilité déduite de la dernière requête réellement effectuée.
  Widget _statusBar(CineBookColors colors) {
    final ok = _statistics != null;
    final loading = _isLoadingStats;
    final label = loading
        ? 'Actualisation…'
        : ok
        ? 'API disponible'
        : 'Données indisponibles';
    final color = loading
        ? colors.textMuted
        : ok
        ? colors.emerald
        : colors.ruby;
    final at = _statsLoadedAt;
    return Wrap(
      spacing: 16,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.circle, size: 10, color: color),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(color: colors.textPrimary)),
          ],
        ),
        if (at != null && ok)
          Text(
            'Statistiques actualisées à '
            '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
            style: TextStyle(color: colors.textMuted, fontSize: 12),
          ),
        TextButton.icon(
          onPressed: loading ? null : _loadStatistics,
          icon: const Icon(Icons.refresh, size: 16),
          label: const Text('Actualiser les statistiques'),
        ),
      ],
    );
  }
}
