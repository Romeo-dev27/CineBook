part of '../admin_dashboard_screen.dart';

extension _AdminUsersTab on _AdminDashboardScreenState {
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
                    SliverToBoxAdapter(child: _buildUserFilters()),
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
                        itemBuilder: (context, idx) =>
                            _buildUserTile(colors, _users[idx], currentAdminId),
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
                _update(() => _roleFilter = role);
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
    final identity = _userIdentity(colors, u, isSelf);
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
    return SectionCard(
      padding: const EdgeInsets.all(14),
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

  Widget _userIdentity(CineBookColors colors, AdminUser u, bool isSelf) {
    return Row(
      children: [
        UserAvatar(
          avatarUrl: u.avatarUrl,
          initials: u.effectiveName.substring(0, 1).toUpperCase(),
          size: 40,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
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
                      style: TextStyle(color: colors.gold, fontSize: 11),
                    ),
                ],
              ),
              Text(
                '${u.email} • Watchlist: ${u.watchlistCount} • Inscrit: ${_formatDate(u.createdAt)}',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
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
