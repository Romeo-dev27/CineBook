import 'package:flutter/material.dart';
import '../models/cinema_profile.dart';
import '../models/movie.dart';
import '../models/recommendation.dart';
import '../models/user.dart';
import '../services/api_exception.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/load_error_notice.dart';
import '../widgets/user_avatar.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/cinema_profile_view.dart';
import '../widgets/section_card.dart';
import '../widgets/watch_status_button.dart';
import '../widgets/watchlist_sections.dart';

part 'profile/profile_data.dart';
part 'profile/profile_cinema_tab.dart';
part 'profile/profile_actions.dart';
part 'profile/profile_preferences_tab.dart';
part 'profile/profile_watchlist_tab.dart';
part 'profile/profile_history_tab.dart';
part 'profile/profile_settings_tab.dart';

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
  /// setState accessible aux extensions des fichiers `part`.
  void _update(VoidCallback change) => setState(change);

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

  CinemaProfile? _cinemaProfile;
  String? _cinemaError;
  bool _isRetryingCinema = false;
  List<ViewingHistoryItem> _history = [];
  String? _profileError;
  String? _historyError;
  bool _isRetryingHistory = false;
  final Set<int> _removingMovieIds = {};
  final Set<int> _changingMovieIds = {};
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

  Widget _buildTabs(CineBookColors colors, User user) {
    final tabs = TabBarView(
      children: [
        _buildProfileAndPreferencesTab(colors, user),
        _buildCinemaTab(colors),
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

    final scrollableTabs = MediaQuery.sizeOf(context).width < 700;

    return DefaultTabController(
      length: 5,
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
            isScrollable: scrollableTabs,
            // Material 3 décale par défaut une barre défilante de 52 px au départ.
            tabAlignment: scrollableTabs
                ? TabAlignment.start
                : TabAlignment.fill,
            indicatorColor: colors.accent,
            labelColor: colors.accent,
            unselectedLabelColor: colors.textSecondary,
            tabs: const [
              Tab(
                icon: Icon(Icons.person_outline, size: 18),
                text: 'Profil & Goûts',
              ),
              Tab(
                icon: Icon(Icons.theaters_outlined, size: 18),
                text: 'Mon cinéma',
              ),
              Tab(
                icon: Icon(Icons.bookmarks_outlined, size: 18),
                text: 'Watchlist',
              ),
              Tab(icon: Icon(Icons.history, size: 18), text: 'Récemment vus'),
              Tab(
                icon: Icon(Icons.settings_outlined, size: 18),
                text: 'Paramètres',
              ),
            ],
          ),
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _buildTabs(colors, user),
      ),
    );
  }
}
