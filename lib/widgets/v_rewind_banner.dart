import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:v_effect/l10n/app_localizations.dart';
import '../config/app_colors.dart';
import 'v_flame_icon.dart';

/// ホーム画面・プロフィール画面に表示する V-REWIND（年間振り返り）専用バナー
///
/// ライトモード・ダークモード両対応で、ゴールドの脈動グロー演出により
/// 期間限定イベントの特別感を演出します。
class VRewindBanner extends StatefulWidget {
  final int year;
  final VoidCallback onTap;
  final bool isCompact;

  const VRewindBanner({
    super.key,
    required this.year,
    required this.onTap,
    this.isCompact = false,
  });

  @override
  State<VRewindBanner> createState() => _VRewindBannerState();
}

class _VRewindBannerState extends State<VRewindBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.75, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = AppColors.isDark;

    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        margin: widget.isCompact
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _pulseAnimation,
                builder: (context, _) {
                  return Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.accentGold.withValues(
                            alpha: (isDark ? 0.28 : 0.16) * _pulseAnimation.value,
                          ),
                          blurRadius: 20 * _pulseAnimation.value,
                          spreadRadius: 1.5 * _pulseAnimation.value,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? const [Color(0xFF241D0E), Color(0xFF141414)]
                      : [const Color(0xFFFFFBF0), AppColors.bgElevated],
                ),
                border: Border.all(
                  color: AppColors.accentGold.withValues(alpha: isDark ? 0.8 : 0.65),
                  width: 1.4,
                ),
              ),
              child: Row(
                children: [
                  const VFlameIcon(size: 26, glowRadius: 10),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'MY V EFFECT ${widget.year}',
                          style: GoogleFonts.orbitron(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: AppColors.accentGold,
                            letterSpacing: 1.4,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.isCompact
                              ? l10n.vRewindProfileBannerTitle(widget.year)
                              : l10n.vRewindHomeBannerTitle(widget.year),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.notoSansJp(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: AppColors.accentGold,
                    size: 15,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
