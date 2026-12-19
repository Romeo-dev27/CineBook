import 'package:flutter/material.dart';
import '../models/recommendation.dart';
import '../services/watch_country.dart';
import '../theme/app_theme.dart';
import 'streaming_badges.dart';

part 'recommendation_card_panels.dart';

/// Carte de recommandation « affiche d'abord » : grande affiche avec rang,
/// pourcentage d'affinité et signet, puis titre, notes, plateformes et un
/// bouton « Ajouter au mix ». L'explication détaillée (« Pourquoi cette vibe ? »)
/// reste disponible, repliée sous la carte.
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

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpenDetails,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _poster(context, colors, scoreColor, matchPercentage),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: _info(context, colors),
              ),
              const Spacer(),
              if (onToggleSeed != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                  child: _seedButton(colors),
                ),
              _VibeExplanation(card: this, color: scoreColor),
            ],
          ),
        ),
      ),
    );
  }

  /// Couleur d'affinité pour les badges posés sur l'affiche : palette sombre
  /// (lisible sur le dégradé noir) quel que soit le thème.
  Color get _overlayColor {
    const dark = CineBookColors.dark;
    return [dark.accent, dark.cyan, dark.purple][(rank - 1) % 3];
  }

  Widget _info(BuildContext context, CineBookColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppTheme.displayFont,
            color: colors.textPrimary,
            fontSize: 18,
            height: 1.15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        _metadata(colors),
        const SizedBox(height: 8),
        _genres(colors),
        if (item
            .providersFor(WatchCountryScope.of(context))
            .any((p) => p.isBadge)) ...[
          const SizedBox(height: 10),
          StreamingBadges(
            providers: item.providersFor(WatchCountryScope.of(context)),
            logoSize: 18,
            maxBadges: 2,
            showHeader: false,
          ),
        ],
      ],
    );
  }

  Widget _poster(
    BuildContext context,
    CineBookColors colors,
    Color scoreColor,
    int matchPercentage,
  ) {
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (item.posterUrl != null)
            Image.network(
              item.posterUrl!,
              fit: BoxFit.cover,
              cacheWidth: (300 * MediaQuery.devicePixelRatioOf(context))
                  .round(),
              semanticLabel: 'Affiche de ${item.title}',
              errorBuilder: (context, error, stackTrace) =>
                  _buildPlaceholder(colors),
            )
          else
            _buildPlaceholder(colors),
          // Dégradé bas : garde le badge d'affinité lisible sur toute affiche.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 90,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.82),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: const BorderRadius.only(
                  bottomRight: Radius.circular(8),
                ),
              ),
              child: Text(
                'N° ${rank.toString().padLeft(2, '0')}${item.isSeries ? ' · SÉRIE' : ''}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ),
          ),
          if (onToggleWatchlist != null)
            Positioned(
              top: 6,
              right: 6,
              child: _buildActionButton(
                colors,
                icon: isWatchlisted ? Icons.bookmark : Icons.bookmark_border,
                // Sur l'affiche (toujours sombre), couleurs fixes lisibles
                // aussi en thème clair.
                color: isWatchlisted
                    ? CineBookColors.dark.accent
                    : Colors.white,
                tooltip: isWatchlisted
                    ? 'Retirer de la watchlist'
                    : 'Ajouter à la watchlist',
                onPressed: onToggleWatchlist!,
              ),
            ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _affinityBadge(_overlayColor, matchPercentage),
                if (item.isDiscoveryGem)
                  _buildDiscoveryBadge(CineBookColors.dark),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaceholder(CineBookColors colors) {
    return Container(
      color: colors.posterPlaceholder,
      child: Icon(Icons.movie_outlined, color: colors.textMuted, size: 32),
    );
  }

  Widget _seedButton(CineBookColors colors) {
    return SizedBox(
      height: 38,
      child: OutlinedButton.icon(
        onPressed: onToggleSeed,
        icon: Icon(
          isSelectedSeed ? Icons.check : Icons.add,
          size: 14,
          color: isSelectedSeed ? colors.accent : colors.textSecondary,
        ),
        label: Text(
          isSelectedSeed ? 'Retirer du mix' : 'Ajouter au mix',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: isSelectedSeed ? colors.accent : colors.textSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          side: BorderSide(
            color: isSelectedSeed ? colors.accent : colors.border,
          ),
          backgroundColor: isSelectedSeed
              ? colors.accent.withValues(alpha: 0.1)
              : colors.surfaceElevated,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
    );
  }
}
