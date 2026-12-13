part of '../home_screen.dart';

extension _HomeFilters on _HomeScreenState {
  Widget _buildStreamingFilterBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: _colors.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: _colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.live_tv_outlined, size: 15, color: _colors.accent),
              const SizedBox(width: 7),
              Text(
                'FILTRER PAR PLATEFORME',
                style: TextStyle(
                  color: _colors.textSecondary,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _HomeScreenState._providerOptions.map((provider) {
                final isSelected = _selectedProvider == provider;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _providerChip(provider, isSelected),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _providerChip(String provider, bool isSelected) {
    return ChoiceChip(
      avatar: _buildChoiceChipAvatar(provider, isSelected),
      label: Text(provider),
      selected: isSelected,
      selectedColor: _getProviderBgColor(provider),
      backgroundColor: _colors.background,
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: BorderSide(
          color: isSelected
              ? _getProviderBorderColor(provider)
              : _colors.border,
        ),
      ),
      labelStyle: TextStyle(
        color: isSelected ? _colors.textPrimary : _colors.textSecondary,
        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
        fontSize: 12,
      ),
      onSelected: (selected) {
        if (selected && _selectedProvider != provider) {
          _update(() {
            _selectedProvider = provider;
          });
          if (_selectedSeeds.isNotEmpty) {
            _fetchRecommendations();
          }
        }
      },
    );
  }

  Widget? _buildChoiceChipAvatar(String provider, bool isSelected) {
    if (provider == 'Tous') {
      return Icon(
        Icons.auto_awesome,
        size: 13,
        color: isSelected ? _colors.gold : _colors.textMuted,
      );
    }
    if (provider == 'Netflix') {
      return Container(
        width: 14,
        height: 14,
        decoration: const BoxDecoration(
          color: Color(0xFFE50914),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: const Text(
          'N',
          style: TextStyle(
            color: Colors.white,
            fontSize: 8.5,
            fontWeight: FontWeight.w900,
          ),
        ),
      );
    }
    if (provider == 'Amazon Prime Video') {
      return Container(
        width: 14,
        height: 14,
        decoration: const BoxDecoration(
          color: Color(0xFF00A8E1),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: const Icon(Icons.play_arrow, color: Colors.white, size: 10),
      );
    }
    if (provider == 'Apple TV') {
      return Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.3),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: const Icon(Icons.tv, color: Colors.white, size: 10),
      );
    }
    return null;
  }

  Color _getProviderBgColor(String provider) {
    if (provider == 'Tous') return _colors.accent.withValues(alpha: 0.12);
    final brandColor = _getProviderBorderColor(provider);
    if (Theme.of(context).brightness == Brightness.light) {
      return brandColor.withValues(alpha: 0.08);
    }
    if (provider == 'Netflix') return const Color(0xFF380606);
    if (provider == 'Amazon Prime Video') return const Color(0xFF042138);
    if (provider == 'Apple TV') return const Color(0xFF2C2C2E);
    return _colors.accent.withValues(alpha: 0.12);
  }

  Color _getProviderBorderColor(String provider) {
    if (provider == 'Netflix') return const Color(0xFFE50914);
    if (provider == 'Amazon Prime Video') return const Color(0xFF00A8E1);
    if (provider == 'Apple TV') return const Color(0xFFA2AAAD);
    return _colors.gold;
  }
}
