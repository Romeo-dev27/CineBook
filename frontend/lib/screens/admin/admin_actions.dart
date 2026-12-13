part of '../admin_dashboard_screen.dart';

extension _AdminActions on _AdminDashboardScreenState {
  Future<void> _toggleUserStatus(AdminUser user) async {
    final targetActive = !user.isActive;
    final confirmed = await showConfirmDialog(
      context,
      title: Text(
        targetActive ? 'Réactiver ce compte ?' : 'Désactiver ce compte ?',
      ),
      content: Text(
        targetActive
            ? 'L’utilisateur ${user.email} pourra de nouveau se connecter.'
            : 'L’utilisateur ${user.email} ne pourra plus se connecter ni utiliser son jeton d’accès.',
      ),
      action: Text(targetActive ? 'Réactiver' : 'Désactiver'),
    );
    if (!confirmed) return;
    try {
      await _adminService.updateUserStatus(user.id, targetActive);
      await Future.wait([_loadUsers(), _loadOverview()]);
      if (mounted) {
        _showMessage(targetActive ? 'Compte réactivé.' : 'Compte désactivé.');
      }
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    }
  }

  Future<void> _toggleUserRole(AdminUser user) async {
    final nextRole = user.isAdmin ? 'USER' : 'ADMIN';
    final confirmed = await showConfirmDialog(
      context,
      title: Text(
        nextRole == 'ADMIN'
            ? 'Accorder les droits ADMIN ?'
            : 'Révoquer les droits ADMIN ?',
      ),
      content: Text(
        nextRole == 'ADMIN'
            ? 'L’utilisateur ${user.email} aura accès au tableau de bord administrateur.'
            : 'L’utilisateur ${user.email} redeviendra un utilisateur standard (USER).',
      ),
      action: const Text('Confirmer'),
    );
    if (!confirmed) return;
    try {
      await _adminService.updateUserRole(user.id, nextRole);
      await Future.wait([_loadUsers(), _loadOverview()]);
      if (mounted) {
        _showMessage('Rôle mis à jour vers $nextRole.');
      }
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    }
  }

  Future<void> _confirmDeleteMovie(MovieDetail movie) async {
    final confirmed = await showConfirmDialog(
      context,
      title: const Text('Retirer du catalogue CineBook ?'),
      content: Text(
        '« ${movie.title} (${movie.year}) » sera retiré uniquement du catalogue CineBook et des watchlists locales. La fiche TMDb reste intacte.',
      ),
      action: const Text('Retirer'),
    );
    if (!confirmed) return;
    try {
      await _adminService.deleteMovie(movie.id);
      await Future.wait([_loadMovies(), _loadOverview()]);
      widget.onCatalogueChanged?.call();
      if (mounted) {
        _showMessage('Film retiré du catalogue CineBook.');
      }
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    }
  }

  Future<void> _openEditMovieDialog(MovieDetail movie) async {
    final edits = await showDialog<MovieEdits>(
      context: context,
      builder: (_) => EditMovieDialog(movie: movie, allTags: _allTags),
    );
    if (edits == null) return;
    try {
      await _adminService.updateMovie(
        movie.id,
        title: edits.title,
        year: edits.year,
        overview: edits.overview,
        voteAverage: edits.voteAverage,
        pacing: edits.pacing,
        genres: edits.genres,
        atmosphereTags: edits.atmosphereTags,
      );
      await _loadMovies();
      widget.onCatalogueChanged?.call();
      if (mounted) _showMessage('Métadonnées mises à jour.');
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    }
  }

  Future<void> _openTmdbImportDialog() {
    return showDialog<void>(
      context: context,
      builder: (_) => TmdbImportDialog(
        search: (query, year) => _adminService.searchTmdb(query, year: year),
        importMovie: _importFromTmdb,
        onImported: (item) {
          if (mounted) _showMessage('« ${item.title} » importé dans CineBook.');
        },
      ),
    );
  }

  Future<void> _importFromTmdb(TmdbSearchResult item) async {
    await _adminService.importFromTmdb(item.tmdbId);
    await Future.wait([_loadMovies(), _loadOverview()]);
    widget.onCatalogueChanged?.call();
  }
}
