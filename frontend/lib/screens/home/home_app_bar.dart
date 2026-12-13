part of '../home_screen.dart';

extension _HomeAppBar on _HomeScreenState {
  PreferredSizeWidget _appBar(bool isDesktop, bool isCompact) {
    return AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: _colors.surface,
      surfaceTintColor: Colors.transparent,
      toolbarHeight: isCompact ? 64 : 72,
      titleSpacing: isCompact ? 12 : 24,
      bottom: isDesktop
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(68),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: _buildHeaderSearch(),
              ),
            ),
      title: Row(
        children: [
          Flexible(
            flex: isDesktop ? 2 : 1,
            child: CineBookLogo(
              compact: isCompact,
              showTagline: !isCompact,
              onTap: () => _pageController.animateTo(
                0,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOut,
              ),
            ),
          ),
          if (isDesktop) ...[
            const SizedBox(width: 32),
            Expanded(flex: 3, child: _buildHeaderSearch()),
          ],
        ],
      ),
      actions: _appBarActions(isCompact),
    );
  }

  List<Widget> _appBarActions(bool isCompact) {
    return [
      IconButton(
        tooltip: 'Bibliothèque',
        icon: const Icon(Icons.video_library_outlined, size: 20),
        onPressed: _openLibrary,
      ),
      IconButton(
        tooltip: widget.themeController.themeMode == ThemeMode.dark
            ? 'Passer au thème clair'
            : 'Passer au thème sombre',
        icon: Icon(
          widget.themeController.themeMode == ThemeMode.dark
              ? Icons.light_mode_outlined
              : Icons.dark_mode_outlined,
          size: 20,
        ),
        onPressed: widget.themeController.toggle,
      ),
      if (isCompact)
        IconButton(
          tooltip: _authService.isAuthenticated
              ? 'Watchlist (${_authService.watchlist.length})'
              : 'Watchlist',
          icon: Badge(
            isLabelVisible:
                _authService.isAuthenticated &&
                _authService.watchlist.isNotEmpty,
            label: Text('${_authService.watchlist.length}'),
            child: const Icon(Icons.bookmarks_outlined, size: 21),
          ),
          onPressed: () {
            FocusScope.of(context).unfocus();
            _scaffoldKey.currentState?.openEndDrawer();
          },
        )
      else
        TextButton.icon(
          onPressed: () {
            FocusScope.of(context).unfocus();
            _scaffoldKey.currentState?.openEndDrawer();
          },
          icon: const Icon(Icons.bookmarks_outlined, size: 18),
          label: Text(
            _authService.isAuthenticated
                ? 'Watchlist (${_authService.watchlist.length})'
                : 'Watchlist',
          ),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
        ),
      if (isCompact && !_authService.isAuthenticated)
        IconButton(
          tooltip: 'Connexion (facultative)',
          icon: const Icon(Icons.account_circle_outlined),
          onPressed: () => AuthDialog.show(context, _authService),
        )
      else if (!_authService.isAuthenticated)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
          child: OutlinedButton.icon(
            icon: const Icon(Icons.login, size: 16),
            label: const Text('Connexion'),
            onPressed: () => AuthDialog.show(context, _authService),
          ),
        )
      else ...[
        if (!isCompact && _authService.isAdmin) _adminShortcut(),
        _accountButton(),
      ],
      const SizedBox(width: 8),
    ];
  }

  Widget _adminShortcut() {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: TextButton.icon(
        onPressed: _openAdminDashboard,
        icon: Icon(
          Icons.admin_panel_settings_outlined,
          size: 18,
          color: _colors.gold,
        ),
        label: Text(
          'Admin',
          style: TextStyle(color: _colors.gold, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _accountButton() {
    return PopupMenuButton<String>(
      tooltip: _authService.currentUser?.email ?? 'Mon compte',
      offset: const Offset(0, 44),
      onSelected: (value) {
        if (value == 'profile') {
          _openUserProfile();
        } else if (value == 'watchlist') {
          _scaffoldKey.currentState?.openEndDrawer();
        } else if (value == 'admin') {
          _openAdminDashboard();
        } else if (value == 'logout') {
          _authService.logout();
        }
      },
      itemBuilder: _accountMenuItems,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: UserAvatar(user: _authService.currentUser, size: 32),
      ),
    );
  }

  List<PopupMenuEntry<String>> _accountMenuItems(BuildContext context) {
    return [
      PopupMenuItem<String>(
        enabled: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _authService.currentUser?.effectiveDisplayName ?? '',
              style: TextStyle(
                color: _colors.textPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
            Text(
              _authService.currentUser?.email ?? '',
              style: TextStyle(color: _colors.textMuted, fontSize: 11),
            ),
          ],
        ),
      ),
      const PopupMenuDivider(),
      const PopupMenuItem<String>(
        value: 'profile',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.person_outline, size: 18),
          title: Text('Mon Profil'),
        ),
      ),
      const PopupMenuItem<String>(
        value: 'watchlist',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.bookmarks_outlined, size: 18),
          title: Text('Ma Watchlist'),
        ),
      ),
      if (_authService.isAdmin)
        PopupMenuItem<String>(
          value: 'admin',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.admin_panel_settings_outlined,
              size: 18,
              color: _colors.gold,
            ),
            title: Text(
              'Administration',
              style: TextStyle(color: _colors.gold),
            ),
          ),
        ),
      const PopupMenuDivider(),
      PopupMenuItem<String>(
        value: 'logout',
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.logout, size: 18, color: _colors.ruby),
          title: Text('Déconnexion', style: TextStyle(color: _colors.ruby)),
        ),
      ),
    ];
  }

  Widget _buildServerNotice() {
    if (_serverNotice == _ServerNotice.none) return const SizedBox.shrink();
    final isWaking = _serverNotice == _ServerNotice.waking;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: _colors.surfaceElevated,
          border: Border(bottom: BorderSide(color: _colors.border)),
        ),
        child: Row(
          children: [
            if (isWaking)
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: _colors.accent,
                ),
              )
            else
              Icon(Icons.cloud_off_outlined, size: 18, color: _colors.ruby),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                isWaking
                    ? 'Le serveur démarre. Cela peut prendre environ une minute, la page se complétera toute seule.'
                    : 'Le serveur ne répond pas. Vérifiez votre connexion Internet puis réessayez.',
                style: TextStyle(color: _colors.textPrimary, fontSize: 12),
              ),
            ),
            if (!isWaking)
              TextButton(
                onPressed: () => _startHome(isRetry: true),
                child: const Text('Réessayer'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderSearch() {
    return MovieSearchBar(
      apiService: _apiService,
      selectedSeeds: _selectedSeeds,
      onMovieSelected: (movie) {
        if (!_selectedSeeds.any((seed) => seed.id == movie.id)) {
          _toggleSeed(movie);
        }
      },
    );
  }
}
