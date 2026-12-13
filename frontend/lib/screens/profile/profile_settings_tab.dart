part of '../user_profile_screen.dart';

extension _ProfileSettingsTab on _UserProfileScreenState {
  Widget _buildSettingsTab(CineBookColors colors) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _passwordCard(colors),
              const SizedBox(height: 20),
              _sessionCard(colors),
            ],
          ),
        ),
      ),
    );
  }

  Widget _passwordCard(CineBookColors colors) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SÉCURITÉ & MOT DE PASSE',
            style: sectionLabelStyle(colors.accent),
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
              labelText: 'Nouveau mot de passe (8 caractères min.)',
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
    );
  }

  Widget _sessionCard(CineBookColors colors) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SESSION & COMPTE',
            style: sectionLabelStyle(colors.textSecondary),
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
    );
  }
}
