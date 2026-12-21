import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../models/admin_statistics.dart';
import '../../theme/app_theme.dart';
import '../section_card.dart';

/// Tableau de bord statistique de l'administration : cartes, graphiques et classements.
/// Widget sans état : toutes les valeurs viennent du serveur ([AdminStatistics]).
class AdminStatisticsView extends StatelessWidget {
  final AdminStatistics stats;

  const AdminStatisticsView({super.key, required this.stats});

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _cards(colors),
        const SizedBox(height: 16),
        _split(
          _DonutCard(
            title: 'FILMS ET SÉRIES',
            centerLabel: 'titres',
            slices: [
              _Slice('Films', stats.catalog.movies, colors.gold),
              _Slice('Séries', stats.catalog.series, colors.cyan),
            ],
          ),
          _DonutCard(
            title: 'COMPTES PAR RÔLE',
            centerLabel: 'comptes',
            slices: [
              _Slice('USER', stats.users.users, colors.emerald),
              _Slice('ADMIN', stats.users.admins, colors.purple),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _BarsCard(
          title: 'INSCRIPTIONS · 30 DERNIERS JOURS',
          caption:
              '${stats.signupsLast7Days} sur 7 jours · ${stats.signupsLast30Days} sur 30 jours',
          emptyText: 'Aucune inscription sur les 30 derniers jours.',
          days: stats.signupsByDay,
          color: colors.gold,
          unit: 'inscription',
        ),
        const SizedBox(height: 16),
        _split(
          _BarsCard(
            title: 'FICHES CONSULTÉES · 14 JOURS',
            caption:
                'Titres dont la dernière consultation par un utilisateur date de ce jour.',
            emptyText: 'Aucune consultation sur les 14 derniers jours.',
            days: stats.viewsByDay,
            color: colors.cyan,
            unit: 'fiche',
          ),
          _BarsCard(
            title: 'AJOUTS À LA WATCHLIST · 14 JOURS',
            caption: 'Titres ajoutés par jour, tous statuts confondus.',
            emptyText: 'Aucun ajout sur les 14 derniers jours.',
            days: stats.watchlistAddsByDay,
            color: colors.emerald,
            unit: 'ajout',
          ),
        ),
        const SizedBox(height: 16),
        _split(
          _RankingCard(
            title: 'TITRES LES PLUS CONSULTÉS',
            unit: 'utilisateur',
            items: stats.mostConsulted,
            emptyText: 'Aucune consultation enregistrée.',
          ),
          _RankingCard(
            title: 'TITRES LES PLUS FAVORIS',
            unit: 'favori',
            items: stats.mostFavorited,
            emptyText: 'Aucun favori enregistré.',
          ),
        ),
      ],
    );
  }

  Widget _cards(CineBookColors colors) {
    final u = stats.users;
    final c = stats.catalog;
    final e = stats.engagement;
    final cards = [
      _StatCard(
        'Utilisateurs',
        u.total,
        Icons.people_outline,
        '${u.active} actif${_s(u.active)} · ${u.inactive} désactivé${_s(u.inactive)}',
      ),
      _StatCard('Comptes USER', u.users, Icons.person_outline),
      _StatCard(
        'Administrateurs',
        u.admins,
        Icons.admin_panel_settings_outlined,
      ),
      _StatCard('Titres au catalogue', c.total, Icons.video_library_outlined),
      _StatCard('Films', c.movies, Icons.movie_outlined),
      _StatCard('Séries', c.series, Icons.tv_outlined),
      _StatCard(
        'Favoris',
        e.favorites,
        Icons.favorite_border,
        '${e.watchlistTotal} entrée${_s(e.watchlistTotal)} de watchlist',
      ),
      _StatCard(
        'Fiches consultées',
        e.historyTotal,
        Icons.history,
        'un titre compté une fois par utilisateur',
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 860
            ? 4
            : constraints.maxWidth >= 520
            ? 3
            : 2;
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

  /// Deux cartes côte à côte sur grand écran, empilées sur mobile.
  Widget _split(Widget a, Widget b) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 700) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [a, const SizedBox(height: 16), b],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: a),
            const SizedBox(width: 16),
            Expanded(child: b),
          ],
        );
      },
    );
  }

  static String _s(int n) => n > 1 ? 's' : '';
}

class _StatCard extends StatelessWidget {
  final String label;
  final int value;
  final IconData icon;
  final String? detail;

  const _StatCard(this.label, this.value, this.icon, [this.detail]);

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 108),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: colors.gold, size: 20),
            const SizedBox(height: 8),
            Text(
              '$value',
              style: TextStyle(
                fontFamily: AppTheme.displayFont,
                fontSize: 30,
                color: colors.textPrimary,
              ),
            ),
            Text(label, style: TextStyle(color: colors.textSecondary)),
            if (detail != null)
              Text(
                detail!,
                style: TextStyle(color: colors.textMuted, fontSize: 11),
              ),
          ],
        ),
      ),
    );
  }
}

