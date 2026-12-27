import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../../config/app_colors.dart';

/// MY V EFFECT 本編の全スライド背面に敷く、静かに呼吸するシネマティック環境背景
///
/// RepaintBoundary で描画を分離し、60fps を保ちながら控えめなゴールド火の粉と
/// 脈動スポットライトによって「燃え続ける炎の体温」を演出します。
class VRewindAmbientBackdrop extends StatefulWidget {
  final Color spotlightColor;
  final Alignment spotlightCenter;
  final bool isPaused;

  const VRewindAmbientBackdrop({
    super.key,
    this.spotlightColor = const Color(0xFFD4AF37),
    this.spotlightCenter = const Alignment(0, -0.22),
    this.isPaused = false,
  });

  @override
  State<VRewindAmbientBackdrop> createState() => _VRewindAmbientBackdropState();
}

class _VRewindAmbientBackdropState extends State<VRewindAmbientBackdrop>
    with TickerProviderStateMixin {
  late final AnimationController _embersController;
  late final AnimationController _breathController;

  @override
  void initState() {
    super.initState();
    _embersController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    _breathController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    );
    if (!widget.isPaused) {
      _embersController.repeat();
      _breathController.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant VRewindAmbientBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPaused != widget.isPaused) {
      if (widget.isPaused) {
        _embersController.stop();
        _breathController.stop();
      } else {
        _embersController.repeat();
        _breathController.repeat(reverse: true);
      }
    }
  }

  @override
  void dispose() {
    _embersController.dispose();
    _breathController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 呼吸するゴールド・スポットライト
            AnimatedBuilder(
              animation: _breathController,
              builder: (context, _) {
                final t = Curves.easeInOut.transform(_breathController.value);
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: widget.spotlightCenter,
                      radius: 0.92 + 0.14 * t,
                      colors: [
                        widget.spotlightColor.withValues(alpha: 0.12 + 0.06 * t),
                        widget.spotlightColor.withValues(alpha: 0.03),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                  ),
                );
              },
            ),
            // 上昇する控えめなゴールド火の粉パーティクル
            AnimatedBuilder(
              animation: _embersController,
              builder: (context, _) {
                return CustomPaint(
                  painter: _AmbientEmbersPainter(
                    progress: _embersController.value,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _AmbientEmbersPainter extends CustomPainter {
  final double progress;

  _AmbientEmbersPainter({required this.progress});

  static const int _count = 20;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < _count; i++) {
      final seedX = ((i * 43 + 17) % 100) / 100.0;
      final seedY = ((i * 67 + 23) % 100) / 100.0;
      final speed = 0.5 + (i % 3) * 0.22;

      final yNorm = 1.0 - ((seedY + progress * speed) % 1.0);
      final sway = math.sin(progress * 2 * math.pi + i * 1.3) * 12.0;
      final x = seedX * size.width + sway;
      final y = yNorm * size.height;

      final edgeFade = math.sin(yNorm * math.pi).clamp(0.0, 1.0);
      final radius = 0.9 + (i % 3) * 0.65;
      final alpha = (0.08 + (i % 4) * 0.05) * edgeFade;

      paint.color = (i % 4 == 0 ? AppColors.accentGoldLight : AppColors.accentGold)
          .withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AmbientEmbersPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
