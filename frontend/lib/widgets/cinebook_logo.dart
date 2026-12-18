import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class CineBookLogo extends StatelessWidget {
  final bool compact;
  final bool showTagline;
  final VoidCallback? onTap;

  const CineBookLogo({
    super.key,
    this.compact = false,
    this.showTagline = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.cineColors;
    final wordmark = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        'CINEBOOK',
        style: TextStyle(
          fontFamily: AppTheme.bodyFont,
          color: colors.textPrimary,
          fontSize: compact ? 17 : 21,
          fontWeight: FontWeight.w800,
          letterSpacing: compact ? 1.1 : 1.5,
          height: 1,
        ),
      ),
    );

    Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: Size.square(compact ? 30 : 34),
          painter: const _AperturePainter(),
        ),
        SizedBox(width: compact ? 8 : 10),
        _wordmark(colors, wordmark),
      ],
    );

    if (onTap != null) {
      content = InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: content,
        ),
      );
    }

    return Semantics(
      label: 'CineBook — Accueil',
      button: onTap != null,
      image: true,
      child: FittedBox(fit: BoxFit.scaleDown, child: content),
    );
  }

  Widget _wordmark(CineBookColors colors, Widget wordmark) {
    return Flexible(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          wordmark,
          if (showTagline && !compact) ...[
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'LE CINÉMA, PAR ATMOSPHÈRE',
                style: TextStyle(
                  fontFamily: AppTheme.bodyFont,
                  color: colors.textMuted,
                  fontSize: 8,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.6,
                  height: 1,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Diaphragme de caméra à 6 lames (finition dorée), dessiné en code :
/// aucun fichier image à charger. Même géométrie que branding/svg/logo-mark.svg.
class _AperturePainter extends CustomPainter {
  const _AperturePainter();

  static const _openRatio = 0.36; // rayon de l'ouverture / rayon du disque
  static const _bladeGap = 0.05; // épaisseur du trait entre les lames

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.width / 2;
    final center = Offset(radius, radius);
    final rect = Rect.fromCircle(center: center, radius: radius);
    // saveLayer + BlendMode.clear : les fentes sont vraiment transparentes,
    // donc le logo fonctionne aussi sur fond clair.
    canvas.saveLayer(rect, Paint());
    canvas.clipPath(Path()..addOval(rect));
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF6E3B4), Color(0xFFD8B36D), Color(0xFF9C7430)],
          stops: [0, 0.45, 1],
        ).createShader(rect),
    );
    final cut = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * _bladeGap * 2;
    final r = radius * _openRatio;
    final v = List.generate(6, (i) {
      final a = math.pi / 3 * i - math.pi / 2;
      return center + Offset(math.cos(a), math.sin(a)) * r;
    });
    for (var i = 0; i < 6; i++) {
      final from = v[(i + 5) % 6];
      final dir = (v[i] - from) / (v[i] - from).distance;
      canvas.drawLine(from, from + dir * radius * 2.6, cut);
    }
    canvas.drawPath(
      Path()..addPolygon(v, true),
      Paint()..blendMode = BlendMode.clear,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
