import 'dart:async';
import 'package:flutter/material.dart';
import '../models/movie.dart';
import '../models/recommendation.dart';
import '../services/api_exception.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/backend_wake_up.dart';
import '../theme/app_theme.dart';
import '../widgets/movie_search_bar.dart';
import '../widgets/poster_pick_tile.dart';
import '../widgets/reference_card.dart';
import '../widgets/tmdb_attribution.dart';
import '../widgets/weight_sliders.dart';
import '../widgets/recommendation_card.dart';
import '../widgets/recommendation_grid.dart';
import '../widgets/auth_dialog.dart';
import '../widgets/watchlist_drawer.dart';
import '../widgets/cinematic_backdrop.dart';
import '../widgets/cinebook_logo.dart';
import '../services/theme_controller.dart';
import '../services/watch_country.dart';
import '../widgets/watch_country_selector.dart';
import 'movie_library_screen.dart';
import 'movie_detail_screen.dart';
import 'watchlist_suggestions_screen.dart';
import 'user_profile_screen.dart';
import 'admin_dashboard_screen.dart';
import '../widgets/user_avatar.dart';

part 'home/home_loading.dart';
part 'home/home_navigation.dart';
part 'home/home_actions.dart';
part 'home/home_app_bar.dart';
part 'home/home_hero.dart';
part 'home/home_controls.dart';
part 'home/home_mix.dart';
part 'home/home_results.dart';
part 'home/home_filters.dart';

// Écran d’accueil. L’état vit ici ; chaque rôle a son fichier dans home/.
class HomeScreen extends StatefulWidget {
  final ThemeController themeController;

  /// Pays des disponibilités de streaming (absent : Algérie, valeur par défaut).
  final WatchCountryController? watchCountryController;

  const HomeScreen({
    super.key,
    required this.themeController,
    this.watchCountryController,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

enum _ServerNotice { none, waking, unavailable }

class _HomeScreenState extends State<HomeScreen> {
  /// setState accessible aux extensions des fichiers `part`.
  void _update(VoidCallback change) => setState(change);

  CineBookColors get _colors => context.cineColors;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late final ApiService _apiService = ApiService(
    watchCountry: () =>
        widget.watchCountryController?.country ?? WatchCountry.defaultCode,
  );
  String? _watchCountryShown;
  final AuthService _authService = AuthService();
  final ScrollController _pageController = ScrollController();
  final GlobalKey _resultsKey = GlobalKey();
  int _recommendationRequest = 0;
  int _browseRequest = 0;
  bool _settingsChanged = false;
  List<String> _genres = [];
  String? _selectedGenre;
  String? _browseError;
  int? _catalogueCount;
  bool _inlineSearchOpen = false;

  /// Non nul tant que le démarrage de l'accueil est en cours.
  BackendWakeUp? _wakeUp;
  Timer? _slowStartTimer;
  _ServerNotice _serverNotice = _ServerNotice.none;

  final List<MovieBrief> _selectedSeeds = [];
  static const String _zeroWeightsMessage =
      'Active au moins un critère de pondération pour obtenir des recommandations.';
  RecommendationWeights _weights = RecommendationWeights.equilibre;
  double _discoverySlider = 0.3;
  int _topN = 5;
  String _selectedProvider = 'Tous';
  static const List<String> _providerOptions = [
    'Tous',
    'Netflix',
    'Amazon Prime Video',
    'Apple TV',
  ];

  bool _isLoading = false;
  RecommendResponse? _response;
  String? _errorMessage;

  List<MovieBrief> _quickPicks = [];
  bool _isLoadingQuickPicks = true;

  @override
  void initState() {
    super.initState();
    _authService.addListener(_onAuthChanged);
    _startHome();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Les badges se redessinent seuls ; seul le filtre « plateforme » dépend du pays côté serveur :
    // si un filtre est actif, les recommandations sont recalculées pour le nouveau pays.
    final country = WatchCountryScope.of(context);
    if (_watchCountryShown != null &&
        _watchCountryShown != country &&
        _selectedProvider != 'Tous' &&
        _selectedSeeds.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fetchRecommendations();
      });
    }
    _watchCountryShown = country;
  }

  @override
  void dispose() {
    _slowStartTimer?.cancel();
    _wakeUp?.cancel();
    _authService.removeListener(_onAuthChanged);
    _authService.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    setState(() {});
    final notice = _authService.takeNotice();
    if (notice == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(notice), backgroundColor: _colors.ruby),
      );
  }

  bool get _hasActiveWeight =>
      _weights.atmosphere +
          _weights.visual +
          _weights.genre +
          _weights.era +
          _weights.pacing >
      0;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 960;
    final isCompact = screenWidth < 600;

    return Scaffold(
      key: _scaffoldKey,
      endDrawer: WatchlistDrawer(
        authService: _authService,
        onSelectMovie: (movie) {
          _addSeedFromDrawer(movie);
          _fetchRecommendations();
        },
        onOpenDetails: _openMovieDetails,
        onOpenSuggestions: _openWatchlistSuggestions,
        onOpenProfile: _openUserProfile,
        onOpenAdmin: _authService.isAdmin ? _openAdminDashboard : null,
      ),
      appBar: _appBar(isDesktop, isCompact),
      bottomNavigationBar: isDesktop ? null : _bottomNav(),
      body: CinematicBackdrop(
        child: SafeArea(
          child: Column(
            children: [
              _buildServerNotice(),
              Expanded(
                child: isDesktop ? _buildDesktopLayout() : _buildMobileLayout(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Ordinateur : l'en-tête et le rail d'affiches défilent avec la page.
  /// En dessous, la sélection (gauche) et les résultats (droite) occupent
  /// exactement la hauteur de l'écran et défilent chacune de leur côté :
  /// on affine son mix sans perdre de vue les suggestions.
  Widget _buildDesktopLayout() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final panelHeight = constraints.maxHeight < 480
            ? 480.0
            : constraints.maxHeight;
        return SingleChildScrollView(
          controller: _pageController,
          child: Column(
            children: [
              _buildHero(isDesktop: true),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
                child: _buildPickerSection(),
              ),
              SizedBox(
                height: panelHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 440,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
                        child: _buildSelectionSection(),
                      ),
                    ),
                    Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: _colors.border.withValues(alpha: 0.6),
                            ),
                          ),
                        ),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(32, 4, 32, 40),
                          child: _buildResultsSection(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMobileLayout() {
    return CustomScrollView(
      controller: _pageController,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              children: [
                _buildHero(isDesktop: false),
                _buildControlsSection(),
                const SizedBox(height: 24),
                SizedBox(key: _resultsKey, height: 1, width: double.infinity),
              ],
            ),
          ),
        ),
        SliverPersistentHeader(
          // Sur un écran bas (paysage), le filtre épinglé masquerait le
          // contenu : il défile alors avec la page.
          pinned: MediaQuery.sizeOf(context).height >= 500,
          delegate: _StreamingFilterHeaderDelegate(
            height: 112,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: _buildStreamingFilterBar(),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          sliver: SliverList.list(children: _buildResultsChildren()),
        ),
      ],
    );
  }
}

class _StreamingFilterHeaderDelegate extends SliverPersistentHeaderDelegate {
  final double height;
  final Widget child;

  const _StreamingFilterHeaderDelegate({
    required this.height,
    required this.child,
  });

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SizedBox(height: height, child: child),
    );
  }

  @override
  bool shouldRebuild(covariant _StreamingFilterHeaderDelegate oldDelegate) {
    return true;
  }
}
