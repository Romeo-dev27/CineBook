import 'package:flutter/material.dart';
import '../models/recommendation.dart';
import '../theme/app_theme.dart';
import 'streaming_badges.dart';

part 'recommendation_card_panels.dart';

class RecommendationCard extends StatelessWidget {
  final RecommendationItem item;
  final int rank;
  final bool isWatchlisted;
  final VoidCallback? onToggleWatchlist;
  final bool isSelectedSeed;
  final VoidCallback? onToggleSeed;
  final VoidCallback? onOpenDetails;

  const RecommendationCard({
    super.key,
    required this.item,
    required this.rank,
    this.isWatchlisted = false,
    this.onToggleWatchlist,
    this.isSelectedSeed = false,
    this.onToggleSeed,
    this.onOpenDetails,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final matchPercentage = (item.score * 100).toInt();
    final scoreColor = [
      colors.accent,
      colors.cyan,
      colors.purple,
    ][(rank - 1) % 3];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 420;
        final posterWidth = isCompact ? 82.0 : 104.0;
        final posterHeight = posterWidth * 1.5;

        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Material(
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
                    Container(
                      height: 2,
                      color: scoreColor.withValues(
                        alpha: item.isDiscoveryGem ? 1 : 0.55,
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.all(isCompact ? 14 : 18),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Column(
                            children: [
                              _poster(
                                context,
                                colors,
                                posterWidth,
                                posterHeight,
                              ),
                              if (onToggleSeed != null) ...[
                                const SizedBox(height: 10),
                                _seedButton(colors, posterWidth),
                              ],
                            ],
                          ),
                          SizedBox(width: isCompact ? 13 : 18),
                          _details(
                            context,
                            colors,
                            scoreColor,
                            matchPercentage,
                            isCompact,
                          ),
                        ],
                      ),
                    ),
                    _explanationPanel(colors, scoreColor, isCompact),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPlaceholder(CineBookColors colors, double width, double height) {
    return Container(
      width: width,
      height: height,
      color: colors.posterPlaceholder,
      child: Icon(Icons.movie_outlined, color: colors.textMuted, size: 28),
    );
  }

  Widget _details(
    BuildContext context,
    CineBookColors colors,
    Color scoreColor,
    int matchPercentage,
    bool isCompact,
  ) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _headerRow(colors, scoreColor, matchPercentage),
          const SizedBox(height: 12),
          Text(
            item.title,
            style: TextStyle(
              fontFamily: AppTheme.displayFont,
              color: colors.textPrimary,
              fontSize: isCompact ? 21 : 24,
              height: 1.12,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 9),
          _metadata(colors),
          const SizedBox(height: 11),
          _genres(colors),
          if (item.streamingProviders.isNotEmpty) ...[
            const SizedBox(height: 12),
            StreamingBadges(
              providers: item.streamingProviders,
              logoSize: 20,
              showHeader: true,
            ),
          ],
        ],
      ),
    );
  }

  Widget _seedButton(CineBookColors colors, double posterWidth) {
    return SizedBox(
      width: posterWidth,
      height: 44,
      child: OutlinedButton(
        onPressed: onToggleSeed,
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          side: BorderSide(
            color: isSelectedSeed ? colors.accent : colors.border,
          ),
          backgroundColor: isSelectedSeed
              ? colors.accent.withValues(alpha: 0.1)
              : colors.surfaceElevated,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isSelectedSeed ? Icons.check : Icons.add,
              size: 13,
              color: isSelectedSeed ? colors.accent : colors.textSecondary,
            ),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                isSelectedSeed ? 'Retirer du mix' : 'Ajouter au mix',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: isSelectedSeed ? colors.accent : colors.textSecondary,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _poster(
    BuildContext context,
    CineBookColors colors,
    double posterWidth,
    double posterHeight,
  ) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        width: posterWidth,
        height: posterHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (item.posterUrl != null)
              Image.network(
                item.posterUrl!,
                cacheWidth:
                    (posterWidth * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                fit: BoxFit.cover,
                semanticLabel: 'Affiche de ${item.title}',
                errorBuilder: (context, error, stackTrace) =>
                    _buildPlaceholder(colors, posterWidth, posterHeight),
              )
            else
              _buildPlaceholder(colors, posterWidth, posterHeight),
            Positioned(
              top: 0,
              left: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                color: colors.background.withValues(alpha: 0.9),
                child: Text(
                  'N° ${rank.toString().padLeft(2, '0')}',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
