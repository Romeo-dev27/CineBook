import 'package:flutter/material.dart';
import '../models/user.dart';
import '../theme/app_theme.dart';

class AvatarPreset {
  final String key;
  final String label;
  final IconData icon;

  const AvatarPreset(this.key, this.label, this.icon);
}

const List<AvatarPreset> kCinemaAvatarPresets = [
  AvatarPreset('avatar:cinema_1', 'Pellicule', Icons.movie_creation_outlined),
  AvatarPreset('avatar:cinema_2', 'Projecteur', Icons.videocam_outlined),
  AvatarPreset('avatar:cinema_3', 'Réalisateur', Icons.chair_outlined),
  AvatarPreset('avatar:cinema_4', 'Étoile', Icons.auto_awesome_outlined),
  AvatarPreset('avatar:cinema_5', 'Festival', Icons.theaters_outlined),
  AvatarPreset('avatar:cinema_6', 'Palette', Icons.palette_outlined),
];

class UserAvatar extends StatelessWidget {
  final User? user;
  final String? avatarUrl;
  final String? initials;
  final double size;

  const UserAvatar({
    super.key,
    this.user,
    this.avatarUrl,
    this.initials,
    this.size = 34,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final resolvedAvatar = avatarUrl ?? user?.avatarUrl;
    final resolvedInitials = initials ?? user?.initials ?? 'U';
    final isAdmin = user?.isAdmin ?? false;

    final preset = kCinemaAvatarPresets
        .where((p) => p.key == resolvedAvatar)
        .firstOrNull;
    final isNetworkUrl =
        resolvedAvatar != null &&
        (resolvedAvatar.startsWith('http://') ||
            resolvedAvatar.startsWith('https://'));

    Widget inner;
    if (isNetworkUrl) {
      inner = ClipOval(
        child: Image.network(
          resolvedAvatar,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) =>
              _initialsWidget(colors, resolvedInitials),
        ),
      );
    } else if (preset != null) {
      inner = Icon(
        preset.icon,
        size: size * 0.54,
        color: isAdmin ? colors.gold : colors.accent,
      );
    } else {
      inner = _initialsWidget(colors, resolvedInitials);
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surfaceElevated,
        border: Border.all(
          color: isAdmin ? colors.gold : colors.border,
          width: isAdmin ? 1.5 : 1,
        ),
      ),
      alignment: Alignment.center,
      child: inner,
    );
  }

  Widget _initialsWidget(CineBookColors colors, String text) {
    return Text(
      text,
      style: TextStyle(
        fontFamily: AppTheme.bodyFont,
        fontSize: size * 0.38,
        fontWeight: FontWeight.w700,
        color: colors.textPrimary,
      ),
    );
  }
}
