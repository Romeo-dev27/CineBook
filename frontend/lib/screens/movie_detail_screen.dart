import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../models/recommendation.dart';
import '../services/api_exception.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/auth_dialog.dart';
import '../widgets/recommendation_card.dart';
import '../widgets/streaming_badges.dart';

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
  bool _isLoading = true;
  String? _error;

  List<RecommendationItem> _similar = [];
  bool _isLoadingSimilar = true;
  String? _similarError;

  @override
  void initState() {
    super.initState();
    _loadDetail();
    _loadSimilar();
    if (widget.authService.isAuthenticated) {
      widget.authService.recordMovieView(widget.movieId);
    }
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
          _error = 'Impossible de charger les détails du film.';
          _isLoading = false;
        });
      }
    }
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
          _similarError = 'Les films proches n’ont pas pu être chargés.';
          _isLoadingSimilar = false;
        });
      }
    }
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
        title: Text(movie?.title ?? 'Détails du film'),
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
      body: movie == null
          ? _buildLoadingOrError(colors)
          : SingleChildScrollView(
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
                  const SizedBox(height: 24),
                  _buildSimilarSection(colors),
                ],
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
            _error ?? 'Film introuvable.',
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

  Widget _buildHeader(CineBookColors colors, MovieBrief movie) {
    final detail = _detail;
    final isDesktop = MediaQuery.sizeOf(context).width >= 760;
    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        width: isDesktop ? 220 : 150,
        height: (isDesktop ? 220 : 150) * 1.5,
        child: movie.posterUrl != null
            ? Image.network(
                movie.posterUrl!,
                fit: BoxFit.cover,
                cacheWidth:
                    ((isDesktop ? 220 : 150) *
                            MediaQuery.devicePixelRatioOf(context))
                        .round(),
                semanticLabel: 'Affiche de ${movie.title}',
                errorBuilder: (context, error, stackTrace) =>
                    _buildPlaceholder(colors),
              )
            : _buildPlaceholder(colors),
      ),
    );

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          movie.title,
          style: TextStyle(
            fontFamily: AppTheme.displayFont,
            color: colors.textPrimary,
            fontSize: isDesktop ? 34 : 26,
            fontWeight: FontWeight.w600,
            height: 1.1,
          ),
        ),
        if (detail?.originalTitle != null &&
            detail!.originalTitle != movie.title) ...[
          const SizedBox(height: 6),
          Text(
            detail.originalTitle!,
            style: TextStyle(color: colors.textMuted, fontSize: 12),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${movie.year}',
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.star_rounded, color: colors.gold, size: 16),
                const SizedBox(width: 4),
                Text(
                  '${movie.voteAverage.toStringAsFixed(1)}/10',
                  style: TextStyle(color: colors.textPrimary, fontSize: 12),
                ),
              ],
            ),
            Text(
              '${movie.voteCount} avis',
              style: TextStyle(color: colors.textMuted, fontSize: 11),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ...movie.genres.map((genre) => _buildChip(colors, genre)),
            ...movie.atmosphereTags
                .take(6)
                .map((tag) => _buildChip(colors, '#$tag')),
          ],
        ),
        if (movie.streamingProviders.isNotEmpty) ...[
          const SizedBox(height: 14),
          StreamingBadges(
            providers: movie.streamingProviders,
            logoSize: 20,
            showHeader: true,
          ),
        ],
        if (detail?.overview != null && detail!.overview!.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            detail.overview!,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 13,
              height: 1.6,
            ),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          'Cadence : ${(movie.pacing * 100).toInt()}%',
          style: TextStyle(
            color: colors.cyan,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (detail?.colorPalette != null) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _buildChip(
                colors,
                'Chaleur ${(detail!.colorPalette!.warmth * 100).toInt()}%',
              ),
              _buildChip(
                colors,
                'Luminosité ${(detail.colorPalette!.avgBrightness * 100).toInt()}%',
              ),
              _buildChip(
                colors,
                'Contraste ${(detail.colorPalette!.contrast * 100).toInt()}%',
              ),
            ],
          ),
        ],
      ],
    );

    if (isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          poster,
          const SizedBox(width: 24),
          Expanded(child: info),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [poster, const SizedBox(height: 18), info],
    );
  }

  Widget _buildActions(CineBookColors colors, MovieBrief movie) {
    final isSaved = widget.authService.isMovieInWatchlist(movie.id);
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        ElevatedButton.icon(
          onPressed: () => widget.onAddToMix(movie),
          icon: const Icon(Icons.auto_awesome, size: 18),
          label: const Text('Ajouter au mix'),
        ),
        OutlinedButton.icon(
          onPressed: () => _toggleWatchlist(movie.id, movie.title),
          icon: Icon(
            isSaved ? Icons.bookmark : Icons.bookmark_border,
            size: 18,
          ),
          label: Text(
            isSaved ? 'Retirer de la Watchlist' : 'Ajouter à la Watchlist',
          ),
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
          'FILMS PROCHES DE CETTE AMBIANCE',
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
            'Aucun film proche trouvé pour le moment.',
            style: TextStyle(color: colors.textMuted, fontSize: 12),
          )
        else
          ...List.generate(_similar.length, (index) {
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
          }),
      ],
    );
  }

  Widget _buildChip(CineBookColors colors, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: colors.border),
      ),
      child: Text(
        label,
        style: TextStyle(color: colors.textSecondary, fontSize: 10),
      ),
    );
  }

  Widget _buildPlaceholder(CineBookColors colors) {
    return ColoredBox(
      color: colors.posterPlaceholder,
      child: Center(
        child: Icon(Icons.movie_outlined, color: colors.textMuted, size: 32),
      ),
    );
  }
}
