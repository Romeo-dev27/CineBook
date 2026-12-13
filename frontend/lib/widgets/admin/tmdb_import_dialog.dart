import 'package:flutter/material.dart';
import '../../models/user.dart';
import '../../services/api_exception.dart';
import '../../theme/app_theme.dart';

part 'tmdb_result_tile.dart';

/// Recherche un film sur TMDb et l'importe dans le catalogue.
class TmdbImportDialog extends StatefulWidget {
  final Future<List<TmdbSearchResult>> Function(String query, int? year) search;

  /// Importe le film puis actualise le tableau de bord.
  final Future<void> Function(TmdbSearchResult item) importMovie;
  final void Function(TmdbSearchResult item) onImported;

  const TmdbImportDialog({
    super.key,
    required this.search,
    required this.importMovie,
    required this.onImported,
  });

  @override
  State<TmdbImportDialog> createState() => _TmdbImportDialogState();
}

class _TmdbImportDialogState extends State<TmdbImportDialog> {
  final _query = TextEditingController();
  final _year = TextEditingController();
  List<TmdbSearchResult> _results = [];
  bool _searching = false;
  int? _importingId;
  String? _error;

  static const _emptyHint = Center(
    child: Text(
      'Recherchez un film sur TMDb pour l’importer avec analyse couleur et tags.',
      textAlign: TextAlign.center,
    ),
  );

  @override
  void dispose() {
    _query.dispose();
    _year.dispose();
    super.dispose();
  }

  void _update(VoidCallback change) {
    if (mounted) setState(change);
  }

  Future<void> _runSearch() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    _update(() {
      _searching = true;
      _error = null;
    });
    try {
      final results = await widget.search(
        query,
        int.tryParse(_year.text.trim()),
      );
      _update(() {
        _results = results;
        _searching = false;
      });
    } catch (e) {
      _update(() {
        _error = ApiException.from(e).message;
        _searching = false;
      });
    }
  }

  Future<void> _import(TmdbSearchResult item) async {
    _update(() {
      _importingId = item.tmdbId;
      _error = null;
    });
    try {
      await widget.importMovie(item);
      if (mounted) Navigator.of(context).pop();
      widget.onImported(item);
    } catch (e) {
      _update(() {
        _importingId = null;
        _error = ApiException.from(e).message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 600;
    // Petit écran : tout le dialogue défile, clavier ouvert compris.
    final compact = narrow || size.height < 500;

    return AlertDialog(
      scrollable: compact,
      insetPadding: compact
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 12)
          : null,
      contentPadding: compact ? const EdgeInsets.fromLTRB(16, 12, 16, 8) : null,
      title: const Text('Importer un film depuis TMDb'),
      content: compact ? _compactContent(narrow) : _roomyContent(narrow),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    );
  }

  Widget _compactContent(bool narrow) {
    return SizedBox(
      width: 600,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._searchForm(narrow),
          if (_searching)
            const Center(child: CircularProgressIndicator())
          else if (_results.isEmpty)
            _emptyHint
          else
            for (final (index, item) in _results.indexed) ...[
              if (index > 0) const Divider(height: 12),
              _resultTile(item, narrow),
            ],
        ],
      ),
    );
  }

  Widget _roomyContent(bool narrow) {
    return SizedBox(
      width: 600,
      height: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._searchForm(narrow),
          Expanded(
            child: _searching
                ? const Center(child: CircularProgressIndicator())
                : _results.isEmpty
                ? _emptyHint
                : ListView.separated(
                    itemCount: _results.length,
                    separatorBuilder: (context, i) => const Divider(height: 12),
                    itemBuilder: (context, i) =>
                        _resultTile(_results[i], narrow),
                  ),
          ),
        ],
      ),
    );
  }

  List<Widget> _searchForm(bool narrow) {
    final titleField = TextField(
      controller: _query,
      decoration: const InputDecoration(
        labelText: 'Titre TMDb',
        hintText: 'ex: Dune, Parasite...',
      ),
      onSubmitted: (_) => _runSearch(),
    );
    final yearField = TextField(
      controller: _year,
      keyboardType: TextInputType.number,
      decoration: const InputDecoration(labelText: 'Année'),
      onSubmitted: (_) => _runSearch(),
    );
    final searchButton = ElevatedButton(
      onPressed: _searching ? null : _runSearch,
      child: const Text('Chercher'),
    );
    final yearAndButton = <Widget>[
      Expanded(child: yearField),
      const SizedBox(width: 8),
      searchButton,
    ];
    return [
      if (narrow) ...[
        titleField,
        const SizedBox(height: 8),
        Row(children: yearAndButton),
      ] else
        Row(
          children: [
            Expanded(flex: 3, child: titleField),
            const SizedBox(width: 8),
            ...yearAndButton,
          ],
        ),
      const SizedBox(height: 12),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            _error!,
            style: TextStyle(color: context.cineColors.ruby, fontSize: 12),
          ),
        ),
    ];
  }
}
