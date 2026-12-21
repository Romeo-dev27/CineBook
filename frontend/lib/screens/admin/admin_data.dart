part of '../admin_dashboard_screen.dart';

extension _AdminData on _AdminDashboardScreenState {
  Future<void> _loadAll() async {
    await Future.wait([
      _loadOverview(),
      _loadStatistics(),
      _loadMovies(),
      _loadUsers(),
      _loadTags(),
    ]);
  }

  Future<void> _loadTags() async {
    final tags = await widget.apiService.getTags();
    if (mounted) _update(() => _allTags = tags);
  }

  Future<void> _loadOverview() async {
    _update(() {
      _isLoadingOverview = true;
      _overviewError = null;
    });
    try {
      final overview = await _adminService.getOverview();
      if (mounted) {
        _update(() {
          _overview = overview;
          _isLoadingOverview = false;
        });
      }
    } catch (e) {
      if (mounted) {
        _update(() {
          _overviewError = ApiException.from(e).message;
          _isLoadingOverview = false;
        });
      }
    }
  }

  Future<void> _loadMovies() async {
    _update(() => _isLoadingMovies = true);
    try {
      final list = await _adminService.getMovies(
        query: _movieSearchController.text,
      );
      if (mounted) {
        _update(() {
          _movies = list;
          _isLoadingMovies = false;
        });
      }
    } catch (e) {
      if (mounted) {
        _update(() => _isLoadingMovies = false);
        _showError(e);
      }
    }
  }

  Future<void> _loadUsers() async {
    _update(() => _isLoadingUsers = true);
    try {
      final list = await _adminService.getUsers(
        query: _userSearchController.text,
        role: _roleFilter == 'ALL' ? null : _roleFilter,
      );
      if (mounted) {
        _update(() {
          _users = list;
          _isLoadingUsers = false;
        });
      }
    } catch (e) {
      if (mounted) {
        _update(() => _isLoadingUsers = false);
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
}
