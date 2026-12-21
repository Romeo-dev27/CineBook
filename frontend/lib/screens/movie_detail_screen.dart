import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../models/recommendation.dart';
import '../services/api_exception.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/external_links.dart';
import '../services/watch_country.dart';
import '../theme/app_theme.dart';
import '../widgets/auth_dialog.dart';
import '../widgets/recommendation_card.dart';
import '../widgets/recommendation_grid.dart';
import '../widgets/streaming_badges.dart';
import '../widgets/watch_status_button.dart';
import '../widgets/watch_country_selector.dart';

part 'detail/movie_detail_header.dart';

class MovieDetailScreen extends StatefulWidget {
  final int movieId;
  final MovieBrief? initialMovie;
  final ApiService apiService;
  final AuthService authService;
  final ValueChanged<MovieBrief> onAddToMix;
  final ValueChanged<MovieBrief> onOpenDetails;
  final VoidCallback onOpenLibrary;
  final VoidCallback onOpenWatchlist;

  const MovieDetailScreen({
    super.key,
    required this.movieId,
    required this.apiService,
    required this.authService,
    required this.onAddToMix,
    required this.onOpenDetails,
    required this.onOpenLibrary,
    required this.onOpenWatchlist,
    this.initialMovie,
  });

  @override
  State<MovieDetailScreen> createState() => _MovieDetailScreenState();
}

class _MovieDetailScreenState extends State<MovieDetailScreen> {
  MovieDetail? _detail;
  Uri? _imdbUri;
  bool _isLoading = true;
  String? _error;

  List<RecommendationItem> _similar = [];
  bool _isLoadingSimilar = true;
  String? _similarError;

  @override
  void initState() {
    super.initState();
    widget.authService.addListener(_onLibraryChanged);
    _loadDetail();
    _loadImdb();
    _loadSimilar();
    if (widget.authService.isAuthenticated) {
      widget.authService.recordMovieView(widget.movieId);
    }
  }

