import 'package:flutter/material.dart';
import '../models/cinema_profile.dart';
import '../models/movie.dart';
import '../theme/app_theme.dart';
import 'section_card.dart';

/// Contenu de « Mon cinéma » : cartes de chiffres, genres préférés, favoris et historique.
/// Widget sans état : toutes les données viennent du [CinemaProfile] calculé par le serveur.
class CinemaProfileView extends StatelessWidget {
  final CinemaProfile profile;
  final ValueChanged<MovieBrief> onOpenDetails;
  final VoidCallback onOpenWatchlist;
  final VoidCallback onOpenHistory;

  const CinemaProfileView({
    super.key,
    required this.profile,
    required this.onOpenDetails,
    required this.onOpenWatchlist,
    required this.onOpenHistory,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    if (profile.isEmpty) return _EmptyProfile(colors: colors);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _statCards(colors),
        const SizedBox(height: 16),
        _genresCard(colors),
        const SizedBox(height: 16),
        _favoritesCard(colors),
        const SizedBox(height: 16),
        _historyCard(colors),
      ],
    );
  }

  Widget _statCards(CineBookColors colors) {
    final cards = [
      _StatCard(
        label: 'Films favoris',
        value: profile.favorites.movies,
        icon: Icons.movie_outlined,
        color: colors.gold,
      ),
      _StatCard(
        label: 'Séries favorites',
        value: profile.favorites.series,
        icon: Icons.tv_outlined,
        color: colors.cyan,
      ),
      _StatCard(
        label: 'Fiches consultées',
        value: profile.history.total,
        icon: Icons.history,
        color: colors.purple,
      ),
      _StatCard(
        label: 'Ma bibliothèque',
        value: profile.watchlistTotal,
        icon: Icons.bookmarks_outlined,
        color: colors.emerald,
        detail:
            '${profile.toWatch.total} à regarder · '
            '${profile.watched.total} vu${_s(profile.watched.total)} · '
            '${profile.favorites.total} favori${_s(profile.favorites.total)}',
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 720 ? 4 : 2;
        const gap = 12.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final card in cards) SizedBox(width: width, child: card),
          ],
        );
      },
    );
  }

  Widget _genresCard(CineBookColors colors) {
    final genres = profile.favoriteGenres;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(colors, 'Genres les plus présents dans vos favoris'),
          const SizedBox(height: 4),
          Text(
            'Part de vos favoris qui portent chaque genre (un titre peut avoir plusieurs genres).',
            style: TextStyle(color: colors.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 14),
          if (genres.isEmpty)
            Text(
              'Marquez des titres comme « Favori » dans votre watchlist pour voir vos genres préférés.',
              style: TextStyle(color: colors.textSecondary),
            )
          else
            for (final genre in genres) _GenreBar(genre: genre),
        ],
      ),
    );
  }

  Widget _favoritesCard(CineBookColors colors) {
    final favorites = profile.favoritesPreview;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            colors,
            'Mes favoris',
            'Voir toute ma bibliothèque',
            onOpenWatchlist,
          ),
          const SizedBox(height: 12),
          if (favorites.isEmpty)
            Text(
              'Aucun favori pour le moment.',
              style: TextStyle(color: colors.textSecondary),
            )
          else
            _posterRow(colors, favorites),
        ],
      ),
    );
  }

  Widget _historyCard(CineBookColors colors) {
    final recent = profile.recentHistory;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            colors,
            'Consultés récemment',
            'Tout l’historique',
            onOpenHistory,
          ),
          const SizedBox(height: 12),
          if (recent.isEmpty)
            Text(
              'Aucune fiche consultée récemment.',
              style: TextStyle(color: colors.textSecondary),
            )
          else
            _posterRow(colors, [for (final h in recent) h.movie]),
        ],
      ),
    );
  }

  Widget _sectionHeader(
    CineBookColors colors,
    String title,
    String action,
    VoidCallback onAction,
  ) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 4,
      spacing: 12,
      children: [
        _title(colors, title),
        TextButton(onPressed: onAction, child: Text(action)),
      ],
    );
  }

  Widget _posterRow(CineBookColors colors, List<MovieBrief> movies) {
    return SizedBox(
      height: 214,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: movies.length,
        separatorBuilder: (context, index) => const SizedBox(width: 12),
        itemBuilder: (context, index) => _PosterTile(
          movie: movies[index],
          onTap: () => onOpenDetails(movies[index]),
        ),
      ),
    );
  }

  Widget _title(CineBookColors colors, String text) => Text(
    text,
    style: TextStyle(
      fontFamily: AppTheme.displayFont,
      fontSize: 20,
      color: colors.textPrimary,
    ),
  );

  static String _s(int n) => n > 1 ? 's' : '';
}

class _StatCard extends StatelessWidget {
  final String label;
  final int value;
  final IconData icon;
  final Color color;
  final String? detail;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    this.detail,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 10),
          Text(
            '$value',
            style: TextStyle(
              fontFamily: AppTheme.displayFont,
              fontSize: 32,
              color: colors.textPrimary,
            ),
          ),
          Text(label, style: TextStyle(color: colors.textSecondary)),
          if (detail != null)
            Text(
              detail!,
              style: TextStyle(color: colors.textMuted, fontSize: 12),
            ),
        ],
      ),
    );
  }
}

class _GenreBar extends StatelessWidget {
  final ProfileGenre genre;

  const _GenreBar({required this.genre});

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final percent = genre.percent.round();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        label:
            '${genre.name} : ${genre.count} favori${genre.count > 1 ? 's' : ''}, $percent %',
        excludeSemantics: true,
        child: Row(
          children: [
            SizedBox(
              width: 110,
              child: Text(
                genre.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.textPrimary),
              ),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: (genre.percent / 100).clamp(0.0, 1.0),
                  minHeight: 10,
                  backgroundColor: colors.surfaceElevated,
                  color: colors.accent,
                ),
              ),
            ),
            SizedBox(
              width: 76,
              child: Text(
                '${genre.count} · $percent %',
                textAlign: TextAlign.end,
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterTile extends StatelessWidget {
  final MovieBrief movie;
  final VoidCallback onTap;

  const _PosterTile({required this.movie, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final url = movie.posterUrl;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        width: 110,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                width: 110,
                height: 165,
                child: url == null
                    ? _placeholder(colors)
                    : Image.network(
                        url,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stack) =>
                            _placeholder(colors),
                      ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              movie.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.textPrimary, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(CineBookColors colors) => Container(
    color: colors.posterPlaceholder,
    child: Icon(Icons.movie_outlined, color: colors.textMuted),
  );
}

class _EmptyProfile extends StatelessWidget {
  final CineBookColors colors;

  const _EmptyProfile({required this.colors});

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      padding: const EdgeInsets.all(28),
      child: Column(
        children: [
          Icon(Icons.theaters_outlined, size: 40, color: colors.accent),
          const SizedBox(height: 12),
          Text(
            'Votre profil cinématographique est vide',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AppTheme.displayFont,
              fontSize: 20,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Ajoutez des films et des séries à votre watchlist, marquez vos favoris et consultez des fiches : vos statistiques apparaîtront ici.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.textSecondary, height: 1.4),
          ),
        ],
      ),
    );
  }
}
