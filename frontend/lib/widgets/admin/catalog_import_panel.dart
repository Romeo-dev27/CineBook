import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/user.dart';
import '../../services/api_exception.dart';
import '../../theme/app_theme.dart';
import '../section_card.dart';

/// Importation en masse depuis TMDb : choisir films ou séries, choisir combien de
/// nouveaux titres ajouter, lancer, puis suivre la progression.
///
/// Le serveur exécute l'import en tâche de fond et enregistre sa progression ; ce panneau
/// l'interroge toutes les quelques secondes tant qu'il est « en cours ». Les bornes de
/// quantité sont vérifiées ici pour le confort, et surtout par le serveur.
class CatalogImportPanel extends StatefulWidget {
  /// Maximum par opération (même valeur que MAX_IMPORT_QUANTITY côté serveur).
  static const int maxQuantity = 500;
  static const List<int> presets = [10, 100];

  final Future<CatalogImportJob?> Function() loadLatest;
  final Future<CatalogImportJob> Function(String mediaType, int quantity) start;

  /// Appelé quand un import se termine, pour actualiser les statistiques.
  final VoidCallback? onFinished;
  final Duration pollEvery;

  const CatalogImportPanel({
    super.key,
    required this.loadLatest,
    required this.start,
    this.onFinished,
    this.pollEvery = const Duration(seconds: 3),
  });

  @override
  State<CatalogImportPanel> createState() => _CatalogImportPanelState();
}

class _CatalogImportPanelState extends State<CatalogImportPanel> {
  final _customController = TextEditingController();
  CatalogImportJob? _job;
  String _mediaType = 'movie';
  int? _preset = CatalogImportPanel.presets.first; // null : quantité libre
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
    _customController.dispose();
    super.dispose();
  }

  /// Quantité choisie, ou null si la saisie libre est vide ou hors limites.
  int? get _quantity {
    if (_preset != null) return _preset;
    final value = int.tryParse(_customController.text);
    if (value == null || value < 1 || value > CatalogImportPanel.maxQuantity) {
      return null;
    }
    return value;
  }

  String _noun(String mediaType, int count) =>
      mediaType == 'tv' ? (count > 1 ? 'séries' : 'série') : (count > 1 ? 'films' : 'film');

  Future<void> _refresh() async {
    try {
      final previous = _job;
      final job = await widget.loadLatest();
      if (!mounted) return;
      setState(() {
        if (_loading && job != null) _mediaType = job.mediaType;
        _job = job;
        _loading = false;
        _error = null;
      });
      _schedulePolling();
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
      _schedulePolling(); // coupure passagère : le suivi continue
    }
  }

  void _schedulePolling() {
    _timer?.cancel();
    if (_job?.isRunning ?? false) {
      _timer = Timer(widget.pollEvery, _refresh);
    }
  }

  Future<void> _start(String mediaType, int quantity) async {
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final job = await widget.start(mediaType, quantity);
      if (!mounted) return;
      setState(() => _job = job);
      _schedulePolling();
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  String _statusText(CatalogImportJob job) {
    final kind = job.mediaType == 'tv' ? 'séries' : 'films';
    return switch (job.status) {
      'running' => 'Import en cours ($kind)…',
      'completed' => 'Import terminé ($kind)',
      'interrupted' => 'Import interrompu ($kind)',
      _ => 'Import arrêté ($kind)',
    };
  }

  /// Bloc de suivi d'un import : statut, compteur, barre de progression et détail.
  List<Widget> _jobProgress(CineBookColors colors, CatalogImportJob job) {
    final quantity = job.quantity;
    return [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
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
            quantity != null
                ? '${job.imported} / $quantity · ${job.inCatalog} au catalogue'
                : '${job.inCatalog} / ${job.target} au catalogue',
            key: const ValueKey('catalog-import-count'),
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
        ],
      ),
      const SizedBox(height: 8),
      LinearProgressIndicator(
        key: const ValueKey('catalog-import-progress'),
        value: job.progress,
        minHeight: 6,
      ),
      const SizedBox(height: 8),
      Text(
        '${job.imported} ajoutés · ${job.skipped} déjà présents (ignorés) · ${job.failed} en erreur',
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

  Widget _mediaTypeToggle(bool enabled) {
    return SegmentedButton<String>(
      key: const ValueKey('catalog-import-type'),
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(
          value: 'movie',
          icon: Icon(Icons.movie_outlined, size: 16),
          label: Text('Films'),
        ),
        ButtonSegment(
          value: 'tv',
          icon: Icon(Icons.live_tv_outlined, size: 16),
          label: Text('Séries'),
        ),
      ],
      selected: {_mediaType},
      onSelectionChanged: enabled
          ? (selection) => setState(() => _mediaType = selection.first)
          : null,
    );
  }

  Widget _quantityChoice(bool enabled) {
    ChoiceChip chip(String label, int? value) => ChoiceChip(
      key: ValueKey('catalog-import-quantity-${value ?? 'custom'}'),
      label: Text(label),
      selected: _preset == value,
      onSelected: enabled ? (_) => setState(() => _preset = value) : null,
    );

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final value in CatalogImportPanel.presets) chip('+$value', value),
        chip('Autre quantité', null),
        if (_preset == null)
          SizedBox(
            width: 220,
            child: TextField(
              key: const ValueKey('catalog-import-custom'),
              controller: _customController,
              enabled: enabled,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                isDense: true,
                labelText: 'De 1 à ${CatalogImportPanel.maxQuantity}',
                errorText:
                    _customController.text.isNotEmpty && _quantity == null
                    ? 'Entre 1 et ${CatalogImportPanel.maxQuantity}'
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final job = _job;
    final running = job?.isRunning ?? false;
    final enabled = !running && !_starting && !_loading;
    final quantity = _quantity;
    final remaining = job?.remaining ?? 0;

    return SectionCard(
      key: const ValueKey('catalog-import-panel'),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('AJOUTER DES TITRES (TMDB)', style: sectionLabelStyle(colors.accent)),
          const SizedBox(height: 8),
          Text(
            'Ajoute de nouveaux titres, des plus votés aux moins votés sur TMDb. Ceux déjà '
            'présents sont ignorés et ne comptent pas dans la quantité demandée. '
            '${CatalogImportPanel.maxQuantity} titres au maximum par opération, sans limite '
            'sur la taille du catalogue.',
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 12,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          _mediaTypeToggle(enabled),
          const SizedBox(height: 12),
          _quantityChoice(enabled),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                key: const ValueKey('catalog-import-button'),
                onPressed: enabled && quantity != null
                    ? () => _start(_mediaType, quantity)
                    : null,
                icon: const Icon(Icons.download_outlined, size: 18),
                label: Text(
                  running
                      ? 'Import en cours'
                      : quantity == null
                      ? 'Importer'
                      : 'Importer $quantity ${_noun(_mediaType, quantity)}',
                ),
              ),
              if (job != null && remaining > 0)
                OutlinedButton.icon(
                  key: const ValueKey('catalog-import-resume'),
                  onPressed: enabled
                      ? () => _start(job.mediaType, remaining)
                      : null,
                  icon: const Icon(Icons.replay, size: 18),
                  label: Text(
                    'Reprendre : $remaining ${_noun(job.mediaType, remaining)}',
                  ),
                ),
            ],
          ),
          if (_loading) ...[
            const SizedBox(height: 14),
            const LinearProgressIndicator(),
          ] else if (job != null) ...[
            const SizedBox(height: 18),
            ..._jobProgress(colors, job),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: colors.ruby, fontSize: 12)),
          ],
        ],
      ),
    );
  }
}