  /// Le statut affiché suit la bibliothèque (changement, annulation, déconnexion).
  void _onLibraryChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.authService.removeListener(_onLibraryChanged);
    super.dispose();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final detail = await widget.apiService.getMovieDetail(widget.movieId);
      if (mounted) {
        setState(() {
          _detail = detail;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Impossible de charger la fiche.';
          _isLoading = false;
        });
      }
    }
  }

  /// Lien IMDb facultatif, chargé à part pour ne jamais retarder la fiche ; en cas d'échec, pas de lien.
  Future<void> _loadImdb() async {
    final uri = await widget.apiService.getImdbUri(widget.movieId);
    if (mounted && uri != null) setState(() => _imdbUri = uri);
  }

  Future<void> _loadSimilar() async {
    setState(() {
      _isLoadingSimilar = true;
      _similarError = null;
    });
    try {
      final response = await widget.apiService.getRecommendations(
        movieId: widget.movieId,
        topN: 5,
        weights: RecommendationWeights.inspirationWatchlist,
        discoverySlider: 0.45,
        excludeIds: widget.authService.watchlistedMovieIds.toList(),
      );
      if (mounted) {
        setState(() {
          _similar = response.recommendations;
          _isLoadingSimilar = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _similarError = 'Les titres proches n’ont pas pu être chargés.';
          _isLoadingSimilar = false;
        });
      }
    }
  }

  bool _savingStatus = false;

  /// Statut choisi depuis la fiche (null = retirer). Un seul envoi à la fois.
  Future<void> _setWatchStatus(MovieBrief movie, String? status) async {
    if (_savingStatus) return;
    if (!widget.authService.isAuthenticated) {
      final loggedIn = await AuthDialog.show(context, widget.authService);
      if (loggedIn != true || !mounted) return;
    }
    setState(() => _savingStatus = true);
    await changeWatchStatus(
      context,
      widget.authService,
      movieId: movie.id,
      title: movie.title,
      status: status,
    );
    if (mounted) setState(() => _savingStatus = false);
  }

  Future<void> _toggleWatchlist(int movieId, String title) async {
    if (!widget.authService.isAuthenticated) {
      final loggedIn = await AuthDialog.show(context, widget.authService);
      if (loggedIn != true || !mounted) return;
    }
    try {
      if (widget.authService.isMovieInWatchlist(movieId)) {
        await widget.authService.removeFromWatchlist(movieId);
      } else {
        await widget.authService.addToWatchlist(movieId);
      }
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.authService.isMovieInWatchlist(movieId)
                  ? '"$title" ajouté à votre Watchlist.'
                  : '"$title" retiré de votre Watchlist.',
            ),
          ),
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
    final movie = _detail ?? widget.initialMovie;

    return Scaffold(
      appBar: AppBar(
        title: Text(movie?.title ?? 'Détails'),
        actions: [
          const WatchCountrySelector(),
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
      body: movie == null
          ? _buildLoadingOrError(colors)
          : Stack(
              children: [
                if (movie.backdropUrl != null) _backdrop(colors, movie),
                SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildHeader(colors, movie),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: TextStyle(color: colors.ruby, fontSize: 12),
                        ),
                        TextButton.icon(
                          onPressed: _loadDetail,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Réessayer'),
                        ),
                      ],
                      const SizedBox(height: 20),
                      _buildActions(colors, movie),
                      if (_detail != null && movie.isSeries) ...[
                        const SizedBox(height: 24),
                        _seasonsSection(colors, _detail!),
                      ],
                      const SizedBox(height: 24),
                      _buildSimilarSection(colors),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  /// Fond cinématographique : l'image du film s'estompe vers la couleur de
  /// la page pour garder le texte lisible.
  Widget _backdrop(CineBookColors colors, MovieBrief movie) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: 420,
      child: ExcludeSemantics(
        child: ShaderMask(
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            // Plus discret en thème clair pour garder le texte lisible.
            colors: [
              Color(
                Theme.of(context).brightness == Brightness.dark
                    ? 0x66FFFFFF
                    : 0x38FFFFFF,
              ),
              const Color(0x00FFFFFF),
            ],
          ).createShader(rect),
          blendMode: BlendMode.dstIn,
          child: Image.network(
            movie.backdropUrl!,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingOrError(CineBookColors colors) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, color: colors.ruby, size: 32),
          const SizedBox(height: 12),
          Text(
            _error ?? 'Titre introuvable.',
            style: TextStyle(color: colors.textPrimary),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _loadDetail,
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('Réessayer'),
          ),
        ],
      ),
    );
  }

  Widget _buildActions(CineBookColors colors, MovieBrief movie) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        ElevatedButton.icon(
          onPressed: () => widget.onAddToMix(movie),
          icon: const Icon(Icons.auto_awesome, size: 18),
          label: const Text('Ajouter au mix'),
        ),
        WatchStatusButton(
          status: widget.authService.watchStatusOf(movie.id),
          busy: _savingStatus,
          onSelect: (status) => _setWatchStatus(movie, status),
          onRemove: () => _setWatchStatus(movie, null),
        ),
        OutlinedButton.icon(
          onPressed: widget.onOpenLibrary,
          icon: const Icon(Icons.video_library_outlined, size: 18),
          label: const Text('Bibliothèque'),
        ),
      ],
    );
  }

  Widget _buildSimilarSection(CineBookColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'TITRES PROCHES DE CETTE AMBIANCE',
          style: TextStyle(
            color: colors.accent,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Recommandations calculées sur l’ambiance, le style visuel, le rythme et les thèmes partagés.',
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: 12,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 16),
        if (_isLoadingSimilar)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_similarError != null) ...[
          Text(
            _similarError!,
            style: TextStyle(color: colors.ruby, fontSize: 12),
          ),
          TextButton.icon(
            onPressed: _loadSimilar,
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('Réessayer'),
          ),
        ] else if (_similar.isEmpty)
          Text(
            'Aucun titre proche trouvé pour le moment.',
            style: TextStyle(color: colors.textMuted, fontSize: 12),
          )
        else
          _similarCards(),
      ],
    );
  }

  /// Films proches : rail horizontal sur mobile (geste naturel), grille sur
  /// grand écran (la molette de la souris ne défile pas à l'horizontale).
  Widget _similarCards() {
    final cards = List.generate(_similar.length, (index) {
      final item = _similar[index];
      return RecommendationCard(
        key: ValueKey('detail-similar-${item.id}'),
        item: item,
        rank: index + 1,
        isWatchlisted: widget.authService.isMovieInWatchlist(item.id),
        onToggleWatchlist: () => _toggleWatchlist(item.id, item.title),
        onOpenDetails: () => widget.onOpenDetails(item.toMovieBrief()),
        onToggleSeed: () => widget.onAddToMix(item.toMovieBrief()),
      );
    });
    if (MediaQuery.sizeOf(context).width >= 700) {
      return RecommendationGrid(children: cards);
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              SizedBox(width: 168, child: cards[i]),
            ],
          ],
        ),
      ),
    );
  }
}
