import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../theme/app_theme.dart';

/// Affiche cliquable servant à choisir un film de départ.
/// Sélectionnée : cadre doré et coche ; sans image : titre sur fond neutre.
class PosterPickTile extends StatelessWidget {
  static const double width = 104;
  static const double posterHeight = width * 1.5;
  static const double height = posterHeight + 52;

  final MovieBrief movie;
  final bool selected;
  final VoidCallback onTap;

  const PosterPickTile({
    super.key,
    required this.movie,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return Semantics(
      button: true,
      selected: selected,
      label: '${movie.title}${selected ? ", sélectionné" : ""}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: width,
                height: posterHeight,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: selected ? colors.accent : colors.border,
                    width: selected ? 2.5 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (movie.posterUrl != null)
                        Image.network(
                          movie.posterUrl!,
                          fit: BoxFit.cover,
                          cacheWidth:
                              (width * MediaQuery.devicePixelRatioOf(context))
                                  .round(),
                          errorBuilder: (_, _, _) => _fallback(colors),
                        )
                      else
                        _fallback(colors),
                      if (selected)
                        Container(
                          color: Colors.black.withValues(alpha: 0.45),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.check_circle,
                            color: colors.accent,
                            size: 34,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                movie.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? colors.accent : colors.textSecondary,
                  fontSize: 12,
                  height: 1.25,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallback(CineBookColors colors) {
    return Container(
      color: colors.posterPlaceholder,
      alignment: Alignment.center,
      child: Icon(Icons.movie_outlined, color: colors.textMuted, size: 28),
    );
  }
}
