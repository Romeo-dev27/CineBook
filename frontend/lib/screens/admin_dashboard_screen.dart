import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../models/user.dart';
import '../services/admin_service.dart';
import '../services/api_exception.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/user_avatar.dart';

class AdminDashboardScreen extends StatefulWidget {
  final ApiService apiService;
  final AuthService authService;
  final ValueChanged<MovieBrief>? onOpenDetails;
  final VoidCallback? onCatalogueChanged;

  const AdminDashboardScreen({
    super.key,
    required this.apiService,
    required this.authService,
    this.onOpenDetails,
    this.onCatalogueChanged,
  });

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  late final AdminService _adminService;

  final TextEditingController _movieSearchController = TextEditingController();
  final TextEditingController _userSearchController = TextEditingController();
  Timer? _movieDebounce;
  Timer? _userDebounce;

  bool _isLoadingOverview = true;
  String? _overviewError;
  AdminOverview? _overview;

  bool _isLoadingMovies = true;
  List<MovieDetail> _movies = [];
  List<String> _allTags = [];

  bool _isLoadingUsers = true;
  List<AdminUser> _users = [];
  String _roleFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _adminService = AdminService(widget.authService);
    if (widget.authService.isAdmin) {
      _loadAll();
    }
  }

  @override
  void dispose() {
    _movieSearchController.dispose();
    _userSearchController.dispose();
    _movieDebounce?.cancel();
    _userDebounce?.cancel();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadOverview(),
      _loadMovies(),
      _loadUsers(),
      _loadTags(),
    ]);
  }

  Future<void> _loadTags() async {
    final tags = await widget.apiService.getTags();
    if (mounted) setState(() => _allTags = tags);
  }

  Future<void> _loadOverview() async {
    setState(() {
      _isLoadingOverview = true;
      _overviewError = null;
    });
    try {
      final overview = await _adminService.getOverview();
      if (mounted) {
        setState(() {
          _overview = overview;
          _isLoadingOverview = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _overviewError = ApiException.from(e).message;
          _isLoadingOverview = false;
        });
      }
    }
  }

  Future<void> _loadMovies() async {
    setState(() => _isLoadingMovies = true);
    try {
      final list = await _adminService.getMovies(
        query: _movieSearchController.text,
      );
      if (mounted) {
        setState(() {
          _movies = list;
          _isLoadingMovies = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingMovies = false);
        _showError(e);
      }
    }
  }

  Future<void> _loadUsers() async {
    setState(() => _isLoadingUsers = true);
    try {
      final list = await _adminService.getUsers(
        query: _userSearchController.text,
        role: _roleFilter == 'ALL' ? null : _roleFilter,
      );
      if (mounted) {
        setState(() {
          _users = list;
          _isLoadingUsers = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingUsers = false);
        _showError(e);
      }
    }
  }

  void _showError(Object error) {
    final message = errorMessageFor(error);
    if (message != null) _showMessage(message, isError: true);
  }

  void _showMessage(String msg, {bool isError = false}) {
    final colors = context.cineColors;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? colors.ruby : colors.surfaceElevated,
      ),
    );
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '-';
    final local = dt.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  Future<void> _toggleUserStatus(AdminUser user) async {
    final targetActive = !user.isActive;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          targetActive ? 'Réactiver ce compte ?' : 'Désactiver ce compte ?',
        ),
        content: Text(
          targetActive
              ? 'L’utilisateur ${user.email} pourra de nouveau se connecter.'
              : 'L’utilisateur ${user.email} ne pourra plus se connecter ni utiliser son jeton d’accès.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(targetActive ? 'Réactiver' : 'Désactiver'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _adminService.updateUserStatus(user.id, targetActive);
      await Future.wait([_loadUsers(), _loadOverview()]);
      if (mounted) {
        _showMessage(
          targetActive ? 'Compte réactivé.' : 'Compte désactivé.',
        );
      }
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    }
  }

  Future<void> _toggleUserRole(AdminUser user) async {
    final nextRole = user.isAdmin ? 'USER' : 'ADMIN';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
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
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirmer'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Retirer du catalogue CineBook ?'),
        content: Text(
          '« ${movie.title} (${movie.year}) » sera retiré uniquement du catalogue CineBook et des watchlists locales. La fiche TMDb reste intacte.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Retirer'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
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
    final titleCtrl = TextEditingController(text: movie.title);
    final yearCtrl = TextEditingController(text: '${movie.year}');
    final ratingCtrl = TextEditingController(
      text: movie.voteAverage.toStringAsFixed(1),
    );
    final overviewCtrl = TextEditingController(text: movie.overview ?? '');
    final genresCtrl = TextEditingController(text: movie.genres.join(', '));
    double pacing = movie.pacing.clamp(0.0, 1.0);
    final selectedTags = movie.atmosphereTags.toSet();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Modifier : ${movie.title}'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Titre'),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: yearCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Année'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: ratingCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Note TMDb'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: genresCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Genres (séparés par des virgules)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: overviewCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Synopsis'),
                  ),
                  const SizedBox(height: 12),
                  Text('Rythme (pacing) : ${pacing.toStringAsFixed(2)}'),
                  Slider(
                    value: pacing,
                    min: 0.0,
                    max: 1.0,
                    onChanged: (v) => setDialogState(() => pacing = v),
                  ),
                  if (_allTags.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text('Tags d’atmosphère :'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _allTags.map((tag) {
                        final active = selectedTags.contains(tag);
                        return FilterChip(
                          label: Text(tag),
                          selected: active,
                          onSelected: (v) => setDialogState(() {
                            if (v) {
                              selectedTags.add(tag);
                            } else {
                              selectedTags.remove(tag);
                            }
                          }),
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      try {
        final genres = genresCtrl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        await _adminService.updateMovie(
          movie.id,
          title: titleCtrl.text.trim(),
          year: int.tryParse(yearCtrl.text.trim()) ?? movie.year,
          overview: overviewCtrl.text.trim(),
          voteAverage:
              double.tryParse(ratingCtrl.text.trim()) ?? movie.voteAverage,
          pacing: pacing,
          genres: genres,
          atmosphereTags: selectedTags.toList(),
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

    titleCtrl.dispose();
    yearCtrl.dispose();
    ratingCtrl.dispose();
    overviewCtrl.dispose();
    genresCtrl.dispose();
  }

  Future<void> _openTmdbImportDialog() async {
    final queryCtrl = TextEditingController();
    final yearCtrl = TextEditingController();
    List<TmdbSearchResult> results = [];
    bool searching = false;
    int? importingId;
    String? dialogError;

    await showDialog<void>(
      context: context,
      // Les champs sont libérés avec le dialogue, après son animation de sortie.
      builder: (ctx) => _DisposeWithDialog(
        controllers: [queryCtrl, yearCtrl],
        child: StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> runSearch() async {
              final q = queryCtrl.text.trim();
              if (q.isEmpty) return;
              setDialogState(() {
                searching = true;
                dialogError = null;
              });
              try {
                final list = await _adminService.searchTmdb(
                  q,
                  year: int.tryParse(yearCtrl.text.trim()),
                );
                setDialogState(() {
                  results = list;
                  searching = false;
                });
              } catch (e) {
                setDialogState(() {
                  dialogError = ApiException.from(e).message;
                  searching = false;
                });
              }
            }

            final size = MediaQuery.sizeOf(ctx);
            final narrow = size.width < 600;
            // Petit écran : tout le dialogue défile, clavier ouvert compris.
            final compact = narrow || size.height < 500;

            final titleField = TextField(
              controller: queryCtrl,
              decoration: const InputDecoration(
                labelText: 'Titre TMDb',
                hintText: 'ex: Dune, Parasite...',
              ),
              onSubmitted: (_) => runSearch(),
            );
            final yearField = TextField(
              controller: yearCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Année'),
              onSubmitted: (_) => runSearch(),
            );
            final searchButton = ElevatedButton(
              onPressed: searching ? null : runSearch,
              child: const Text('Chercher'),
            );

            Widget resultTile(TmdbSearchResult item) {
              final summary = Row(
                children: [
                  if (item.posterUrl != null)
                    Image.network(
                      item.posterUrl!,
                      width: 40,
                      height: 60,
                      fit: BoxFit.cover,
                      errorBuilder: (c, e, s) =>
                          const SizedBox(width: 40, height: 60),
                    )
                  else
                    const SizedBox(width: 40, height: 60),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${item.title} (${item.year})',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          'TMDb #${item.tmdbId} • ★ ${item.voteAverage.toStringAsFixed(1)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              );
              final Widget action = item.alreadyInCatalog
                  ? const Chip(label: Text('Déjà présent'))
                  : ElevatedButton(
                      onPressed: importingId != null
                        ? null
                        : () async {
                            setDialogState(() {
                              importingId = item.tmdbId;
                              dialogError = null;
                            });
                            try {
                              await _adminService
                                  .importFromTmdb(item.tmdbId);
                              await Future.wait([
                                _loadMovies(),
                                _loadOverview(),
                              ]);
                              widget.onCatalogueChanged?.call();
                              if (ctx.mounted) {
                                Navigator.of(ctx).pop();
                              }
                              if (mounted) {
                                _showMessage(
                                  '« ${item.title} » importé dans CineBook.',
                                );
                              }
                            } catch (e) {
                              setDialogState(() {
                                importingId = null;
                                dialogError = ApiException.from(e).message;
                              });
                            }
                          },
                      child: Text(
                        importingId == item.tmdbId ? 'Import...' : 'Importer',
                      ),
                    );
              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [summary, const SizedBox(height: 4), action],
                );
              }
              return Row(
                children: [
                  Expanded(child: summary),
                  action,
                ],
              );
            }

            const emptyHint = Center(
              child: Text(
                'Recherchez un film sur TMDb pour l’importer avec analyse couleur et tags.',
                textAlign: TextAlign.center,
              ),
            );
            final searchForm = <Widget>[
              if (narrow) ...[
                titleField,
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: yearField),
                    const SizedBox(width: 8),
                    searchButton,
                  ],
                ),
              ] else
                Row(
                  children: [
                    Expanded(flex: 3, child: titleField),
                    const SizedBox(width: 8),
                    Expanded(child: yearField),
                    const SizedBox(width: 8),
                    searchButton,
                  ],
                ),
              const SizedBox(height: 12),
              if (dialogError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    dialogError!,
                    style: TextStyle(color: context.cineColors.ruby, fontSize: 12),
                  ),
                ),
            ];

            return AlertDialog(
              scrollable: compact,
              insetPadding: compact
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 12)
                  : null,
              contentPadding: compact
                  ? const EdgeInsets.fromLTRB(16, 12, 16, 8)
                  : null,
              title: const Text('Importer un film depuis TMDb'),
              content: compact
                  ? SizedBox(
                      width: 600,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...searchForm,
                          if (searching)
                            const Center(child: CircularProgressIndicator())
                          else if (results.isEmpty)
                            emptyHint
                          else
                            for (final (index, item) in results.indexed) ...[
                              if (index > 0) const Divider(height: 12),
                              resultTile(item),
                            ],
                        ],
                      ),
                    )
                  : SizedBox(
                      width: 600,
                      height: 440,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...searchForm,
                          Expanded(
                            child: searching
                                ? const Center(child: CircularProgressIndicator())
                                : results.isEmpty
                                ? emptyHint
                                : ListView.separated(
                                    itemCount: results.length,
                                    separatorBuilder: (context, i) =>
                                        const Divider(height: 12),
                                    itemBuilder: (context, idx) =>
                                        resultTile(results[idx]),
                                  ),
                          ),
                        ],
                      ),
                    ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Fermer'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;

    if (!widget.authService.isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Administration')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline, size: 42, color: colors.ruby),
                const SizedBox(height: 12),
                Text(
                  'Accès refusé — Espace réservé aux administrateurs.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.textPrimary, fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              Icon(Icons.admin_panel_settings_outlined, color: colors.gold, size: 22),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Administration CineBook',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Actualiser les données',
              icon: const Icon(Icons.refresh),
              onPressed: _loadAll,
            ),
          ],
          bottom: TabBar(
            isScrollable: MediaQuery.sizeOf(context).width < 650,
            indicatorColor: colors.gold,
            labelColor: colors.gold,
            unselectedLabelColor: colors.textSecondary,
            tabs: const [
              Tab(icon: Icon(Icons.dashboard_outlined, size: 18), text: 'Vue d’ensemble'),
              Tab(icon: Icon(Icons.movie_filter_outlined, size: 18), text: 'Catalogue & TMDb'),
              Tab(icon: Icon(Icons.group_outlined, size: 18), text: 'Utilisateurs & Rôles'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildOverviewTab(colors),
            _buildMoviesTab(colors),
            _buildUsersTab(colors),
          ],
        ),
      ),
    );
  }

  Widget _buildOverviewTab(CineBookColors colors) {
    if (_isLoadingOverview) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_overviewError != null || _overview == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _overviewError ?? 'Impossible de charger les statistiques.',
              style: TextStyle(color: colors.ruby),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _loadOverview,
              child: const Text('Réessayer'),
            ),
          ],
        ),
      );
    }

    final ov = _overview!;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _statCard(colors, 'Utilisateurs inscrits', '${ov.totalUsers}', '${ov.activeUsers} actifs · ${ov.adminCount} admin(s)', Icons.people_outline),
                  _statCard(colors, 'Films au catalogue', '${ov.totalMovies}', 'Note moyenne : ${ov.avgMovieRating.toStringAsFixed(2)}/10', Icons.movie_outlined),
                  _statCard(colors, 'Entrées Watchlist', '${ov.totalWatchlistItems}', '${ov.totalHistoryItems} consultations récentes', Icons.bookmarks_outlined),
                ],
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  SizedBox(
                    width: 500,
                    child: _buildBreakdownCard(
                      colors,
                      title: 'GENRES LES PLUS REPRÉSENTÉS',
                      stats: ov.topGenres,
                    ),
                  ),
                  SizedBox(
                    width: 500,
                    child: _buildBreakdownCard(
                      colors,
                      title: 'ATMOSPHÈRES DOMINANTES',
                      stats: ov.topAtmosphereTags,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'INSCRIPTIONS RÉCENTES',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ...ov.recentUsers.map(
                      (u) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: UserAvatar(
                          avatarUrl: u.avatarUrl,
                          initials: u.effectiveName.substring(0, 1).toUpperCase(),
                          size: 36,
                        ),
                        title: Text(
                          u.effectiveName,
                          style: TextStyle(color: colors.textPrimary, fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${u.email} • Inscrit le ${_formatDate(u.createdAt)}',
                          style: TextStyle(color: colors.textMuted, fontSize: 12),
                        ),
                        trailing: _roleChip(colors, u.role, u.isActive),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statCard(
    CineBookColors colors,
    String label,
    String value,
    String subtitle,
    IconData icon,
  ) {
    return Container(
      width: 320,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: colors.surfaceElevated,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: colors.border),
            ),
            child: Icon(icon, color: colors.gold, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontFamily: AppTheme.displayFont,
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(color: colors.textMuted, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBreakdownCard(
    CineBookColors colors, {
    required String title,
    required List<GenreCountStat> stats,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1,
              color: colors.accent,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: stats
                .map(
                  (s) => Chip(
                    label: Text('${s.name} (${s.count})'),
                    backgroundColor: colors.background,
                    side: BorderSide(color: colors.border),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildMoviesTab(CineBookColors colors) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          // Clavier ouvert en paysage : la zone devient minuscule, on garde une
          // hauteur minimale et on défile au lieu de déborder.
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: SizedBox(
                height: math.max(constraints.maxHeight, 200),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 420,
                          child: TextField(
                            controller: _movieSearchController,
                            decoration: const InputDecoration(
                              labelText: 'Rechercher dans le catalogue CineBook',
                              prefixIcon: Icon(Icons.search, size: 18),
                            ),
                            onChanged: (_) {
                              _movieDebounce?.cancel();
                              _movieDebounce = Timer(
                                const Duration(milliseconds: 300),
                                _loadMovies,
                              );
                            },
                          ),
                        ),
                        ElevatedButton.icon(
                          onPressed: _openTmdbImportDialog,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Ajouter depuis TMDb'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Expanded(
                      child: _isLoadingMovies
                          ? const Center(child: CircularProgressIndicator())
                          : ListView.separated(
                              itemCount: _movies.length,
                              separatorBuilder: (context, i) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, idx) {
                                final movie = _movies[idx];
                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: colors.surface,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: colors.border),
                                  ),
                                  child: Row(
                                    children: [
                                      if (movie.posterUrl != null)
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(2),
                                          child: Image.network(
                                            movie.posterUrl!,
                                            width: 40,
                                            height: 60,
                                            fit: BoxFit.cover,
                                            errorBuilder: (c, e, s) =>
                                                const SizedBox(width: 40, height: 60),
                                          ),
                                        )
                                      else
                                        Container(
                                          width: 40,
                                          height: 60,
                                          color: colors.posterPlaceholder,
                                          child: Icon(Icons.movie_outlined, color: colors.textMuted),
                                        ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${movie.title} (${movie.year})',
                                              style: TextStyle(
                                                fontFamily: AppTheme.displayFont,
                                                fontSize: 18,
                                                fontWeight: FontWeight.w600,
                                                color: colors.textPrimary,
                                              ),
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              'ID #${movie.id} • ★ ${movie.voteAverage.toStringAsFixed(1)} • ${movie.genres.join(', ')}',
                                              style: TextStyle(
                                                color: colors.textSecondary,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (widget.onOpenDetails != null)
                                        IconButton(
                                          tooltip: 'Voir la fiche',
                                          icon: const Icon(Icons.visibility_outlined, size: 18),
                                          onPressed: () =>
                                              widget.onOpenDetails!(movie),
                                        ),
                                      IconButton(
                                        tooltip: 'Modifier les métadonnées',
                                        icon: const Icon(Icons.edit_outlined, size: 18),
                                        onPressed: () => _openEditMovieDialog(movie),
                                      ),
                                      IconButton(
                                        tooltip: 'Retirer du catalogue',
                                        icon: Icon(Icons.delete_outline, color: colors.ruby, size: 19),
                                        onPressed: () => _confirmDeleteMovie(movie),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUsersTab(CineBookColors colors) {
    final currentAdminId = widget.authService.currentUser?.id;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: MediaQuery.sizeOf(context).height < 500
              // Écran bas : la recherche défile avec la liste.
              ? CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: _buildUserFilters(),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 14)),
                    if (_isLoadingUsers)
                      const SliverToBoxAdapter(
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else
                      SliverList.separated(
                        itemCount: _users.length,
                        separatorBuilder: (context, i) =>
                            const SizedBox(height: 8),
                        itemBuilder: (context, idx) => _buildUserTile(
                          colors,
                          _users[idx],
                          currentAdminId,
                        ),
                      ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildUserFilters(),
                    const SizedBox(height: 14),
                    Expanded(
                      child: _isLoadingUsers
                          ? const Center(child: CircularProgressIndicator())
                          : ListView.separated(
                              itemCount: _users.length,
                              separatorBuilder: (context, i) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, idx) => _buildUserTile(
                                colors,
                                _users[idx],
                                currentAdminId,
                              ),
                            ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildUserFilters() {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 420,
          child: TextField(
            controller: _userSearchController,
            decoration: const InputDecoration(
              labelText: 'Rechercher par nom ou email',
              prefixIcon: Icon(Icons.search, size: 18),
            ),
            onChanged: (_) {
              _userDebounce?.cancel();
              _userDebounce = Timer(
                const Duration(milliseconds: 300),
                _loadUsers,
              );
            },
          ),
        ),
        Wrap(
          spacing: 8,
          children: ['ALL', 'USER', 'ADMIN'].map((role) {
            return ChoiceChip(
              label: Text(role == 'ALL' ? 'Tous' : role),
              selected: _roleFilter == role,
              onSelected: (selected) {
                if (!selected) return;
                setState(() => _roleFilter = role);
                _loadUsers();
              },
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildUserTile(
    CineBookColors colors,
    AdminUser u,
    int? currentAdminId,
  ) {
    final isSelf = u.id == currentAdminId;
    final identity = Row(
      children: [
        UserAvatar(
          avatarUrl: u.avatarUrl,
          initials: u.effectiveName
              .substring(0, 1)
              .toUpperCase(),
          size: 40,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment:
                CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                crossAxisAlignment:
                    WrapCrossAlignment.center,
                children: [
                  Text(
                    u.effectiveName,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  if (isSelf)
                    Text(
                      '(Vous)',
                      style: TextStyle(
                        color: colors.gold,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
              Text(
                '${u.email} • Watchlist: ${u.watchlistCount} • Inscrit: ${_formatDate(u.createdAt)}',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _roleChip(colors, u.role, u.isActive),
        OutlinedButton(
          onPressed: isSelf ? null : () => _toggleUserStatus(u),
          child: Text(u.isActive ? 'Désactiver' : 'Réactiver'),
        ),
        OutlinedButton(
          onPressed: isSelf ? null : () => _toggleUserRole(u),
          child: Text(u.isAdmin ? 'Rétrograder USER' : 'Promouvoir ADMIN'),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Sur écran étroit, les actions passent sous l'identité.
          if (constraints.maxWidth < 720) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [identity, const SizedBox(height: 10), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: identity),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _roleChip(CineBookColors colors, String role, bool isActive) {
    final isAdmin = role.toUpperCase() == 'ADMIN';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: isAdmin
                ? colors.gold.withValues(alpha: 0.16)
                : colors.surfaceElevated,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: isAdmin ? colors.gold : colors.border),
          ),
          child: Text(
            role,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: isAdmin ? colors.gold : colors.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: isActive
                ? colors.emerald.withValues(alpha: 0.14)
                : colors.ruby.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: isActive ? colors.emerald : colors.ruby),
          ),
          child: Text(
            isActive ? 'Actif' : 'Désactivé',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: isActive ? colors.emerald : colors.ruby,
            ),
          ),
        ),
      ],
    );
  }
}

class _DisposeWithDialog extends StatefulWidget {
  const _DisposeWithDialog({required this.controllers, required this.child});

  final List<TextEditingController> controllers;
  final Widget child;

  @override
  State<_DisposeWithDialog> createState() => _DisposeWithDialogState();
}

class _DisposeWithDialogState extends State<_DisposeWithDialog> {
  @override
  void dispose() {
    for (final controller in widget.controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
