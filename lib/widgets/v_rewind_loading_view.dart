import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../config/app_colors.dart';
import 'animated_v_logo.dart';

/// MY V EFFECT（年間振り返り）専用のシネマティック・プレリュード・ローディング画面
///
/// 集計・AI総評の読み込み時間を「映画の幕開け」のような期待感あふれる演出に変えます。
/// - 漆黒空間に舞い上がるゴールドの火の粉パーティクル
/// - 二重回転する極細ゴールドオービットリングと脈動するVロゴ
/// - 段階的に切り替わるライブ進行メッセージとゴールドシマーバー
class VRewindLoadingView extends StatefulWidget {
  final int year;
  final VoidCallback? onClose;

  const VRewindLoadingView({
    super.key,
    required this.year,
    this.onClose,
  });

  @override
  State<VRewindLoadingView> createState() => _VRewindLoadingViewState();
}

class _VRewindLoadingViewState extends State<VRewindLoadingView>
    with TickerProviderStateMixin {
  late final AnimationController _orbitController;
  late final AnimationController _pulseController;
  late final AnimationController _embersController;
  late final AnimationController _shimmerController;

  Timer? _stepTimer;
  int _stepIndex = 0;

  static const Color _cinemaBg = Color(0xFF050505);
  static const Color _cinemaWhite = Color(0xFFFFFFFF);
  static const Color _cinemaMuted = Color(0xFFA8A8A8);

  @override
  void initState() {
    super.initState();
    _orbitController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 7),
    )..repeat();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);

    _embersController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    )..repeat();

    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();

    // 読み込み中の期待感を高めるため、1.35秒ごとにメッセージを切り替え
    _stepTimer = Timer.periodic(const Duration(milliseconds: 1350), (_) {
      if (!mounted) return;
      setState(() {
        _stepIndex = (_stepIndex + 1) % 4;
      });
    });
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _orbitController.dispose();
    _pulseController.dispose();
    _embersController.dispose();
    _shimmerController.dispose();
    super.dispose();
  }

  String _stepMessage(AppLocalizations l10n) {
    switch (_stepIndex) {
      case 0:
        return l10n.vRewindLoadingStep1(widget.year);
      case 1:
        return l10n.vRewindLoadingStep2;
      case 2:
        return l10n.vRewindLoadingStep3;
      case 3:
      default:
        return l10n.vRewindLoadingStep4(widget.year);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Container(
      color: _cinemaBg,
      child: Stack(
        children: [
          // 1. 呼吸するように脈動するゴールド放射状オーラ
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _pulseController,
              builder: (context, _) {
                final t = Curves.easeInOut.transform(_pulseController.value);
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -0.18),
                      radius: 0.82 + 0.16 * t,
                      colors: [
                        AppColors.accentGold.withValues(alpha: 0.17 + 0.08 * t),
                        const Color(0xFF1A1408).withValues(alpha: 0.55),
                        _cinemaBg,
                      ],
                      stops: const [0.0, 0.42, 1.0],
                    ),
                  ),
                );
              },
            ),
          ),

          // 2. 下から舞い上がるゴールドの火の粉パーティクル
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _embersController,
                builder: (context, _) {
                  return CustomPaint(
                    painter: _GoldEmbersPainter(
                      progress: _embersController.value,
                    ),
                  );
                },
              ),
            ),
          ),

          // 3. メイン中央コンテンツ
          SafeArea(
            child: Stack(
              children: [
                if (widget.onClose != null)
                  Positioned(
                    top: 8,
                    right: 14,
                    child: GestureDetector(
                      onTap: widget.onClose,
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close_rounded,
                          color: _cinemaWhite,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 回転する二重ゴールド軌道リング ＋ 中央 V ロゴ
                        SizedBox(
                          width: 196,
                          height: 196,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              AnimatedBuilder(
                                animation: Listenable.merge([
                                  _orbitController,
                                  _pulseController,
                                ]),
                                builder: (context, _) {
                                  return CustomPaint(
                                    size: const Size(196, 196),
                                    painter: _GoldOrbitRingsPainter(
                                      orbitProgress: _orbitController.value,
                                      pulse: _pulseController.value,
                                    ),
                                  );
                                },
                              ),
                              AnimatedBuilder(
                                animation: _pulseController,
                                builder: (context, child) {
                                  final t = Curves.easeInOut
                                      .transform(_pulseController.value);
                                  return Transform.scale(
                                    scale: 0.96 + 0.06 * t,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(24),
                                        boxShadow: [
                                          BoxShadow(
                                            color: AppColors.accentGold
                                                .withValues(alpha: 0.25 + 0.15 * t),
                                            blurRadius: 28 + 10 * t,
                                            spreadRadius: 1,
                                          ),
                                        ],
                                      ),
                                      child: child,
                                    ),
                                  );
                                },
                                child: const AnimatedVLogo(size: 86),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 28),

                        // ラベルピル
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.accentGold.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: AppColors.accentGold.withValues(alpha: 0.45),
                              width: 1,
                            ),
                          ),
                          child: Text(
                            'YEAR IN REVIEW',
                            style: GoogleFonts.orbitron(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AppColors.accentGold,
                              letterSpacing: 2.6,
                            ),
                          ),
                        ),

                        const SizedBox(height: 18),

                        // MY V EFFECT
                        Text(
                          'MY V EFFECT',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.orbitron(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: _cinemaWhite,
                            letterSpacing: 5.0,
                          ),
                        ),

                        const SizedBox(height: 4),

                        // ゴールドグラデーションの年号（2026）
                        ShaderMask(
                          shaderCallback: (bounds) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0xFFFFF3C4),
                              Color(0xFFD4AF37),
                              Color(0xFF9C7A1C),
                            ],
                          ).createShader(bounds),
                          child: Text(
                            '${widget.year}',
                            style: GoogleFonts.orbitron(
                              fontSize: 48,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                              letterSpacing: 6.0,
                              height: 1.1,
                            ),
                          ),
                        ),

                        const SizedBox(height: 40),

                        // 段階的に切り替わるライブ進行メッセージ
                        SizedBox(
                          height: 26,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 420),
                            transitionBuilder: (child, animation) {
                              return FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, 0.25),
                                    end: Offset.zero,
                                  ).animate(
                                    CurvedAnimation(
                                      parent: animation,
                                      curve: Curves.easeOutCubic,
                                    ),
                                  ),
                                  child: child,
                                ),
                              );
                            },
                            child: Text(
                              _stepMessage(l10n),
                              key: ValueKey(_stepIndex),
                              textAlign: TextAlign.center,
                              style: GoogleFonts.notoSansJp(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _cinemaMuted,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 16),

                        // 極細ゴールドシマー・プログレスライン
                        SizedBox(
                          width: 210,
                          height: 3,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: AnimatedBuilder(
                              animation: _shimmerController,
                              builder: (context, _) {
                                return CustomPaint(
                                  painter: _GoldShimmerLinePainter(
                                    progress: _shimmerController.value,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 画面下からゴールドの火の粉がゆらゆら上昇するパーティクル描画
class _GoldEmbersPainter extends CustomPainter {
  final double progress;

  _GoldEmbersPainter({required this.progress});

  static const int _count = 28;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;

    for (int i = 0; i < _count; i++) {
      // 決定論的シードで毎回ちらつかず美しく分布させる
      final seedA = (i * 37 + 13) % 100 / 100.0;
      final seedB = (i * 61 + 29) % 100 / 100.0;
      final speed = 0.65 + (i % 4) * 0.2;

      final yNorm = 1.0 - ((seedB + progress * speed) % 1.0);
      final sway = math.sin((progress * 2 * math.pi) + i * 1.1) * 14.0;
      final x = seedA * size.width + sway;
      final y = yNorm * size.height;

      // 画面の上端・下端では滑らかにフェード
      final edgeFade = math.sin(yNorm * math.pi).clamp(0.0, 1.0);
      final radius = 1.1 + (i % 3) * 0.75;
      final alpha = (0.14 + (i % 4) * 0.09) * edgeFade;

      paint.color = (i % 3 == 0 ? AppColors.accentGoldLight : AppColors.accentGold)
          .withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GoldEmbersPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}

/// Vロゴの周囲を上品に回転する二重のゴールド軌道リング
class _GoldOrbitRingsPainter extends CustomPainter {
  final double orbitProgress;
  final double pulse;

  _GoldOrbitRingsPainter({
    required this.orbitProgress,
    required this.pulse,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = size.width * 0.45;
    final innerR = size.width * 0.35;

    // ベース極細リング
    final basePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = AppColors.accentGold.withValues(alpha: 0.16);
    canvas.drawCircle(center, outerR, basePaint);
    canvas.drawCircle(center, innerR, basePaint);

    // 外側：正回転するゴールドアーク
    final outerAngle = orbitProgress * 2 * math.pi;
    final outerArcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 2,
        colors: [
          Colors.transparent,
          AppColors.accentGold.withValues(alpha: 0.15),
          AppColors.accentGold,
          AppColors.accentGoldLight,
        ],
        stops: const [0.0, 0.55, 0.88, 1.0],
        transform: GradientRotation(outerAngle),
      ).createShader(Rect.fromCircle(center: center, radius: outerR));
    canvas.drawCircle(center, outerR, outerArcPaint);

    // 外側アーク先端の星点（グロードット）
    final dotPos = Offset(
      center.dx + outerR * math.cos(outerAngle),
      center.dy + outerR * math.sin(outerAngle),
    );
    canvas.drawCircle(
      dotPos,
      5.5,
      Paint()
        ..color = AppColors.accentGoldLight.withValues(alpha: 0.35 + 0.2 * pulse)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawCircle(
      dotPos,
      2.3,
      Paint()..color = const Color(0xFFFFF6D1),
    );

    // 内側：逆回転する繊細なハイライトアーク
    final innerAngle = -orbitProgress * 2 * math.pi * 1.4;
    final innerArcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..color = AppColors.accentGold.withValues(alpha: 0.55);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: innerR),
      innerAngle,
      math.pi * 0.55,
      false,
      innerArcPaint,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: innerR),
      innerAngle + math.pi,
      math.pi * 0.35,
      false,
      innerArcPaint..color = AppColors.accentGold.withValues(alpha: 0.28),
    );
  }

  @override
  bool shouldRepaint(covariant _GoldOrbitRingsPainter oldDelegate) {
    return oldDelegate.orbitProgress != orbitProgress || oldDelegate.pulse != pulse;
  }
}

/// 左から右へ光の帯が走り抜ける極細ゴールドシマーライン
class _GoldShimmerLinePainter extends CustomPainter {
  final double progress;

  _GoldShimmerLinePainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    // 暗いトラック
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Colors.white.withValues(alpha: 0.1),
    );

    // 走るゴールド光の帯
    final bandWidth = size.width * 0.45;
    final left = (size.width + bandWidth) * progress - bandWidth;
    final rect = Rect.fromLTWH(left, 0, bandWidth, size.height);
    final paint = Paint()
      ..shader = const LinearGradient(
        colors: [
          Colors.transparent,
          Color(0xFFD4AF37),
          Color(0xFFFFF1B8),
          Color(0xFFD4AF37),
          Colors.transparent,
        ],
      ).createShader(rect);

    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(covariant _GoldShimmerLinePainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
