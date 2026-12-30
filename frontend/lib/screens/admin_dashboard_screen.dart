import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/admin_statistics.dart';
import '../models/movie.dart';
import '../models/user.dart';
import '../services/admin_service.dart';
import '../services/api_exception.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/load_error_notice.dart';
import '../widgets/user_avatar.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/section_card.dart';
import '../widgets/admin/admin_statistics_view.dart';
import '../widgets/admin/admin_titled_card.dart';
import '../widgets/admin/catalog_import_panel.dart';
import '../widgets/admin/edit_movie_dialog.dart';
import '../widgets/admin/tmdb_import_dialog.dart';

part 'admin/admin_data.dart';
part 'admin/admin_actions.dart';
part 'admin/admin_overview_tab.dart';
part 'admin/admin_statistics_tab.dart';
part 'admin/admin_movies_tab.dart';
part 'admin/admin_users_tab.dart';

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
  /// setState accessible aux extensions des fichiers `part`.
  void _update(VoidCallback change) => setState(change);

  late final AdminService _adminService;

  final TextEditingController _movieSearchController = TextEditingController();
  final TextEditingController _userSearchController = TextEditingController();
  Timer? _movieDebounce;
  Timer? _userDebounce;

  bool _isLoadingOverview = true;
  String? _overviewError;
  AdminOverview? _overview;

  bool _isLoadingStats = true;
  String? _statsError;
  AdminStatistics? _statistics;
  DateTime? _statsLoadedAt;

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

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;

    if (!widget.authService.isAdmin) {
      return _accessDenied(colors);
    }

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              Icon(
                Icons.admin_panel_settings_outlined,
                color: colors.gold,
                size: 22,
              ),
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
              Tab(
                icon: Icon(Icons.dashboard_outlined, size: 18),
                text: 'Vue d’ensemble',
              ),
              Tab(
                icon: Icon(Icons.insights_outlined, size: 18),
                text: 'Statistiques',
              ),
              Tab(
                icon: Icon(Icons.movie_filter_outlined, size: 18),
                text: 'Catalogue & TMDb',
              ),
              Tab(
                icon: Icon(Icons.group_outlined, size: 18),
                text: 'Utilisateurs & Rôles',
              ),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildOverviewTab(colors),
            _buildStatisticsTab(colors),
            _buildMoviesTab(colors),
            _buildUsersTab(colors),
          ],
        ),
      ),
    );
  }

  Widget _accessDenied(CineBookColors colors) {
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
}
