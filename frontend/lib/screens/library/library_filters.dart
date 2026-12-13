part of '../movie_library_screen.dart';

extension _LibraryFilters on _MovieLibraryScreenState {
  Widget _buildFilters(CineBookColors colors) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 620;
        return Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(bottom: BorderSide(color: colors.border)),
          ),
          child: Column(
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
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildDropdown(
                      label: 'Genre',
                      value: _genre,
                      options: ['Tous', ..._genres],
                      onChanged: (value) => _setFilter(() => _genre = value),
                    ),
                    const SizedBox(width: 10),
                    _buildDropdown(
                      label: 'Ambiance',
                      value: _tag,
                      options: ['Tous', ..._tags],
                      onChanged: (value) => _setFilter(() => _tag = value),
                    ),
                    const SizedBox(width: 10),
                    _buildDropdown(
                      label: 'Plateforme',
                      value: _provider,
                      options: _MovieLibraryScreenState._providerOptions,
                      onChanged: (value) => _setFilter(() => _provider = value),
                    ),
                  ],
                ),
              ),
            ],
          ),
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
        hintText: 'Rechercher dans la bibliothèque',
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
    return SizedBox(
      width: 180,
      child: DropdownButtonFormField<String>(
        initialValue: value,
        isDense: true,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: options
            .map(
              (option) => DropdownMenuItem(value: option, child: Text(option)),
            )
            .toList(),
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    );
  }
}