class _Slice {
  final String label;
  final int value;
  final Color color;

  const _Slice(this.label, this.value, this.color);
}

class _DonutCard extends StatelessWidget {
  final String title;
  final String centerLabel;
  final List<_Slice> slices;

  const _DonutCard({
    required this.title,
    required this.centerLabel,
    required this.slices,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final total = slices.fold<int>(0, (sum, s) => sum + s.value);
    return SectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: sectionLabelStyle(colors.accent)),
          const SizedBox(height: 14),
          if (total == 0)
            Text(
              'Aucune donnée.',
              style: TextStyle(color: colors.textSecondary),
            )
          else
            Semantics(
              label:
                  '$title : ${slices.map((s) => '${s.label} ${s.value}').join(', ')}',
              excludeSemantics: true,
              child: Wrap(
                spacing: 20,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 120,
                    height: 120,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CustomPaint(
                          size: const Size(120, 120),
                          painter: _DonutPainter(
                            slices,
                            colors.surfaceElevated,
                          ),
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$total',
                              style: TextStyle(
                                fontFamily: AppTheme.displayFont,
                                fontSize: 24,
                                color: colors.textPrimary,
                              ),
                            ),
                            Text(
                              centerLabel,
                              style: TextStyle(
                                color: colors.textMuted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 220,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final s in slices)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: s.color,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    s.label,
                                    style: TextStyle(color: colors.textPrimary),
                                  ),
                                ),
                                Text(
                                  '${s.value} · ${_percent(s.value, total)}',
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Pourcentage lisible : une petite part non nulle n'est jamais affichée « 0 % ».
String _percent(int value, int total) {
  final pct = (value * 100 / total).round();
  return value > 0 && pct == 0 ? '< 1 %' : '$pct %';
}

class _DonutPainter extends CustomPainter {
  final List<_Slice> slices;
  final Color track;

  _DonutPainter(this.slices, this.track);

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 16.0;
    final rect = Offset.zero & size;
    final arc = rect.deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(arc, 0, math.pi * 2, false, paint..color = track);
    final total = slices.fold<int>(0, (sum, s) => sum + s.value);
    if (total == 0) return;
    var start = -math.pi / 2;
    for (final s in slices) {
      if (s.value == 0) continue;
      final sweep = math.pi * 2 * s.value / total;
      canvas.drawArc(arc, start, sweep, false, paint..color = s.color);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) =>
      old.slices != slices || old.track != track;
}

class _BarsCard extends StatelessWidget {
  final String title;
  final String caption;
  final String emptyText;
  final List<DailyCount> days;
  final Color color;
  final String unit;

  const _BarsCard({
    required this.title,
    required this.caption,
    required this.emptyText,
    required this.days,
    required this.color,
    required this.unit,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final total = days.fold<int>(0, (sum, d) => sum + d.count);
    final peak = days.fold<int>(0, (m, d) => math.max(m, d.count));
    return SectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: sectionLabelStyle(colors.accent)),
          const SizedBox(height: 4),
          Text(
            caption,
            style: TextStyle(color: colors.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 14),
          if (total == 0)
            Text(emptyText, style: TextStyle(color: colors.textSecondary))
          else ...[
            Semantics(
              label:
                  '$title : $total $unit${total > 1 ? 's' : ''}, maximum $peak en un jour',
              excludeSemantics: true,
              child: SizedBox(
                height: 110,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final d in days)
                      Expanded(
                        child: Tooltip(
                          message:
                              '${_shortDate(d.date)} : ${d.count} $unit${d.count > 1 ? 's' : ''}',
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 1),
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: FractionallySizedBox(
                                heightFactor: d.count == 0
                                    ? 0.02
                                    : math.max(0.06, d.count / peak),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: d.count == 0
                                        ? colors.surfaceElevated
                                        : color,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _shortDate(days.first.date),
                  style: TextStyle(color: colors.textMuted, fontSize: 11),
                ),
                Text(
                  _shortDate(days.last.date),
                  style: TextStyle(color: colors.textMuted, fontSize: 11),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'max. $peak par jour · total $total',
              style: TextStyle(color: colors.textSecondary, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  /// « 2026-12-21 » -> « 21/12 ».
  static String _shortDate(String iso) {
    final parts = iso.split('-');
    return parts.length == 3 ? '${parts[2]}/${parts[1]}' : iso;
  }
}

class _RankingCard extends StatelessWidget {
  final String title;
  final String unit;
  final List<RankedTitle> items;
  final String emptyText;

  const _RankingCard({
    required this.title,
    required this.unit,
    required this.items,
    required this.emptyText,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return SectionCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: sectionLabelStyle(colors.accent)),
          const SizedBox(height: 12),
          if (items.isEmpty)
            Text(emptyText, style: TextStyle(color: colors.textSecondary))
          else
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(color: colors.textMuted),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '${items[i].title}${items[i].isSeries ? ' · Série' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: colors.textPrimary),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${items[i].count} $unit${items[i].count > 1 ? 's' : ''}',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
