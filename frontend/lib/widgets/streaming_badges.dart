import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../services/external_links.dart';
import '../theme/app_theme.dart';

class StreamingBadges extends StatelessWidget {
  final List<WatchProvider> providers;
  final bool showHeader;
  final int maxBadges;
  final double logoSize;

  const StreamingBadges({
    super.key,
    required this.providers,
    this.showHeader = true,
    this.maxBadges = 4,
    this.logoSize = 16,
  });

  @override
  Widget build(BuildContext context) {
    // Seuls l'abonnement et le gratuit font un badge ; location et achat ont leur propre bloc (StoreOffers).
    final badgeProviders = providers.where((p) => p.isBadge).toList();
    if (badgeProviders.isEmpty) return const SizedBox.shrink();
    final colors = context.cineColors;
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
    // Une même plateforme peut arriver sous plusieurs identifiants
    // (ex. Paramount+ direct et via une chaîne) : on n'affiche qu'un badge par nom affiché.
    final seen = <String>{};
    final unique = badgeProviders
        .where(
          (p) => seen.add(
            _getPlatformStyle(p.name, colors, isDarkTheme).displayName,
          ),
        )
        .toList();
    final displayProviders = unique.take(maxBadges).toList();
    final remainingCount = unique.length - displayProviders.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showHeader) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.tv_outlined, size: 12, color: colors.textMuted),
              const SizedBox(width: 5),
              Text(
                'DISPONIBLE SUR',
                style: TextStyle(
                  color: colors.textMuted,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
        ],
        Wrap(
          spacing: 7,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ...displayProviders.map(
              (provider) => _buildProviderBadge(context, colors, provider),
            ),
            if (remainingCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: colors.surfaceElevated,
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: colors.border),
                ),
                child: Text(
                  '+$remainingCount autre${remainingCount > 1 ? 's' : ''}',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildProviderBadge(
    BuildContext context,
    CineBookColors colors,
    WatchProvider provider,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final style = _getPlatformStyle(provider.name, colors, isDark);
    final pixelSize = (logoSize * MediaQuery.devicePixelRatioOf(context))
        .round();

    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: style.backgroundColor,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: style.borderColor.withValues(alpha: 0.75)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: provider.logoUrl != null
                ? Image.network(
                    provider.logoUrl!,
                    width: logoSize,
                    height: logoSize,
                    cacheWidth: pixelSize,
                    fit: BoxFit.contain,
                    semanticLabel: provider.name,
                    errorBuilder: (context, error, stackTrace) =>
                        _buildFallbackIcon(style, logoSize),
                  )
                : _buildFallbackIcon(style, logoSize),
          ),
          const SizedBox(width: 6),
          Text(
            style.displayName,
            style: TextStyle(
              color: style.textColor,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.1,
            ),
          ),
          if (provider.hasLink) ...[
            const SizedBox(width: 5),
            Icon(Icons.open_in_new, size: 11, color: style.textColor),
          ],
        ],
      ),
    );

    // Cliquable seulement avec un lien direct valide fourni par les données ; sinon simple badge.
    final url = provider.url;
    if (url == null) return badge;
    return Semantics(
      link: true,
      label: 'Ouvrir ${style.displayName} (nouvel onglet)',
      excludeSemantics: true,
      child: Tooltip(
        message: 'Ouvrir sur ${style.displayName}',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: externalLink(
            uri: url,
            builder: (context, onTap) => GestureDetector(
              key: ValueKey('provider-link-${provider.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: badge,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFallbackIcon(_PlatformStyle style, double size) {
    return Container(
      width: size,
      height: size,
      color: style.borderColor.withValues(alpha: 0.16),
      alignment: Alignment.center,
      child: Text(
        style.displayName.isNotEmpty ? style.displayName.substring(0, 1) : '▶',
        style: TextStyle(
          color: style.borderColor,
          fontSize: size * 0.58,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  _PlatformStyle _getPlatformStyle(
    String rawName,
    CineBookColors colors,
    bool isDark,
  ) {
    final lower = rawName.toLowerCase();
    const netflixRed = Color(0xFFE50914);
    const primeBlue = Color(0xFF00A8E1);
    const appleGrey = Color(0xFF8E8E93);
    const disneyBlue = Color(0xFF3E63DD);
    const maxPurple = Color(0xFF9E47FF);
    const canalGold = Color(0xFFD7B32C);
    const paramountBlue = Color(0xFF0064FF);

    if (lower.contains('netflix')) {
      return _PlatformStyle(
        displayName: 'Netflix',
        borderColor: netflixRed,
        backgroundColor: isDark ? const Color(0xFF2A090B) : colors.surface,
        textColor: isDark ? const Color(0xFFFFEEEE) : colors.textPrimary,
      );
    }
    if (lower.contains('prime') || lower.contains('amazon')) {
      return _PlatformStyle(
        displayName: 'Prime Video',
        borderColor: primeBlue,
        backgroundColor: isDark ? const Color(0xFF071E30) : colors.surface,
        textColor: isDark ? const Color(0xFFDDF5FF) : colors.textPrimary,
      );
    }
    if (lower.contains('apple')) {
      return _PlatformStyle(
        displayName: 'Apple TV',
        borderColor: appleGrey,
        backgroundColor: isDark ? const Color(0xFF1C1C1E) : colors.surface,
        textColor: isDark ? const Color(0xFFF2F2F7) : colors.textPrimary,
      );
    }
    if (lower.contains('disney')) {
      return _PlatformStyle(
        displayName: 'Disney+',
        borderColor: disneyBlue,
        backgroundColor: isDark ? const Color(0xFF0B183B) : colors.surface,
        textColor: isDark ? const Color(0xFFE5EDFF) : colors.textPrimary,
      );
    }
    if (lower.contains('max') || lower.contains('hbo')) {
      return _PlatformStyle(
        displayName: 'Max',
        borderColor: maxPurple,
        backgroundColor: isDark ? const Color(0xFF211033) : colors.surface,
        textColor: isDark ? const Color(0xFFF4EBFF) : colors.textPrimary,
      );
    }
    if (lower.contains('canal')) {
      return _PlatformStyle(
        displayName: 'Canal+',
        borderColor: canalGold,
        backgroundColor: isDark ? const Color(0xFF292207) : colors.surface,
        textColor: isDark ? const Color(0xFFFFF8D6) : colors.textPrimary,
      );
    }
    if (lower.contains('paramount')) {
      return _PlatformStyle(
        displayName: 'Paramount+',
        borderColor: paramountBlue,
        backgroundColor: isDark ? const Color(0xFF071B35) : colors.surface,
        textColor: isDark ? const Color(0xFFE5F0FF) : colors.textPrimary,
      );
    }
    return _PlatformStyle(
      displayName: _cleanGenericName(rawName),
      borderColor: colors.border,
      backgroundColor: colors.surfaceElevated,
      textColor: colors.textSecondary,
    );
  }

  String _cleanGenericName(String name) {
    var clean = name;
    for (final suffix in [' Standard with Ads', ' with Ads', ' Channel']) {
      clean = clean.replaceAll(suffix, '');
    }
    return clean;
  }
}

class _PlatformStyle {
  final String displayName;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;

  const _PlatformStyle({
    required this.displayName,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
  });
}

/// Offres de location et d'achat d'une fiche détaillée, séparées des badges d'abonnement.
/// Texte discret : ce n'est pas une disponibilité incluse dans un abonnement.
class StoreOffers extends StatelessWidget {
  final List<WatchProvider> providers;

  const StoreOffers({super.key, required this.providers});

  static String _names(List<WatchProvider> list) {
    final seen = <String>{};
    return list.where((p) => seen.add(p.name)).map((p) => p.name).join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final rentals = providers.where((p) => p.isRental).toList();
    final purchases = providers.where((p) => p.isPurchase).toList();
    if (rentals.isEmpty && purchases.isEmpty) return const SizedBox.shrink();
    final colors = context.cineColors;
    Widget line(String label, List<WatchProvider> list) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label : ',
              style: TextStyle(
                color: colors.textMuted,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(
              text: _names(list),
              style: TextStyle(color: colors.textSecondary),
            ),
          ],
        ),
        style: const TextStyle(fontSize: 11, height: 1.4),
      ),
    );

    return Column(
      key: const ValueKey('store-offers'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (rentals.isNotEmpty) line('En location', rentals),
        if (purchases.isNotEmpty) line('À l’achat', purchases),
      ],
    );
  }
}

/// Mention de la source des disponibilités (TMDb : données fournies par JustWatch).
class JustWatchAttribution extends StatelessWidget {
  const JustWatchAttribution({super.key});

  static const String text = 'Disponibilités de streaming : source JustWatch.';

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        key: const ValueKey('justwatch-attribution'),
        style: TextStyle(color: colors.textMuted, fontSize: 10, height: 1.3),
      ),
    );
  }
}
