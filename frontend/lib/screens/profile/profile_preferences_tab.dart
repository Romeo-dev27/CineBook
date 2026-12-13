part of '../user_profile_screen.dart';

extension _ProfilePreferencesTab on _UserProfileScreenState {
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
              _identityCard(colors, user),
              const SizedBox(height: 20),

              // Modification des informations personnelles
              _personalInfoCard(colors),
              const SizedBox(height: 20),

              // Préférences cinématographiques
              _preferencesCard(colors),
            ],
          ),
        ),
      ),
    );
  }

  Widget _identityCard(CineBookColors colors, User user) {
    return SectionCard(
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
                style: TextStyle(color: colors.textSecondary, fontSize: 13),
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
    );
  }

  Widget _personalInfoCard(CineBookColors colors) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'INFORMATIONS PERSONNELLES',
            style: sectionLabelStyle(colors.accent),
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
              final selected =
                  _selectedAvatar == preset.key &&
                  _avatarUrlController.text.trim().isEmpty;
              return ChoiceChip(
                avatar: Icon(preset.icon, size: 16),
                label: Text(preset.label),
                selected: selected,
                onSelected: (value) {
                  _update(() {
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
              _isSavingProfile ? 'Enregistrement...' : 'Enregistrer le profil',
            ),
          ),
        ],
      ),
    );
  }

  Widget _preferencesCard(CineBookColors colors) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'PRÉFÉRENCES CINÉMATOGRAPHIQUES',
            style: sectionLabelStyle(colors.accent),
          ),
          const SizedBox(height: 6),
          Text(
            'Sélectionnez vos genres, humeurs et atmosphères favoris pour alimenter les suggestions personnalisées CineBook.',
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 16),
          ..._chipGroup(
            colors,
            'Genres favoris',
            _availableGenres,
            _selectedGenres,
          ),
          const SizedBox(height: 16),
          ..._chipGroup(
            colors,
            'Humeurs (Moods)',
            _UserProfileScreenState._moodOptions,
            _selectedMoods,
          ),
          const SizedBox(height: 16),
          ..._chipGroup(
            colors,
            'Atmosphères cinématographiques',
            _availableTags,
            _selectedAtmospheres,
          ),
          const SizedBox(height: 18),
          _preferenceButtons(),
          if (_hasFetchedPrefRecs) ..._preferenceResults(colors),
        ],
      ),
    );
  }

  Widget _preferenceButtons() {
    return Wrap(
      spacing: 12,
      runSpacing: 10,
      children: [
        ElevatedButton.icon(
          onPressed: _isSavingPrefs ? null : _savePreferences,
          icon: const Icon(Icons.check, size: 18),
          label: Text(
            _isSavingPrefs ? 'Sauvegarde...' : 'Sauvegarder mes préférences',
          ),
        ),
        OutlinedButton.icon(
          onPressed: _isLoadingPrefRecs ? null : _loadPreferenceRecommendations,
          icon: const Icon(Icons.auto_awesome, size: 18),
          label: Text(
            _isLoadingPrefRecs
                ? 'Calcul...'
                : 'Découvrir selon mes préférences',
          ),
        ),
      ],
    );
  }

  List<Widget> _chipGroup(
    CineBookColors colors,
    String label,
    List<String> options,
    Set<String> selected,
  ) {
    return [
      Text(
        label,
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
        children: options.map((option) {
          return FilterChip(
            label: Text(option),
            selected: selected.contains(option),
            onSelected: (value) => _update(
              () => value ? selected.add(option) : selected.remove(option),
            ),
          );
        }).toList(),
      ),
    ];
  }

  List<Widget> _preferenceResults(CineBookColors colors) {
    return [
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
    ];
  }
}
