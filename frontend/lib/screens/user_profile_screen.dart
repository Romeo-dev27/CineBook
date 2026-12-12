import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../models/recommendation.dart';
import '../models/user.dart';
import '../services/api_exception.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/load_error_notice.dart';
import '../widgets/user_avatar.dart';

class UserProfileScreen extends StatefulWidget {
  final ApiService apiService;
  final AuthService authService;
  final ValueChanged<MovieBrief> onOpenDetails;
  final ValueChanged<MovieBrief> onAddToMix;
  final VoidCallback? onOpenAdmin;

  const UserProfileScreen({
    super.key,
    required this.apiService,
    required this.authService,
    required this.onOpenDetails,
    required this.onAddToMix,
    this.onOpenAdmin,
  });

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen> {
  static const List<String> _moodOptions = [
    'Contemplatif',
    'Adrenaline',
    'Nostalgique',
    'Sombre',
    'Lumineux',
    'Epique',
    'Onirique',
    'Intime',
  ];

  final TextEditingController _displayNameController = TextEditingController();
  final TextEditingController _avatarUrlController = TextEditingController();
  final TextEditingController _currentPwdController = TextEditingController();
  final TextEditingController _newPwdController = TextEditingController();
  final TextEditingController _confirmPwdController = TextEditingController();

  bool _isLoading = true;
  bool _isSavingProfile = false;
  bool _isSavingPrefs = false;
  bool _isLoadingPrefRecs = false;
  bool _isChangingPassword = false;

  String? _selectedAvatar;
  List<String> _availableGenres = [];
  List<String> _availableTags = [];
  Set<String> _selectedGenres = {};
  Set<String> _selectedMoods = {};
  Set<String> _selectedAtmospheres = {};

  List<ViewingHistoryItem> _history = [];
  String? _profileError;
  String? _historyError;
  bool _isRetryingHistory = false;
  final Set<int> _removingMovieIds = {};
  List<RecommendationItem> _prefRecommendations = [];
  bool _hasFetchedPrefRecs = false;

  @override
  void initState() {
    super.initState();
    _syncFromUser(widget.authService.currentUser);
    _loadData();
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    _avatarUrlController.dispose();
    _currentPwdController.dispose();
    _newPwdController.dispose();
    _confirmPwdController.dispose();
    super.dispose();
  }

  void _syncFromUser(User? user) {
    if (user == null) return;
    _displayNameController.text = user.displayName ?? '';
    _selectedAvatar = user.avatarUrl;
    if (user.avatarUrl != null &&
        (user.avatarUrl!.startsWith('http://') ||
            user.avatarUrl!.startsWith('https://'))) {
      _avatarUrlController.text = user.avatarUrl!;
    } else {
      _avatarUrlController.clear();
    }
    _selectedGenres = user.preferredGenres.toSet();
    _selectedMoods = user.preferredMoods.toSet();
    _selectedAtmospheres = user.preferredAtmospheres.toSet();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _profileError = null;
    });
    // Chaque chargement est indépendant : un échec n'efface pas les autres.
    await Future.wait([
      _loadProfile(),
      _loadHistory(),
      widget.apiService.getGenres().then((genres) => _availableGenres = genres),
      widget.apiService.getTags().then((tags) => _availableTags = tags),
    ]);
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _loadProfile() async {
    try {
      final user = await widget.authService.fetchProfile();
      if (mounted) _syncFromUser(user);
    } catch (e) {
      _profileError = ApiException.from(e).message;
    }
  }

  Future<void> _loadHistory() async {
    try {
      _history = await widget.authService.fetchViewingHistory();
      _historyError = null;
    } catch (e) {
      _historyError = ApiException.from(e).message;
    }
  }

  Future<void> _retryHistory() async {
    if (_isRetryingHistory) return;
    setState(() => _isRetryingHistory = true);
    await _loadHistory();
    if (mounted) setState(() => _isRetryingHistory = false);
  }

