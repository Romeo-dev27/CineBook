import '../services/watch_country.dart';
import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../theme/app_theme.dart';
import 'streaming_badges.dart';

/// Pastille « Série » posée sur l'affiche, pour distinguer d'un coup d'œil séries et films.
class _SeriesBadge extends StatelessWidget {
  final CineBookColors colors;

  const _SeriesBadge({required this.colors});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('series-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: colors.gold.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.live_tv_outlined, size: 11, color: colors.gold),
          const SizedBox(width: 4),
          const Text(
            'SÉRIE',
            style: TextStyle(
              color: Colors.white,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

class LibraryMovieCard extends StatelessWidget {
  final MovieBrief movie;
  final VoidCallback onOpenDetails;

  const LibraryMovieCard({
    super.key,
    required this.movie,
    required this.onOpenDetails,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        onTap: onOpenDetails,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(3),
                ),
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _poster(context, colors),
                      if (movie.isSeries)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: _SeriesBadge(colors: colors),
                        ),
                    ],
                  ),
                ),
              ),
              _details(context, colors),
            ],
          ),
        ),
      ),
    );
  }

  Widget _poster(BuildContext context, CineBookColors colors) {
    if (movie.posterUrl == null) return _buildPlaceholder(colors);
    return Image.network(
      movie.posterUrl!,
      fit: BoxFit.cover,
      cacheWidth: (220 * MediaQuery.devicePixelRatioOf(context)).round(),
      semanticLabel: 'Affiche de ${movie.title}',
      errorBuilder: (context, error, stackTrace) => _buildPlaceholder(colors),
    );
  }

  Widget _buildPlaceholder(CineBookColors colors) {
    return ColoredBox(
      color: colors.posterPlaceholder,
      child: Center(
        child: Icon(Icons.movie_outlined, color: colors.textMuted, size: 30),
      ),
    );
  }

  Widget _details(BuildContext context, CineBookColors colors) {
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            movie.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppTheme.displayFont,
              color: colors.textPrimary,
              fontSize: 16,
              height: 1.15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '${movie.year}',
                style: TextStyle(color: colors.textSecondary, fontSize: 10),
              ),
              const SizedBox(width: 8),
              Icon(Icons.star_rounded, color: colors.gold, size: 12),
              const SizedBox(width: 3),
              Text(
                movie.voteAverage.toStringAsFixed(1),
                style: TextStyle(color: colors.textPrimary, fontSize: 10),
              ),
            ],
          ),
          if (movie.genres.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              movie.genres.take(2).join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.textMuted, fontSize: 9),
            ),
          ],
          if (movie
              .providersFor(WatchCountryScope.of(context))
              .any((p) => p.isBadge)) ...[
            const SizedBox(height: 8),
            StreamingBadges(
              providers: movie.providersFor(WatchCountryScope.of(context)),
              logoSize: 14,
              showHeader: false,
              maxBadges: 2,
            ),
          ],
        ],
      ),
    );
  }
}
