import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/user.dart';
import '../../services/api_exception.dart';
import '../../theme/app_theme.dart';
import '../section_card.dart';

/// Importation en masse des séries TMDb : lancer / reprendre, suivre la progression.
///
/// Le serveur exécute l'import en tâche de fond et enregistre sa progression ; ce panneau
/// l'interroge toutes les quelques secondes tant qu'il est « en cours ». Relancer après une
/// interruption reprend là où il s'était arrêté (les séries déjà présentes sont ignorées).
class SeriesImportPanel extends StatefulWidget {
  final Future<SeriesImportJob?> Function() loadLatest;
  final Future<SeriesImportJob> Function(int target) start;

  /// Appelé quand un import se termine, pour actualiser les statistiques.
  final VoidCallback? onFinished;
  final int target;
  final Duration pollEvery;

  const SeriesImportPanel({
    super.key,
    required this.loadLatest,
    required this.start,
    this.onFinished,
    this.target = 1000,
    this.pollEvery = const Duration(seconds: 3),
  });

  @override
  State<SeriesImportPanel> createState() => _SeriesImportPanelState();
}

class _SeriesImportPanelState extends State<SeriesImportPanel> {
  SeriesImportJob? _job;
  bool _loading = true;
  bool _starting = false;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final previous = _job;
      final job = await widget.loadLatest();
      if (!mounted) return;
      setState(() {
        _job = job;
        _loading = false;
        _error = null;
      });
      _schedulePolling(job);
      if (previous != null &&
          previous.isRunning &&
          !(job?.isRunning ?? false)) {
        widget.onFinished?.call();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = ApiException.from(e).message;
      });
    }
  }

  void _schedulePolling(SeriesImportJob? job) {
    _timer?.cancel();
    if (job != null && job.isRunning) {
      _timer = Timer(widget.pollEvery, _refresh);
    }
  }

  Future<void> _start() async {
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final job = await widget.start(widget.target);
      if (!mounted) return;
      setState(() => _job = job);
      _schedulePolling(job);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  String _statusText(SeriesImportJob job) => switch (job.status) {
    'running' => 'Import en cours…',
    'completed' => 'Import terminé',
    'interrupted' => 'Import interrompu',
    _ => 'Import arrêté',
  };

  /// Bloc de suivi d'un import : statut, compteur, barre de progression et détail.
  List<Widget> _jobProgress(CineBookColors colors, SeriesImportJob job) {
    return [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 4,
        children: [
          Text(
            _statusText(job),
            style: TextStyle(
              color: colors.textPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
          Text(
            '${job.seriesInCatalog} / ${job.target} séries',
            key: const ValueKey('series-import-count'),
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
        ],
      ),
      const SizedBox(height: 8),
      LinearProgressIndicator(
        key: const ValueKey('series-import-progress'),
        value: job.progress,
        minHeight: 6,
      ),
      const SizedBox(height: 8),
      Text(
        '${job.imported} nouvelles · ${job.skipped} déjà présentes · ${job.failed} en erreur',
        style: TextStyle(color: colors.textMuted, fontSize: 11),
      ),
      if (job.message != null) ...[
        const SizedBox(height: 4),
        Text(
          job.message!,
          style: TextStyle(
            color: job.status == 'failed' ? colors.ruby : colors.textMuted,
            fontSize: 11,
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final job = _job;
    final running = job?.isRunning ?? false;
    final inCatalog = job?.seriesInCatalog ?? 0;
    final label = running
        ? 'Import en cours'
        : job == null
        ? 'Importer ${widget.target} séries'
        : inCatalog >= widget.target
        ? 'Relancer la vérification'
        : 'Reprendre l’import';

    return SectionCard(
      key: const ValueKey('series-import-panel'),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('SÉRIES TV (TMDB)', style: sectionLabelStyle(colors.accent)),
          const SizedBox(height: 8),
          Text(
            'Ajoute des séries variées (classiques, populaires, récentes, plusieurs pays) '
            'sans toucher aux films ni aux comptes. Les séries déjà importées sont ignorées : '
            'on peut relancer sans risque après une interruption.',
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 12,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          if (_loading)
            const LinearProgressIndicator()
          else if (job != null) ...[
            ..._jobProgress(colors, job),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: colors.ruby, fontSize: 12)),
          ],
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: ElevatedButton.icon(
              key: const ValueKey('series-import-button'),
              onPressed: running || _starting || _loading ? null : _start,
              icon: const Icon(Icons.live_tv_outlined, size: 18),
              label: Text(label),
            ),
          ),
        ],
      ),
    );
  }
}