  Future<void> _removeFromWatchlist(WatchlistItem item) async {
    if (_removingMovieIds.contains(item.movieId)) return;
    setState(() => _removingMovieIds.add(item.movieId));
    try {
      await widget.authService.removeFromWatchlist(item.movieId);
      if (mounted) {
        _showMessage('"${item.movie.title}" retiré de votre Watchlist.');
      }
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      _removingMovieIds.remove(item.movieId);
      if (mounted) setState(() {});
    }
  }

  void _showError(Object error) {
    final message = errorMessageFor(error);
    if (message != null) _showMessage(message, isError: true);
  }

  void _showMessage(String message, {bool isError = false}) {
    final colors = context.cineColors;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? colors.ruby : colors.surfaceElevated,
      ),
    );
  }

  Future<void> _saveProfile() async {
    setState(() => _isSavingProfile = true);
    try {
      final urlText = _avatarUrlController.text.trim();
      final avatar = urlText.isNotEmpty ? urlText : _selectedAvatar;
      final updated = await widget.authService.updateProfile(
        displayName: _displayNameController.text.trim(),
        avatarUrl: avatar,
      );
      _syncFromUser(updated);
      if (mounted) _showMessage('Profil mis à jour.');
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    } finally {
      if (mounted) setState(() => _isSavingProfile = false);
    }
  }

  Future<void> _savePreferences() async {
    setState(() => _isSavingPrefs = true);
    try {
      await widget.authService.updatePreferences(
        genres: _selectedGenres.toList(),
        moods: _selectedMoods.toList(),
        atmospheres: _selectedAtmospheres.toList(),
      );
      if (mounted) _showMessage('Préférences cinématographiques enregistrées.');
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    } finally {
      if (mounted) setState(() => _isSavingPrefs = false);
    }
  }

  Future<void> _loadPreferenceRecommendations() async {
    setState(() => _isLoadingPrefRecs = true);
    try {
      await widget.authService.updatePreferences(
        genres: _selectedGenres.toList(),
        moods: _selectedMoods.toList(),
        atmospheres: _selectedAtmospheres.toList(),
      );
      final recs = await widget.authService.fetchPreferenceRecommendations();
      if (mounted) {
        setState(() {
          _prefRecommendations = recs;
          _hasFetchedPrefRecs = true;
          _isLoadingPrefRecs = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingPrefRecs = false);
        _showError(e);
      }
    }
  }

  Future<void> _clearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Effacer l’historique récent ?'),
        content: const Text(
          'Les fiches récemment consultées seront retirées de votre profil. Votre Watchlist reste intacte.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Effacer'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.authService.clearViewingHistory();
      if (mounted) {
        setState(() => _history = []);
        _showMessage('Historique de consultation effacé.');
      }
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    }
  }

  Future<void> _changePassword() async {
    final current = _currentPwdController.text;
    final next = _newPwdController.text;
    final confirm = _confirmPwdController.text;
    if (current.isEmpty || next.isEmpty) {
      _showMessage('Veuillez remplir tous les champs.', isError: true);
      return;
    }
    if (next.length < 8) {
      _showMessage(
        'Le nouveau mot de passe doit comporter au moins 8 caractères.',
        isError: true,
      );
      return;
    }
    if (next != confirm) {
      _showMessage('Les mots de passe ne correspondent pas.', isError: true);
      return;
    }

    setState(() => _isChangingPassword = true);
    try {
      await widget.authService.changePassword(
        currentPassword: current,
        newPassword: next,
      );
      _currentPwdController.clear();
      _newPwdController.clear();
      _confirmPwdController.clear();
      if (mounted) _showMessage('Mot de passe modifié avec succès.');
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    } finally {
      if (mounted) setState(() => _isChangingPassword = false);
    }
  }

  Future<void> _confirmDeleteAccount() async {
    final pwdController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer définitivement mon compte'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Cette action est irréversible : votre profil, votre Watchlist et votre historique seront supprimés.',
            ),
            const SizedBox(height: 14),
            TextField(
              controller: pwdController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Confirmez avec votre mot de passe',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer mon compte'),
          ),
        ],
      ),
    );

    if (confirmed != true) {
      pwdController.dispose();
      return;
    }
    final pwd = pwdController.text;
    pwdController.dispose();

    try {
      await widget.authService.deleteAccount(pwd);
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    }
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return 'Récemment';
    final local = dt.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  Widget _buildTabs(CineBookColors colors, User user) {
    final tabs = TabBarView(
      children: [
        _buildProfileAndPreferencesTab(colors, user),
        _buildWatchlistTab(colors),
        _buildHistoryTab(colors),
        _buildSettingsTab(colors),
      ],
    );
    final error = _profileError;
    if (error == null) return tabs;

    return Column(
      children: [
        LoadErrorNotice(
          message: 'Profil non actualisé. $error',
          onRetry: _loadData,
          // Sur un écran bas, une seule ligne laisse la place aux onglets.
          compact: MediaQuery.sizeOf(context).height < 500,
        ),
        Expanded(child: tabs),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final user = widget.authService.currentUser;

    if (!widget.authService.isAuthenticated || user == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Profil utilisateur')),
        body: Center(
          child: Text(
            'Connectez-vous pour accéder à votre profil.',
            style: TextStyle(color: colors.textSecondary),
          ),
        ),
      );
    }

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Espace Personnel'),
          actions: [
            if (user.isAdmin && widget.onOpenAdmin != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: TextButton.icon(
                  onPressed: widget.onOpenAdmin,
                  icon: Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 18,
                    color: colors.gold,
                  ),
                  label: Text(
                    'Administration',
                    style: TextStyle(color: colors.gold),
                  ),
                ),
              ),
          ],
          bottom: TabBar(
            isScrollable: MediaQuery.sizeOf(context).width < 700,
            indicatorColor: colors.accent,
            labelColor: colors.accent,
            unselectedLabelColor: colors.textSecondary,
            tabs: const [
              Tab(icon: Icon(Icons.person_outline, size: 18), text: 'Profil & Goûts'),
              Tab(icon: Icon(Icons.bookmarks_outlined, size: 18), text: 'Watchlist'),
              Tab(icon: Icon(Icons.history, size: 18), text: 'Récemment vus'),
              Tab(icon: Icon(Icons.settings_outlined, size: 18), text: 'Paramètres'),
            ],
          ),
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _buildTabs(colors, user),
      ),
    );
  }

  Widget _buildProfileAndPreferencesTab(CineBookColors colors, User user) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Carte d'identité utilisateur
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.border),
                ),
                child: Wrap(
                  spacing: 20,
                  runSpacing: 16,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    UserAvatar(user: user, size: 64),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                user.effectiveDisplayName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: AppTheme.displayFont,
                                  fontSize: 26,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: user.isAdmin
                                    ? colors.gold.withValues(alpha: 0.16)
                                    : colors.surfaceElevated,
                                borderRadius: BorderRadius.circular(3),
                                border: Border.all(
                                  color: user.isAdmin ? colors.gold : colors.border,
                                ),
                              ),
                              child: Text(
                                user.role,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: user.isAdmin
                                      ? colors.gold
                                      : colors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          user.email,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Membre depuis le ${_formatDate(user.createdAt)} • ${widget.authService.watchlist.length} film(s) en Watchlist',
                          style: TextStyle(color: colors.textMuted, fontSize: 11),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Modification des informations personnelles
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'INFORMATIONS PERSONNELLES',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _displayNameController,
                      decoration: const InputDecoration(
                        labelText: 'Nom d’affichage',
                        prefixIcon: Icon(Icons.badge_outlined, size: 18),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Avatar cinéma prédéfini',
                      style: TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: kCinemaAvatarPresets.map((preset) {
                        final selected = _selectedAvatar == preset.key &&
                            _avatarUrlController.text.trim().isEmpty;
                        return ChoiceChip(
                          avatar: Icon(preset.icon, size: 16),
                          label: Text(preset.label),
                          selected: selected,
                          onSelected: (value) {
                            setState(() {
                              _avatarUrlController.clear();
                              _selectedAvatar = value ? preset.key : null;
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _avatarUrlController,
                      decoration: const InputDecoration(
                        labelText: 'Ou URL d’image de profil (optionnel)',
                        hintText: 'https://...',
                        prefixIcon: Icon(Icons.link, size: 18),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: _isSavingProfile ? null : _saveProfile,
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: Text(
                        _isSavingProfile
                            ? 'Enregistrement...'
                            : 'Enregistrer le profil',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Préférences cinématographiques
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'PRÉFÉRENCES CINÉMATOGRAPHIQUES',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Sélectionnez vos genres, humeurs et atmosphères favoris pour alimenter les suggestions personnalisées CineBook.',
                      style: TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Genres favoris',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _availableGenres.map((genre) {
                        final selected = _selectedGenres.contains(genre);
                        return FilterChip(
                          label: Text(genre),
                          selected: selected,
                          onSelected: (val) {
                            setState(() {
                              if (val) {
                                _selectedGenres.add(genre);
                              } else {
                                _selectedGenres.remove(genre);
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Humeurs (Moods)',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _moodOptions.map((mood) {
                        final selected = _selectedMoods.contains(mood);
                        return FilterChip(
                          label: Text(mood),
                          selected: selected,
                          onSelected: (val) {
                            setState(() {
                              if (val) {
                                _selectedMoods.add(mood);
                              } else {
                                _selectedMoods.remove(mood);
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Atmosphères cinématographiques',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _availableTags.map((tag) {
                        final selected = _selectedAtmospheres.contains(tag);
                        return FilterChip(
                          label: Text(tag),
                          selected: selected,
                          onSelected: (val) {
                            setState(() {
                              if (val) {
                                _selectedAtmospheres.add(tag);
                              } else {
                                _selectedAtmospheres.remove(tag);
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        ElevatedButton.icon(
                          onPressed: _isSavingPrefs ? null : _savePreferences,
                          icon: const Icon(Icons.check, size: 18),
                          label: Text(
                            _isSavingPrefs
                                ? 'Sauvegarde...'
                                : 'Sauvegarder mes préférences',
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _isLoadingPrefRecs
                              ? null
                              : _loadPreferenceRecommendations,
                          icon: const Icon(Icons.auto_awesome, size: 18),
                          label: Text(
                            _isLoadingPrefRecs
                                ? 'Calcul...'
                                : 'Découvrir selon mes préférences',
                          ),
                        ),
                      ],
                    ),
                    if (_hasFetchedPrefRecs) ...[
                      const SizedBox(height: 18),
                      Divider(color: colors.border),
                      const SizedBox(height: 12),
                      Text(
                        'Recommandations selon vos goûts',
                        style: TextStyle(
                          fontFamily: AppTheme.displayFont,
                          fontSize: 20,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_prefRecommendations.isEmpty)
                        Text(
                          'Aucune correspondance trouvée : sélectionnez au moins un genre ou une atmosphère.',
                          style: TextStyle(color: colors.textMuted, fontSize: 12),
                        )
                      else
                        Column(
                          children: _prefRecommendations
                              .map(
                                (rec) => _buildMiniMovieTile(
                                  colors: colors,
                                  movie: rec.toMovieBrief(),
                                  subtitle:
                                      '${(rec.score * 100).round()}% • ${rec.explanation}',
                                ),
                              )
                              .toList(),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWatchlistTab(CineBookColors colors) {
    return ListenableBuilder(
      listenable: widget.authService,
      builder: (context, _) {
        final items = widget.authService.watchlist;
        if (widget.authService.watchlistLoadFailed) {
          return Center(
            child: SingleChildScrollView(
              child: LoadErrorNotice(
                message: 'Votre Watchlist n’a pas pu être chargée.',
                onRetry: widget.authService.retryWatchlist,
              ),
            ),
          );
        }
        if (widget.authService.isRefreshingWatchlist) {
          return const Center(child: CircularProgressIndicator());
        }
        if (items.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Votre Watchlist est vide. Ajoutez des films depuis la découverte ou la bibliothèque.',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.textSecondary),
              ),
            ),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.all(20),
          itemCount: items.length,
          separatorBuilder: (context, index) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final item = items[index];
            final movie = item.movie;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 920),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: colors.border),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final poster = _posterThumb(colors, movie.posterUrl);
                      final details = InkWell(
                        onTap: () => widget.onOpenDetails(movie),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              movie.title,
                              style: TextStyle(
                                fontFamily: AppTheme.displayFont,
                                fontSize: 19,
                                fontWeight: FontWeight.w600,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${movie.year} • ${movie.genres.take(3).join(' · ')} • ★ ${movie.voteAverage.toStringAsFixed(1)}',
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                    );
                      final actions = <Widget>[
                        DropdownButton<String>(
                          value: const ['to_watch', 'watched', 'favorite']
                                  .contains(item.status)
                              ? item.status
                              : 'to_watch',
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(value: 'to_watch', child: Text('À voir')),
                            DropdownMenuItem(value: 'watched', child: Text('Vu')),
                            DropdownMenuItem(value: 'favorite', child: Text('Favori')),
                          ],
                          onChanged: (newStatus) async {
                            if (newStatus == null) return;
                            try {
                              await widget.authService.updateWatchlistStatus(
                                item.movieId,
                                status: newStatus,
                              );
                            } catch (e) {
                              if (mounted) {
                                _showError(e);
                              }
                            }
                          },
                        ),
                        IconButton(
                          tooltip: 'Ouvrir les détails',
                          icon: const Icon(Icons.open_in_new, size: 18),
                          onPressed: () => widget.onOpenDetails(movie),
                        ),
                        IconButton(
                          tooltip: 'Retirer de la Watchlist',
                          icon: Icon(Icons.delete_outline, color: colors.ruby, size: 19),
                          onPressed: _removingMovieIds.contains(item.movieId)
                              ? null
                              : () => _removeFromWatchlist(item),
                        ),
                      ];
                      // Sur écran étroit, les actions passent sous le titre.
                      if (constraints.maxWidth < 560) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                poster,
                                const SizedBox(width: 14),
                                Expanded(child: details),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              alignment: WrapAlignment.end,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: actions,
                            ),
                          ],
                        );
                      }
                      return Row(
                        children: [
                          poster,
                          const SizedBox(width: 14),
                          Expanded(child: details),
                          ...actions,
                        ],
                      );
                    },
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildHistoryTab(CineBookColors colors) {
    // Sur écran étroit, le bouton passe sous le titre.
    final header = LayoutBuilder(
      builder: (context, constraints) {
        final heading = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Fiches récemment consultées',
              style: TextStyle(
                fontFamily: AppTheme.displayFont,
                fontSize: 22,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Historique des fiches de films explorées sur CineBook (distinct des films visionnés).',
              style: TextStyle(color: colors.textMuted, fontSize: 12),
            ),
          ],
        );
        final clearButton = _history.isEmpty
            ? null
            : OutlinedButton.icon(
                onPressed: _clearHistory,
                icon: Icon(Icons.delete_sweep_outlined, color: colors.ruby, size: 18),
                label: Text(
                  'Effacer l’historique',
                  style: TextStyle(color: colors.ruby),
                ),
              );
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              if (clearButton != null) ...[
                const SizedBox(height: 8),
                clearButton,
              ],
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: heading),
            ?clearButton,
          ],
        );
      },
    );

    final Widget? status = _historyError != null
        ? Center(
            child: LoadErrorNotice(
              message: 'Historique non chargé. $_historyError',
              onRetry: _isRetryingHistory ? null : _retryHistory,
            ),
          )
        : _history.isEmpty
        ? Center(
            child: Text(
              'Aucune fiche de film consultée récemment.',
              style: TextStyle(color: colors.textSecondary),
            ),
          )
        : null;

    Widget tile(BuildContext context, int index) {
      final h = _history[index];
      return _buildMiniMovieTile(
        colors: colors,
        movie: h.movie,
        subtitle:
            'Consulté le ${_formatDate(h.viewedAt)} • ${h.movie.genres.take(2).join(' · ')}',
      );
    }

    Widget gap(BuildContext context, int index) => const SizedBox(height: 10);

    // Écran bas (paysage) : l'en-tête défile avec la liste.
    final isShort = MediaQuery.sizeOf(context).height < 500;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 20, vertical: isShort ? 0 : 20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: isShort
              ? CustomScrollView(
                  slivers: [
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                    SliverToBoxAdapter(child: header),
                    const SliverToBoxAdapter(child: SizedBox(height: 16)),
                    if (status != null)
                      SliverToBoxAdapter(child: status)
                    else
                      SliverList.separated(
                        itemCount: _history.length,
                        separatorBuilder: gap,
                        itemBuilder: tile,
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    const SizedBox(height: 16),
                    Expanded(
                      child:
                          status ??
                          ListView.separated(
                            itemCount: _history.length,
                            separatorBuilder: gap,
                            itemBuilder: tile,
                          ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildSettingsTab(CineBookColors colors) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SÉCURITÉ & MOT DE PASSE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _currentPwdController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Mot de passe actuel',
                        prefixIcon: Icon(Icons.lock_outline, size: 18),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _newPwdController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Nouveau mot de passe (6 caractères min.)',
                        prefixIcon: Icon(Icons.lock_reset, size: 18),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _confirmPwdController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Confirmer le nouveau mot de passe',
                        prefixIcon: Icon(Icons.lock_reset, size: 18),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _isChangingPassword ? null : _changePassword,
                      child: Text(
                        _isChangingPassword
                            ? 'Modification...'
                            : 'Mettre à jour le mot de passe',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SESSION & COMPTE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        color: colors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () {
                            widget.authService.logout();
                            Navigator.of(context).popUntil((r) => r.isFirst);
                          },
                          icon: const Icon(Icons.logout, size: 18),
                          label: const Text('Se déconnecter'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _confirmDeleteAccount,
                          icon: Icon(Icons.delete_forever, color: colors.ruby, size: 18),
                          label: Text(
                            'Supprimer mon compte',
                            style: TextStyle(color: colors.ruby),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: colors.ruby),
                          ),
                        ),
                      ],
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

  Widget _buildMiniMovieTile({
    required CineBookColors colors,
    required MovieBrief movie,
    required String subtitle,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          _posterThumb(colors, movie.posterUrl),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              onTap: () => widget.onOpenDetails(movie),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${movie.title} (${movie.year})',
                    style: TextStyle(
                      fontFamily: AppTheme.displayFont,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.textSecondary, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Ajouter au mix',
            icon: Icon(Icons.auto_awesome, color: colors.accent, size: 18),
            onPressed: () => widget.onAddToMix(movie),
          ),
          IconButton(
            tooltip: 'Ouvrir les détails',
            icon: const Icon(Icons.chevron_right),
            onPressed: () => widget.onOpenDetails(movie),
          ),
        ],
      ),
    );
  }

  Widget _posterThumb(CineBookColors colors, String? url) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: url != null
          ? Image.network(
              url,
              width: 44,
              height: 66,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) =>
                  _placeholderPoster(colors),
            )
          : _placeholderPoster(colors),
    );
  }

  Widget _placeholderPoster(CineBookColors colors) {
    return Container(
      width: 44,
      height: 66,
      color: colors.posterPlaceholder,
      child: Icon(Icons.movie_outlined, color: colors.textMuted, size: 20),
    );
  }
}
