part of '../user_profile_screen.dart';

extension _ProfileCinemaTab on _UserProfileScreenState {
  Future<void> _loadCinemaProfile() async {
    try {
      _cinemaProfile = await widget.authService.fetchCinemaProfile();
      _cinemaError = null;
    } catch (e) {
      _cinemaProfile =
          null; // jamais de chiffres périmés présentés comme à jour
      _cinemaError = ApiException.from(e).message;
    }
  }

  Future<void> _retryCinemaProfile() async {
    if (_isRetryingCinema) return;
    _update(() => _isRetryingCinema = true);
    await _loadCinemaProfile();
    if (mounted) _update(() => _isRetryingCinema = false);
  }

  Widget _buildCinemaTab(CineBookColors colors) {
    final profile = _cinemaProfile;
    final Widget content;
    if (_cinemaError != null && profile == null) {
      content = Center(
        child: LoadErrorNotice(
          message: 'Profil cinématographique non chargé. $_cinemaError',
          onRetry: _isRetryingCinema ? null : _retryCinemaProfile,
        ),
      );
    } else if (profile == null) {
      content = const Center(child: CircularProgressIndicator());
    } else {
      content = CinemaProfileView(
        profile: profile,
        onOpenDetails: widget.onOpenDetails,
        onOpenWatchlist: () => DefaultTabController.of(context).animateTo(2),
        onOpenHistory: () => DefaultTabController.of(context).animateTo(3),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: content,
        ),
      ),
    );
  }
}
