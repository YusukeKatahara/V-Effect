import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../../../config/app_colors.dart';
import '../../../models/yearly_review.dart';
import '../../../widgets/v_flame_icon.dart';

/// Finale の主役となる「ドラッグ連動3Dチルト＆ゴールド・フォイル反射コレクタブル称号カード」
///
/// - 表面：指でドラッグするとリアルに3D傾きし、角度に合わせて金属ゴールド光沢が表面を滑ります。
/// - 裏面：タップすると180度反転し、Gemini AI パーソナル総評・翌年テーマ・集計基準日を表示します。
/// - 外部センサー権限を使わない Pure Flutter 実装のため、全デバイスで安全・滑らかに動作します。
class VRewindCollectibleCard extends StatefulWidget {
  final YearlyReview review;
  final IconData archetypeIcon;

  const VRewindCollectibleCard({
    super.key,
    required this.review,
    required this.archetypeIcon,
  });

  @override
  State<VRewindCollectibleCard> createState() => _VRewindCollectibleCardState();
}

class _VRewindCollectibleCardState extends State<VRewindCollectibleCard>
    with TickerProviderStateMixin {
  static const Color _cinemaWhite = Color(0xFFFFFFFF);
  static const Color _cinemaSubtle = Color(0xFFA6A6A6);

  // ドラッグ連動の3D傾き（-1.0 .. 1.0）
  Offset _tiltNormalized = Offset.zero;
  // 表・裏の反転状態
  bool _isFlipped = false;

  late final AnimationController _flipController;
  late final AnimationController _shimmerController;
  late final AnimationController _tiltResetController;
  Offset _resetStartOffset = Offset.zero;

  @override
  void initState() {
    super.initState();
    _flipController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3800),
    )..repeat();
    _tiltResetController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    )..addListener(() {
        final t = Curves.easeOutBack.transform(_tiltResetController.value);
        setState(() {
          _tiltNormalized = Offset.lerp(_resetStartOffset, Offset.zero, t)!;
        });
      });
  }

  @override
  void dispose() {
    _flipController.dispose();
    _shimmerController.dispose();
    _tiltResetController.dispose();
    super.dispose();
  }

  void _toggleFlip() {
    HapticFeedback.mediumImpact();
    _isFlipped = !_isFlipped;
    if (_isFlipped) {
      _flipController.forward();
    } else {
      _flipController.reverse();
    }
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (_tiltResetController.isAnimating) {
      _tiltResetController.stop();
    }
    setState(() {
      final dx = (_tiltNormalized.dx + details.delta.dx / 120).clamp(-1.0, 1.0);
      final dy = (_tiltNormalized.dy + details.delta.dy / 120).clamp(-1.0, 1.0);
      _tiltNormalized = Offset(dx, dy);
    });
  }

  void _handlePanEnd(DragEndDetails details) {
    _resetStartOffset = _tiltNormalized;
    _tiltResetController.forward(from: 0.0);
  }

  List<Color> _tierGradientColors(String tier) {
    switch (tier) {
      case 'mythic':
        return const [Color(0xFF33260B), Color(0xFF0E0C08), Color(0xFF281E0A)];
      case 'platinum':
        return const [Color(0xFF23221D), Color(0xFF101010), Color(0xFF241E12)];
      case 'gold':
        return const [Color(0xFF28200D), Color(0xFF12100B), Color(0xFF1F190D)];
      case 'ignited':
      default:
        return const [Color(0xFF1E1E1E), Color(0xFF0F0F0F), Color(0xFF201A0F)];
    }
  }

  Color _tierBorderColor(String tier) {
    switch (tier) {
      case 'mythic':
        return AppColors.accentGoldLight;
      case 'platinum':
        return const Color(0xFFE8D59A);
      case 'gold':
        return AppColors.accentGold;
      case 'ignited':
      default:
        return AppColors.accentGold.withValues(alpha: 0.72);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleFlip,
      onPanUpdate: _handlePanUpdate,
      onPanEnd: _handlePanEnd,
      child: AnimatedBuilder(
        animation: Listenable.merge([_flipController, _shimmerController]),
        builder: (context, _) {
          final flipT = Curves.easeInOutCubic.transform(_flipController.value);
          final flipAngle = flipT * math.pi;
          final showBack = flipAngle > math.pi / 2;

          // ドラッグに応じた X/Y 軸のチルト角度（最大 ±14度）
          final rotY = _tiltNormalized.dx * 0.24;
          final rotX = -_tiltNormalized.dy * 0.22;

          final transform = Matrix4.identity()
            ..setEntry(3, 2, 0.0014)
            ..rotateX(rotX)
            ..rotateY(rotY + flipAngle);

          return Transform(
            alignment: Alignment.center,
            transform: transform,
            child: showBack
                ? Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()..rotateY(math.pi),
                    child: _buildBackFace(l10n),
                  )
                : _buildFrontFace(l10n),
          );
        },
      ),
    );
  }

  /// カード表面：コレクタブル・ゴールドフォイル称号面
  Widget _buildFrontFace(AppLocalizations l10n) {
    final r = widget.review;
    final isJa = Localizations.localeOf(context).languageCode == 'ja';
    final borderColor = _tierBorderColor(r.rarityTier);
    final oneLiner = r.cardOneLinerForLocale(isJa);

    // ドラッグ角度＋ゆっくり自動移動するメタリック光沢バンドの位置計算
    final shimmerPos =
        (_shimmerController.value * 2.4 - 1.2) + _tiltNormalized.dx * 0.85;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _tierGradientColors(r.rarityTier),
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: borderColor,
          width: r.rarityTier == 'mythic' ? 2.2 : 1.7,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.accentGold.withValues(
              alpha: r.rarityTier == 'mythic' ? 0.36 : 0.24,
            ),
            blurRadius: 30,
            offset: Offset(-_tiltNormalized.dx * 8, 10 - _tiltNormalized.dy * 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          children: [
            // ドラッグ連動のゴールド・フォイル鏡面反射オーバーレイ
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment(shimmerPos - 0.5, -1.0 + _tiltNormalized.dy * 0.5),
                      end: Alignment(shimmerPos + 0.5, 1.0 + _tiltNormalized.dy * 0.5),
                      colors: [
                        Colors.transparent,
                        AppColors.accentGoldLight.withValues(alpha: 0.06),
                        const Color(0xFFFFF7D1).withValues(alpha: 0.16),
                        AppColors.accentGold.withValues(alpha: 0.05),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.35, 0.5, 0.65, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 上部シリアル＆レアリティ等級リボン
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const VFlameIcon(size: 16, isGlowing: false),
                          const SizedBox(width: 5),
                          Text(
                            'MY V EFFECT ${r.year}',
                            style: GoogleFonts.orbitron(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.accentGold,
                              letterSpacing: 1.4,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: borderColor.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: borderColor.withValues(alpha: 0.75),
                            width: 1,
                          ),
                        ),
                        child: Text(
                          r.rarityDisplayLabel,
                          style: GoogleFonts.orbitron(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            color: borderColor,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 18),

                  // 称号エンブレム
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.accentGold.withValues(alpha: 0.12),
                      border: Border.all(
                        color: borderColor.withValues(alpha: 0.75),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.accentGold.withValues(alpha: 0.25),
                          blurRadius: 18,
                        ),
                      ],
                    ),
                    child: Icon(
                      widget.archetypeIcon,
                      color: borderColor,
                      size: 34,
                    ),
                  ),

                  const SizedBox(height: 14),

                  // ゴールドグラデーション称号名
                  ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFFFFF4C4),
                        Color(0xFFD4AF37),
                        Color(0xFFB58E24),
                      ],
                    ).createShader(bounds),
                    child: Text(
                      r.archetype.titleEn,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.orbitron(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: 1.8,
                      ),
                    ),
                  ),

                  if (isJa) ...[
                    const SizedBox(height: 4),
                    Text(
                      r.archetype.titleJa,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.notoSansJp(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _cinemaWhite,
                      ),
                    ),
                  ],

                  const SizedBox(height: 12),

                  // 映画ポスター風1行キャッチコピー
                  Text(
                    oneLiner,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 13,
                      color: _cinemaWhite.withValues(alpha: 0.88),
                      fontWeight: FontWeight.w600,
                      height: 1.45,
                    ),
                  ),

                  const SizedBox(height: 16),

                  // 3大スタッツの刻印帯
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _miniMetric('VICTORIES', '${r.totalPosts}'),
                        ),
                        Container(
                          width: 1,
                          height: 24,
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                        Expanded(
                          child: _miniMetric('STREAK', '${r.maxStreakInYear}d'),
                        ),
                        Container(
                          width: 1,
                          height: 24,
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                        Expanded(
                          child: _miniMetric('VFIRE', '${r.totalVFireReceived}'),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // タップで裏面反転ガイド
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.touch_app_rounded,
                        size: 13,
                        color: AppColors.accentGold.withValues(alpha: 0.85),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          l10n.vRewindCardTiltHint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.notoSansJp(
                            fontSize: 10.5,
                            color: _cinemaSubtle,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// カード裏面：Gemini AI パーソナル総評・来年テーマ・集計基準日
  Widget _buildBackFace(AppLocalizations l10n) {
    final r = widget.review;
    final isJa = Localizations.localeOf(context).languageCode == 'ja';
    final narrative = r.narrativeForLocale(isJa);
    final nextTheme = r.nextYearThemeForLocale(isJa);
    final asOf = (r.asOfDateYmd ?? '${r.year}-12-31').replaceAll('-', '.');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1A160D), Color(0xFF0E0E0E)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: AppColors.accentGold.withValues(alpha: 0.8),
          width: 1.6,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.accentGold.withValues(alpha: 0.2),
            blurRadius: 24,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 15, color: AppColors.accentGold),
              const SizedBox(width: 6),
              Text(
                'YOUR ${r.year} STORY',
                style: GoogleFonts.orbitron(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.accentGold,
                  letterSpacing: 1.6,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  r.isFinalized
                      ? l10n.vRewindFinalizedBadge(r.year)
                      : asOf,
                  style: GoogleFonts.outfit(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: _cinemaSubtle,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            narrative,
            style: GoogleFonts.notoSansJp(
              fontSize: 13.5,
              color: _cinemaWhite.withValues(alpha: 0.95),
              height: 1.7,
            ),
          ),
          if (nextTheme.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.accentGold.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppColors.accentGold.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'NEXT CHAPTER — ${r.year + 1}',
                    style: GoogleFonts.orbitron(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.accentGold,
                      letterSpacing: 1.4,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    nextTheme,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: _cinemaWhite,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (!r.isFinalized)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '${l10n.vRewindAsOfDate(r.year, asOf)} • ${l10n.vRewindPreviewUpdateNote}',
                style: GoogleFonts.notoSansJp(
                  fontSize: 10.5,
                  color: _cinemaSubtle,
                ),
              ),
            ),
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.flip_rounded,
                  size: 13,
                  color: AppColors.accentGold.withValues(alpha: 0.85),
                ),
                const SizedBox(width: 5),
                Text(
                  l10n.vRewindCardFlipFrontHint,
                  style: GoogleFonts.notoSansJp(
                    fontSize: 10.5,
                    color: _cinemaSubtle,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniMetric(String label, String value) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: GoogleFonts.orbitron(
            fontSize: 15,
            fontWeight: FontWeight.w900,
            color: _cinemaWhite,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: GoogleFonts.outfit(
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            color: AppColors.accentGold,
            letterSpacing: 0.9,
          ),
        ),
      ],
    );
  }
}
