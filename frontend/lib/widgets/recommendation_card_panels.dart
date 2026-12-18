part of 'recommendation_card.dart';

extension _RecommendationPanels on RecommendationCard {
  Widget _genres(CineBookColors colors) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: item.genres.take(3).map((genre) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: colors.surfaceElevated,
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: colors.border),
          ),
          child: Text(
            genre,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _metadata(CineBookColors colors) {
    return Wrap(
      spacing: 9,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '${item.year}',
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star_rounded, color: colors.gold, size: 14),
            const SizedBox(width: 3),
            Text(
              '${item.voteAverage.toStringAsFixed(1)}/10',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        Text(
          '${item.voteCount} avis',
          style: TextStyle(color: colors.textMuted, fontSize: 10),
        ),
      ],
    );
  }

  Widget _affinityBadge(Color scoreColor, int matchPercentage) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        border: Border.all(color: scoreColor.withValues(alpha: 0.9)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '$matchPercentage% D’AFFINITÉ',
        style: TextStyle(
          color: scoreColor,
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  Widget _buildActionButton(
    CineBookColors colors, {
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(18),
      ),
      child: IconButton(
        icon: Icon(icon, color: color, size: 17),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
        tooltip: tooltip,
        onPressed: onPressed,
      ),
    );
  }

  Widget _buildDiscoveryBadge(CineBookColors colors) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: colors.cyan.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: colors.cyan.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.diamond_outlined, color: colors.cyan, size: 11),
          const SizedBox(width: 4),
          Text(
            'PÉPITE',
            style: TextStyle(
              color: colors.cyan,
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubScore(CineBookColors colors, MapEntry<String, double> entry) {
    final percent = (entry.value * 100).toInt();
    final color = entry.value >= 0.70 ? colors.emerald : colors.accent;

    return SizedBox(
      width: 120,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  entry.key.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textMuted,
                    fontSize: 8,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '$percent%',
                style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(1),
            child: LinearProgressIndicator(
              value: entry.value.clamp(0.0, 1.0),
              minHeight: 3,
              backgroundColor: colors.surfaceElevated,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Explication repliée : « Pourquoi cette vibe ? » + scores détaillés.
class _VibeExplanation extends StatefulWidget {
  final RecommendationCard card;
  final Color color;

  const _VibeExplanation({required this.card, required this.color});

  @override
  State<_VibeExplanation> createState() => _VibeExplanationState();
}

class _VibeExplanationState extends State<_VibeExplanation> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final item = widget.card.item;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'POURQUOI CETTE VIBE ?',
                    style: TextStyle(
                      color: widget.color,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
                Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        ),
        if (_open)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.explanation.isNotEmpty
                      ? item.explanation
                      : 'Similarité générale calculée sur les vecteurs de caractéristiques.',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
                if (item.subScores.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: item.subScores.entries
                        .map((e) => widget.card._buildSubScore(colors, e))
                        .toList(),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
