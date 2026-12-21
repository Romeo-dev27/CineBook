part of '../user_profile_screen.dart';

extension _ProfileActions on _UserProfileScreenState {
  Future<void> _saveProfile() async {
    _update(() => _isSavingProfile = true);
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
      if (mounted) _update(() => _isSavingProfile = false);
    }
  }

  Future<void> _savePreferences() async {
    _update(() => _isSavingPrefs = true);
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
      if (mounted) _update(() => _isSavingPrefs = false);
    }
  }

  Future<void> _loadPreferenceRecommendations() async {
    _update(() => _isLoadingPrefRecs = true);
    try {
      await widget.authService.updatePreferences(
        genres: _selectedGenres.toList(),
        moods: _selectedMoods.toList(),
        atmospheres: _selectedAtmospheres.toList(),
      );
      final recs = await widget.authService.fetchPreferenceRecommendations();
      if (mounted) {
        _update(() {
          _prefRecommendations = recs;
          _hasFetchedPrefRecs = true;
          _isLoadingPrefRecs = false;
        });
      }
    } catch (e) {
      if (mounted) {
        _update(() => _isLoadingPrefRecs = false);
        _showError(e);
      }
    }
  }

  Future<void> _clearHistory() async {
    final confirmed = await showConfirmDialog(
      context,
      title: const Text('Effacer l’historique récent ?'),
      content: const Text(
        'Les fiches récemment consultées seront retirées de votre profil. Votre Watchlist reste intacte.',
      ),
      action: const Text('Effacer'),
    );
    if (!confirmed) return;
    try {
      await widget.authService.clearViewingHistory();
      if (mounted) {
        _update(() => _history = []);
        _loadCinemaInBackground();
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

    _update(() => _isChangingPassword = true);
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
      if (mounted) _update(() => _isChangingPassword = false);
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
}
