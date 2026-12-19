part of '../movie_library_screen.dart';

extension _LibraryFilters on _MovieLibraryScreenState {
  /// Barre de filtres : une seule ligne sur grand écran (recherche, trois
  /// filtres, tri), deux lignes sur tablette, et sur mobile la recherche puis
  /// des filtres défilant à l'horizontale, alignés à gauche.
  Widget _buildFilters(CineBookColors colors) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isWide = width >= 980;
        final isCompact = width < 620;
        final filters = [
          _buildDropdown(
            label: 'Genre',
            value: _genre,
            options: ['Tous', ..._genres],
            onChanged: (value) => _setFilter(() => _genre = value),
          ),
          _buildDropdown(
            label: 'Ambiance',
            value: _tag,
            options: ['Tous', ..._tags],
            onChanged: (value) => _setFilter(() => _tag = value),
          ),
          _buildDropdown(
            label: 'Plateforme',
            value: _provider,
            options: _MovieLibraryScreenState._providerOptions,
            onChanged: (value) => _setFilter(() => _provider = value),
          ),
        ];
        final hasFilters =
            _genre != 'Tous' || _tag != 'Tous' || _provider != 'Tous';
        final reset = hasFilters
            ? TextButton.icon(
                onPressed: () => _setFilter(() {
                  _genre = 'Tous';
                  _tag = 'Tous';
                  _provider = 'Tous';
                }),
                icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                label: const Text('Réinitialiser'),
              )
            : null;
        return Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(bottom: BorderSide(color: colors.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildMediaTypeToggle(isCompact),
              const SizedBox(height: 10),
              _buildFilterRows(colors, filters, reset, isWide, isCompact),
            ],
          ),
        );
      },
    );
  }

  /// Sélecteur Tout / Films / Séries (valeurs « all », « movie », « tv » de l'API).
  Widget _buildMediaTypeToggle(bool isCompact) {
    final toggle = SegmentedButton<String>(
      key: const ValueKey('media-type-toggle'),
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: 'all', label: Text('Tout')),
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
      onSelectionChanged: (selection) =>
          _setFilter(() => _mediaType = selection.first),
    );
    return isCompact
        ? SizedBox(width: double.infinity, child: toggle)
        : Align(alignment: Alignment.centerLeft, child: toggle);
  }

  Widget _buildFilterRows(
    CineBookColors colors,
    List<Widget> filters,
    Widget? reset,
    bool isWide,
    bool isCompact,
  ) {
    return Builder(
      builder: (context) {
        return isWide
              ? Row(
                  children: [
                    Expanded(flex: 3, child: _buildSearchField(colors)),
                    for (final filter in filters) ...[
                      const SizedBox(width: 10),
                      Expanded(child: filter),
                    ],
                    const SizedBox(width: 10),
                    _buildSortDropdown(),
                    if (reset != null) ...[const SizedBox(width: 6), reset],
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isCompact) ...[
                      _buildSearchField(colors),
                      const SizedBox(height: 10),
                      _buildSortDropdown(),
                    ] else
                      Row(
                        children: [
                          Expanded(child: _buildSearchField(colors)),
                          const SizedBox(width: 10),
                          _buildSortDropdown(),
                        ],
                      ),
                    const SizedBox(height: 10),
                    if (isCompact)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        // Marge haute : le libellé flottant des champs ne doit
                        // pas être rogné par la zone de défilement.
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          children: [
                            for (var i = 0; i < filters.length; i++) ...[
                              if (i > 0) const SizedBox(width: 10),
                              SizedBox(width: 170, child: filters[i]),
                            ],
                            if (reset != null) ...[
                              const SizedBox(width: 6),
                              reset,
                            ],
                          ],
                        ),
                      )
                    else
                      Row(
                        children: [
                          for (var i = 0; i < filters.length; i++) ...[
                            if (i > 0) const SizedBox(width: 10),
                            Expanded(child: filters[i]),
                          ],
                          if (reset != null) ...[
                            const SizedBox(width: 6),
                            reset,
                          ],
                        ],
                      ),
                  ],
                );
      },
    );
  }

  Widget _buildSearchField(CineBookColors colors) {
    return TextField(
      controller: _queryController,
      onChanged: _onQueryChanged,
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Rechercher un film ou une série',
        prefixIcon: Icon(Icons.search, size: 18, color: colors.textMuted),
        suffixIcon: _queryController.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Effacer la recherche',
                icon: Icon(Icons.close, size: 16, color: colors.textMuted),
                onPressed: () {
                  _queryController.clear();
                  _loadCatalogue(reset: true);
                },
              ),
      ),
    );
  }

  Widget _buildSortDropdown() {
    return SizedBox(
      width: 170,
      child: DropdownButtonFormField<String>(
        initialValue: _sort,
        isDense: true,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Trier par'),
        items: _MovieLibraryScreenState._sortOptions.entries
            .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
            .toList(),
        onChanged: (value) {
          if (value != null) _setFilter(() => _sort = value);
        },
      ),
    );
  }

  Widget _buildDropdown({
    required String label,
    required String value,
    required List<String> options,
    required ValueChanged<String> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isDense: true,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: options
          .map((option) => DropdownMenuItem(value: option, child: Text(option)))
          .toList(),
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
    );
  }
}
