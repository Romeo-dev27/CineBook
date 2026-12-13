part of '../home_screen.dart';

extension _HomeHero on _HomeScreenState {
  Widget _buildHero({required bool isDesktop}) {
    final featured = _quickPicks.isEmpty ? null : _quickPicks.first;
    final hasBackdrop = featured?.backdropUrl != null;
    final isGuest = !_authService.isAuthenticated;
    final foreground = hasBackdrop
        ? const Color(0xFFF8F5EE)
        : _colors.textPrimary;
    final secondary = hasBackdrop
        ? const Color(0xFFD7D2C8)
        : _colors.textSecondary;
    final eyebrowColor = hasBackdrop ? const Color(0xFFE4C586) : _colors.accent;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isDesktop ? 24 : 0,
        isDesktop ? 20 : 8,
        isDesktop ? 24 : 0,
        isDesktop ? 24 : 26,
      ),
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 300),
        decoration: BoxDecoration(
          color: _colors.surface,
          border: Border.all(color: _colors.border),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Stack(
          children: [
            if (hasBackdrop)
              Positioned.fill(
                child: Image.network(
                  featured!.backdropUrl!,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                  cacheWidth:
                      (MediaQuery.sizeOf(context).width *
                              MediaQuery.devicePixelRatioOf(context))
                          .round(),
                  semanticLabel: 'Image du film ${featured.title}',
                  errorBuilder: (context, error, stackTrace) =>
                      const ColoredBox(color: Color(0xFF151719)),
                ),
              ),
            if (hasBackdrop)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Colors.black.withValues(alpha: 0.88),
                        Colors.black.withValues(alpha: 0.52),
                        Colors.black.withValues(alpha: 0.16),
                      ],
                      stops: const [0, 0.58, 1],
                    ),
                  ),
                ),
              ),
            _heroContent(
              isDesktop,
              isGuest,
              foreground,
              secondary,
              eyebrowColor,
              featured,
              hasBackdrop,
            ),
          ],
        ),
      ),
    );
  }

  Widget _heroContent(
    bool isDesktop,
    bool isGuest,
    Color foreground,
    Color secondary,
    Color eyebrowColor,
    MovieBrief? featured,
    bool hasBackdrop,
  ) {
    return Padding(
      padding: EdgeInsets.all(isDesktop ? 38 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _heroEyebrow(isGuest, eyebrowColor, secondary),
          SizedBox(height: isDesktop ? 42 : 30),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Text(
              isGuest
                  ? 'Quel film regarder ce soir ?'
                  : 'TON CINÉMA.\nTES VIBES.',
              style: TextStyle(
                fontFamily: AppTheme.displayFont,
                color: foreground,
                fontSize: isDesktop ? 58 : 38,
                fontWeight: FontWeight.w600,
                height: 1.02,
                letterSpacing: -1.2,
              ),
            ),
          ),
          const SizedBox(height: 18),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 610),
            child: Text(
              isGuest
                  ? 'Recherche un film que tu aimes ou choisis une suggestion. CineBook te propose aussitôt des films proches de son atmosphère.'
                  : 'Un film suffit pour trouver la prochaine séance qui te ressemble. Mélange les ambiances, ajuste le rythme et fais place aux découvertes.',
              style: TextStyle(
                color: secondary,
                fontSize: isDesktop ? 15 : 13,
                height: 1.6,
              ),
            ),
          ),
          if (isGuest) ...[
            const SizedBox(height: 12),
            Text(
              'Aucune inscription nécessaire. Un compte sert uniquement à sauvegarder ta Watchlist.',
              style: TextStyle(
                color: hasBackdrop
                    ? const Color(0xFFBDB8AE)
                    : _colors.textMuted,
                fontSize: 11,
                height: 1.5,
              ),
            ),
          ],
          const SizedBox(height: 28),
          Container(
            height: 1,
            color: hasBackdrop
                ? Colors.white.withValues(alpha: 0.24)
                : _colors.border,
          ),
          const SizedBox(height: 14),
          _heroLinks(eyebrowColor, secondary, featured, hasBackdrop),
        ],
      ),
    );
  }

  Widget _heroEyebrow(bool isGuest, Color eyebrowColor, Color secondary) {
    return Row(
      children: [
        Expanded(
          child: Text(
            isGuest ? 'DÉCOUVRIR SANS COMPTE' : 'CINEBOOK PRÉSENTE',
            style: TextStyle(
              color: eyebrowColor,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
            ),
          ),
        ),
        Text(
          'SÉANCE 001',
          style: TextStyle(
            color: secondary,
            fontSize: 9,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.6,
          ),
        ),
      ],
    );
  }

  Widget _heroLinks(
    Color eyebrowColor,
    Color secondary,
    MovieBrief? featured,
    bool hasBackdrop,
  ) {
    return Wrap(
      spacing: 20,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        InkWell(
          onTap: _openLibrary,
          borderRadius: BorderRadius.circular(2),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.video_library_outlined,
                  size: 13,
                  color: eyebrowColor,
                ),
                const SizedBox(width: 5),
                Text(
                  _catalogueCount == null
                      ? 'BIBLIOTHÈQUE'
                      : '$_catalogueCount FILMS · BIBLIOTHÈQUE',
                  style: TextStyle(
                    color: eyebrowColor,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ),
          ),
        ),
        for (final word in const ['AMBIANCE', 'RYTHME', 'DÉCOUVERTE'])
          _heroKeyword(word, secondary),
        if (featured != null)
          Text(
            'À L’AFFICHE · ${featured.title.toUpperCase()}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: eyebrowColor,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
      ],
    );
  }

  Widget _heroKeyword(String word, Color color) => Text(
    word,
    style: TextStyle(
      color: color,
      fontSize: 9,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.5,
    ),
  );
}
