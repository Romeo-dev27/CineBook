import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../models/recommendation.dart';
import '../services/api_exception.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/load_error_notice.dart';
import '../widgets/recommendation_card.dart';
import '../widgets/recommendation_grid.dart';

class WatchlistSuggestionsScreen extends StatefulWidget {
  final ApiService apiService;
  final AuthService authService;
  final ValueChanged<MovieBrief> onAddToMix;
  final ValueChanged<MovieBrief> onOpenDetails;
  final VoidCallback onOpenLibrary;
  final VoidCallback onOpenWatchlist;

  const WatchlistSuggestionsScreen({
    super.key,
    required this.apiService,
    required this.authService,
    required this.onAddToMix,
    required this.onOpenDetails,
    required this.onOpenLibrary,
    required this.onOpenWatchlist,
  });

  @override
  State<WatchlistSuggestionsScreen> createState() =>
      _WatchlistSuggestionsScreenState();
}

class _WatchlistSuggestionsScreenState
    extends State<WatchlistSuggestionsScreen> {
  static const List<String> _providerOptions = [
    'Tous',
    'Netflix',
    'Amazon Prime Video',
    'Apple TV',
  ];

  String _provider = 'Tous';
  List<RecommendationItem> _recommendations = [];
  bool _isLoading = true;
  String? _error;
  int _request = 0;
  List<int> _lastSeedIds = [];

  @override
  void initState() {
    super.initState();
    widget.authService.addListener(_onAuthChanged);
    _loadRecommendations();
  }

  @override
  void dispose() {
    widget.authService.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    final ids = widget.authService.watchlist
        .map((item) => item.movieId)
        .toList();
    if (ids.length != _lastSeedIds.length ||
        !ids.every((id) => _lastSeedIds.contains(id))) {
      _loadRecommendations();
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadRecommendations() async {
    final request = ++_request;
    final seedIds = widget.authService.watchlist
        .map((item) => item.movieId)
        .toList();
    _lastSeedIds = seedIds;

    if (!widget.authService.isAuthenticated || seedIds.isEmpty) {
      setState(() {
        _recommendations = [];
        _isLoading = false;
        _error = null;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final response = await widget.apiService.getRecommendations(
        movieIds: seedIds,
        topN: 8,
        weights: RecommendationWeights.inspirationWatchlist,
        discoverySlider: 0.6,
        provider: _provider == 'Tous' ? null : _provider,
        excludeIds: seedIds,
        fromWatchlist: true,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _recommendations = response.recommendations;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = 'Impossible de charger les suggestions pour votre Watchlist.';
        _isLoading = false;
      });
    }
  }

  Future<void> _addToWatchlist(RecommendationItem item) async {
    try {
      await widget.authService.addToWatchlist(item.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('"${item.title}" ajouté à votre Watchlist.')),
        );
      }
    } catch (e) {
      final message = errorMessageFor(e);
      if (mounted && message != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final savedCount = widget.authService.watchlist.length;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Suggestions Watchlist'),
            Text(
              savedCount == 0
                  ? 'Aucun film sauvegardé'
                  : 'Basées sur $savedCount film${savedCount > 1 ? 's' : ''} sauvegardé${savedCount > 1 ? 's' : ''}',
              style: TextStyle(color: colors.textMuted, fontSize: 11),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Bibliothèque',
            icon: const Icon(Icons.video_library_outlined),
            onPressed: widget.onOpenLibrary,
          ),
          IconButton(
            tooltip: 'Watchlist',
            icon: const Icon(Icons.bookmarks_outlined),
            onPressed: widget.onOpenWatchlist,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          _buildFilterBar(colors),
          Expanded(child: _buildBody(colors)),
        ],
      ),
    );
  }

  Widget _buildFilterBar(CineBookColors colors) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ambiance, style visuel, rythme et thèmes partagés — les films déjà sauvegardés sont exclus.',
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 12,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _providerOptions.map((provider) {
                final selected = _provider == provider;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(provider),
                    selected: selected,
                    showCheckmark: false,
                    selectedColor: colors.accent.withValues(alpha: 0.12),
                    backgroundColor: colors.background,
                    side: BorderSide(
                      color: selected ? colors.accent : colors.border,
                    ),
                    labelStyle: TextStyle(
                      color: selected
                          ? colors.textPrimary
                          : colors.textSecondary,
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                    onSelected: (value) {
                      if (value && _provider != provider) {
                        setState(() => _provider = provider);
                        _loadRecommendations();
                      }
                    },
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(CineBookColors colors) {
    if (!widget.authService.isAuthenticated) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Connectez-vous pour obtenir des suggestions basées sur votre Watchlist.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
        ),
      );
    }
    if (widget.authService.watchlistLoadFailed &&
        widget.authService.watchlist.isEmpty) {
      return Center(
        child: LoadErrorNotice(
          message: 'Votre Watchlist n’a pas pu être chargée.',
          onRetry: widget.authService.retryWatchlist,
        ),
      );
    }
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
              onPressed: _loadRecommendations,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Réessayer'),
            ),
          ],
        ),
      );
    }
    if (_recommendations.isEmpty) {
      return _noSuggestions(colors);
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: RecommendationGrid(
        children: List.generate(_recommendations.length, (index) {
          final item = _recommendations[index];
          return RecommendationCard(
            key: ValueKey('watchlist-suggestion-${item.id}'),
            item: item,
            rank: index + 1,
            isWatchlisted: widget.authService.isMovieInWatchlist(item.id),
            onToggleWatchlist: () => _addToWatchlist(item),
            onOpenDetails: () => widget.onOpenDetails(item.toMovieBrief()),
            onToggleSeed: () => widget.onAddToMix(item.toMovieBrief()),
          );
        }),
      ),
    );
  }

  Widget _noSuggestions(CineBookColors colors) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.theaters_outlined, color: colors.textMuted, size: 44),
            const SizedBox(height: 14),
            Text(
              widget.authService.watchlist.isEmpty
                  ? 'Ajoutez un film à votre Watchlist pour recevoir des suggestions.'
                  : 'Aucune suggestion pour cette plateforme. Essayez « Tous ».',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 13,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: widget.onOpenLibrary,
              icon: const Icon(Icons.video_library_outlined, size: 18),
              label: const Text('Ouvrir la bibliothèque'),
            ),
          ],
        ),
      ),
    );
  }
}
