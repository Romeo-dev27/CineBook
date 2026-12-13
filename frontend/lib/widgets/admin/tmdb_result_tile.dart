part of 'tmdb_import_dialog.dart';

extension _TmdbResultTile on _TmdbImportDialogState {
  Widget _resultTile(TmdbSearchResult item, bool narrow) {
    final summary = _summary(item);
    final action = item.alreadyInCatalog
        ? const Chip(label: Text('Déjà présent'))
        : ElevatedButton(
            onPressed: _importingId != null ? null : () => _import(item),
            child: Text(_importingId == item.tmdbId ? 'Import...' : 'Importer'),
          );
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [summary, const SizedBox(height: 4), action],
      );
    }
    return Row(
      children: [
        Expanded(child: summary),
        action,
      ],
    );
  }

  Widget _summary(TmdbSearchResult item) {
    const placeholder = SizedBox(width: 40, height: 60);
    return Row(
      children: [
        if (item.posterUrl != null)
          Image.network(
            item.posterUrl!,
            width: 40,
            height: 60,
            fit: BoxFit.cover,
            errorBuilder: (c, e, s) => placeholder,
          )
        else
          placeholder,
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${item.title} (${item.year})',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                'TMDb #${item.tmdbId} • ★ ${item.voteAverage.toStringAsFixed(1)}',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
