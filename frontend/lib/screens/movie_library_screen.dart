import 'dart:async';
import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../services/api_exception.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/library_movie_card.dart';

class MovieLibraryScreen extends StatefulWidget {
  final ApiService apiService;
  final AuthService authService;
  final int? initialTotal;
  final ValueChanged<MovieBrief> onOpenDetails;
  final VoidCallback onOpenHome;
  final VoidCallback onOpenWatchlist;

  const MovieLibraryScreen({
    super.key,
    required this.apiService,
    required this.authService,
    required this.onOpenDetails,
    required this.onOpenHome,
    required this.onOpenWatchlist,
    this.initialTotal,
  });

  @override
  State<MovieLibraryScreen> createState() => _MovieLibraryScreenState();
}

class _MovieLibraryScreenState extends State<MovieLibraryScreen> {
  static const int _pageSize = 48;
  static const List<String> _providerOptions = [
    'Tous',
    'Netflix',
    'Amazon Prime Video',
    'Apple TV',
  ];
  static const Map<String, String> _sortOptions = {
    'title': 'Titre',
    'year': 'Année',
    'rating': 'Note',
    'popularity': 'Popularité',
    'discovery': 'Pépites',
  };

  final TextEditingController _queryController = TextEditingController();
  Timer? _debounce;
  int _request = 0;

  List<String> _genres = [];
  List<String> _tags = [];
  String _genre = 'Tous';
  String _tag = 'Tous';
  String _provider = 'Tous';
  String _sort = 'title';

  List<MovieBrief> _movies = [];
  MovieCatalogueCount? _count;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  String? _error;
  String? _loadMoreError;
  // Conserve l'état des filtres quand la mise en page change à la rotation.
  final GlobalKey _filtersKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _loadFilters();
    _loadCatalogue(reset: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _loadFilters() async {
    final genres = await widget.apiService.getGenres();
    final tags = await widget.apiService.getTags();
    if (mounted) {
      setState(() {
        _genres = genres;
        _tags = tags;
      });
    }
  }

  Future<void> _loadCatalogue({required bool reset}) async {
    final request = ++_request;
    final query = _queryController.text.trim();
    final genre = _genre == 'Tous' ? null : _genre;
    final tag = _tag == 'Tous' ? null : _tag;
    final provider = _provider == 'Tous' ? null : _provider;

    setState(() {
      if (reset) {
        _isLoading = true;
        _movies = [];
      } else {
        _isLoadingMore = true;
      }
      _error = null;
      _loadMoreError = null;
    });

    try {
      final count = await widget.apiService.getMovieCount(
        query: query,
        genre: genre,
        tag: tag,
        provider: provider,
      );
      final movies = await widget.apiService.getMovies(
        query: query,
        genre: genre,
        tag: tag,
        provider: provider,
        sort: _sort,
        limit: _pageSize,
        skip: reset ? 0 : _movies.length,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _count = count;
        if (reset) {
          _movies = movies;
        } else {
          final existing = _movies.map((m) => m.id).toSet();
          _movies.addAll(movies.where((m) => !existing.contains(m.id)));
        }
        _hasMore = movies.length == _pageSize;
        _isLoading = false;
        _isLoadingMore = false;
      });
    } catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        if (reset) {
          _error = 'Impossible de charger la bibliothèque.';
        } else {
          // Les films déjà affichés restent en place.
          _loadMoreError = ApiException.from(e).message;
        }
        _isLoading = false;
        _isLoadingMore = false;
      });
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _loadCatalogue(reset: true);
    });
  }

  void _setFilter(VoidCallback change) {
    setState(change);
    _loadCatalogue(reset: true);
  }

  String _movieCountLabel(int count) => '$count film${count > 1 ? 's' : ''}';

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final total = _count?.total ?? widget.initialTotal;
    final filtered = _count?.filtered;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Bibliothèque'),
            Text(
              total == null
                  ? 'Catalogue complet'
                  : filtered == null || filtered == total
                  ? _movieCountLabel(total)
                  : '${_movieCountLabel(filtered)} sur $total',
              style: TextStyle(color: colors.textMuted, fontSize: 11),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Accueil',
            icon: const Icon(Icons.home_outlined),
            onPressed: widget.onOpenHome,
          ),
          IconButton(
            tooltip: 'Watchlist',
            icon: const Icon(Icons.bookmarks_outlined),
            onPressed: widget.onOpenWatchlist,
          ),
          const SizedBox(width: 8),
        ],
      ),
      // En paysage, filtres, grille et pagination défilent ensemble.
      body: MediaQuery.sizeOf(context).height < 500
          ? _buildShortBody(colors)
          : Column(
              children: [
                KeyedSubtree(key: _filtersKey, child: _buildFilters(colors)),
                Expanded(child: _buildBody(colors)),
                ..._buildPagination(colors),
              ],
            ),
    );
  }

  List<Widget> _buildPagination(CineBookColors colors) {
    return [
      if (_loadMoreError != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Text(
            'La suite n’a pas pu être chargée. $_loadMoreError',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.ruby, fontSize: 12),
          ),
        ),
      if (_hasMore && !_isLoading)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: OutlinedButton.icon(
            onPressed: _isLoadingMore
                ? null
                : () => _loadCatalogue(reset: false),
            icon: _isLoadingMore
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.expand_more, size: 18),
            label: Text(
              _isLoadingMore
                  ? 'Chargement…'
                  : _loadMoreError != null
                  ? 'Réessayer de charger la suite'
                  : 'Charger plus de films',
            ),
          ),
        ),
    ];
  }

  Widget _buildShortBody(CineBookColors colors) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: KeyedSubtree(key: _filtersKey, child: _buildFilters(colors)),
        ),
        if (_isLoading || _error != null || _movies.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: _buildBody(colors),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.all(16),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                // Même nombre de colonnes que la grille habituelle ; la hauteur
                // suit la largeur pour que les cartes ne débordent pas.
                final width = constraints.crossAxisExtent;
                final columns = (width / (220 + 14)).ceil();
                final cardWidth = (width - 14 * (columns - 1)) / columns;
                return SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: cardWidth * 1.5 + 210,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  itemCount: _movies.length,
                  itemBuilder: _buildMovieCard,
                );
              },
            ),
          ),
        SliverToBoxAdapter(child: Column(children: _buildPagination(colors))),
      ],
    );
  }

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
                      options: _providerOptions,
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
        items: _sortOptions.entries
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

  Widget _buildBody(CineBookColors colors) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: colors.ruby, size: 32),
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: colors.textPrimary)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _loadCatalogue(reset: true),
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Réessayer'),
            ),
          ],
        ),
      );
    }
    if (_movies.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Aucun film ne correspond à ces filtres. Essaie un autre genre, une autre ambiance ou la recherche.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 13,
              height: 1.5,
            ),
          ),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 220,
        mainAxisExtent: 470,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      ),
      itemCount: _movies.length,
      itemBuilder: _buildMovieCard,
    );
  }

  Widget _buildMovieCard(BuildContext context, int index) {
    final movie = _movies[index];
    return LibraryMovieCard(
      key: ValueKey('library-${movie.id}'),
      movie: movie,
      onOpenDetails: () => widget.onOpenDetails(movie),
    );
  }
}
