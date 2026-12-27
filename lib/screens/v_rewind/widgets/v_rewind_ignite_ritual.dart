import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../../../config/app_colors.dart';
import '../../../services/sound_service.dart';
import '../../../widgets/v_flame_icon.dart';

/// Finale の称号カード開封直前に体験する「HOLD TO IGNITE（長押し点火儀式）」
///
/// 炎エンブレムを約1.15秒長押しすると、外周リングが黄金に満ち、
/// 触覚の鼓動と fire_tap.wav のピッチ上昇サウンドが高まり、
/// 100%到達時に黄金フラッシュ＋タスク完了音とともに称号カードが解放されます。
class VRewindIgniteRitual extends StatefulWidget {
  final int year;
  final VoidCallback onIgnited;

  const VRewindIgniteRitual({
    super.key,
    required this.year,
    required this.onIgnited,
  });

  @override
  State<VRewindIgniteRitual> createState() => _VRewindIgniteRitualState();
}

class _VRewindIgniteRitualState extends State<VRewindIgniteRitual>
    with TickerProviderStateMixin {
  static const Color _cinemaWhite = Color(0xFFFFFFFF);
  static const Color _cinemaSubtle = Color(0xFFA6A6A6);

  late final AnimationController _chargeController;
  late final AnimationController _idlePulseController;
  bool _isHolding = false;
  bool _hasCompleted = false;
  int _lastMilestoneStep = 0;

  // 20%, 40%, 60%, 75%, 88% で段階的に鼓動＆ピッチ上昇音を鳴らす
  static const List<double> _milestones = [0.2, 0.4, 0.6, 0.75, 0.88];

  @override
  void initState() {
    super.initState();
    _chargeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    )
      ..addListener(_onChargeTick)
      ..addStatusListener(_onChargeStatus);

    _idlePulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);
  }

  void _onChargeTick() {
    if (!_isHolding || _hasCompleted) return;
    final v = _chargeController.value;
    while (_lastMilestoneStep < _milestones.length &&
        v >= _milestones[_lastMilestoneStep]) {
      final stepIdx = _lastMilestoneStep;
      _lastMilestoneStep++;
      HapticFeedback.selectionClick();
      if (!SoundService.instance.isBgmMuted) {
        final rate = 0.92 + stepIdx * 0.16;
        SoundService.instance.playFireTapSound(playbackRate: rate);
      }
    }
  }

  void _onChargeStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_hasCompleted) {
      _hasCompleted = true;
      HapticFeedback.heavyImpact();
      if (!SoundService.instance.isBgmMuted) {
        SoundService.instance.playTaskCompleteSound();
      }
      widget.onIgnited();
    }
  }

  void _startHold() {
    if (_hasCompleted) return;
    setState(() => _isHolding = true);
    HapticFeedback.lightImpact();
    _chargeController.forward();
  }

  void _cancelHold() {
    if (_hasCompleted) return;
    setState(() => _isHolding = false);
    _lastMilestoneStep = 0;
    _chargeController.animateBack(
      0.0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOut,
    );
  }

  void _skipDirectly() {
    if (_hasCompleted) return;
    _hasCompleted = true;
    HapticFeedback.mediumImpact();
    widget.onIgnited();
  }

  @override
  void dispose() {
    _chargeController.dispose();
    _idlePulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 86, 28, 28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Spacer(),
          Text(
            'FINAL CHAPTER',
            style: GoogleFonts.orbitron(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: AppColors.accentGold,
              letterSpacing: 2.6,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.vRewindIgniteTitle(widget.year),
            textAlign: TextAlign.center,
            style: GoogleFonts.notoSansJp(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: _cinemaWhite,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _isHolding ? l10n.vRewindIgniteCharging : l10n.vRewindIgniteSubtitle,
            textAlign: TextAlign.center,
            style: GoogleFonts.notoSansJp(
              fontSize: 13,
              color: _isHolding ? AppColors.accentGold : _cinemaSubtle,
              fontWeight: _isHolding ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(height: 40),

          // 長押しターゲット（親のストーリーGestureDetectorに奪われないようListener+GestureDetectorで捕捉）
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => _startHold(),
            onTapUp: (_) => _cancelHold(),
            onTapCancel: _cancelHold,
            child: AnimatedBuilder(
              animation: Listenable.merge([
                _chargeController,
                _idlePulseController,
              ]),
              builder: (context, _) {
                final charge = _chargeController.value;
                final pulse = Curves.easeInOut.transform(_idlePulseController.value);
                final scale = 1.0 + charge * 0.14 + (_isHolding ? 0.0 : pulse * 0.04);

                return Transform.scale(
                  scale: scale,
                  child: SizedBox(
                    width: 190,
                    height: 190,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // 膨らむゴールドオーラ
                        Container(
                          width: 150 + charge * 36,
                          height: 150 + charge * 36,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.accentGold.withValues(
                                  alpha: 0.18 + charge * 0.48 + pulse * 0.08,
                                ),
                                blurRadius: 34 + charge * 36,
                                spreadRadius: 2 + charge * 12,
                              ),
                            ],
                          ),
                        ),
                        // 外周チャージリング
                        CustomPaint(
                          size: const Size(184, 184),
                          painter: _IgniteRingPainter(
                            progress: charge,
                            idlePulse: pulse,
                          ),
                        ),
                        // 中央炎メダル
                        Container(
                          width: 124,
                          height: 124,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                AppColors.accentGold.withValues(
                                  alpha: 0.25 + charge * 0.45,
                                ),
                                const Color(0xFF1A150A),
                              ],
                            ),
                            border: Border.all(
                              color: AppColors.accentGold.withValues(
                                alpha: 0.65 + charge * 0.35,
                              ),
                              width: 1.8,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              VFlameIcon(
                                size: 46 + charge * 10,
                                glowRadius: 16 + charge * 18,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                charge > 0.02
                                    ? '${(charge * 100).round()}%'
                                    : 'HOLD',
                                style: GoogleFonts.orbitron(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.accentGold,
                                  letterSpacing: 1.8,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          const Spacer(),

          // アクセシビリティ＆素早く見たい人向けのスキップ導線
          TextButton(
            onPressed: _skipDirectly,
            child: Text(
              l10n.vRewindIgniteSkip,
              style: GoogleFonts.notoSansJp(
                fontSize: 12.5,
                color: _cinemaSubtle,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IgniteRingPainter extends CustomPainter {
  final double progress;
  final double idlePulse;

  _IgniteRingPainter({
    required this.progress,
    required this.idlePulse,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 6;

    // ベースリング
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..color = AppColors.accentGold.withValues(alpha: 0.16 + idlePulse * 0.08),
    );

    if (progress <= 0.001) return;

    // 進行アーク（12時方向から時計回り）
    final sweep = progress * 2 * math.pi;
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: 3 * math.pi / 2,
        colors: [
          AppColors.accentGold,
          AppColors.accentGoldLight,
          const Color(0xFFFFF4C2),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweep,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _IgniteRingPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.idlePulse != idlePulse;
  }
}
