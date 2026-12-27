import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../config/app_colors.dart';
import '../../../models/yearly_review.dart';

/// ヘッダー右上に表示する、アートワーク回転＆ライブ音波バー付き BGM コントロールピル
///
/// 再生中はジャケットサムネイルがレコードのようにゆっくり回転し、
/// 3本のゴールド音波バーが音楽のリズム感を視覚的に演出します。
class VRewindAudioPill extends StatefulWidget {
  final YearlyBgmHighlight bgm;
  final bool isMuted;
  final VoidCallback onTap;

  const VRewindAudioPill({
    super.key,
    required this.bgm,
    required this.isMuted,
    required this.onTap,
  });

  @override
  State<VRewindAudioPill> createState() => _VRewindAudioPillState();
}

class _VRewindAudioPillState extends State<VRewindAudioPill>
    with TickerProviderStateMixin {
  late final AnimationController _eqController;
  late final AnimationController _spinController;

  @override
  void initState() {
    super.initState();
    _eqController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    );
    if (!widget.isMuted) {
      _eqController.repeat();
      _spinController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant VRewindAudioPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isMuted != widget.isMuted) {
      if (widget.isMuted) {
        _eqController.stop();
        _spinController.stop();
      } else {
        _eqController.repeat();
        _spinController.repeat();
      }
    }
  }

  @override
  void dispose() {
    _eqController.dispose();
    _spinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasArt =
        widget.bgm.artworkUrl != null && widget.bgm.artworkUrl!.isNotEmpty;

    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 4, 10, 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: widget.isMuted
                ? Colors.white.withValues(alpha: 0.16)
                : AppColors.accentGold.withValues(alpha: 0.45),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 回転するジャケットサムネイル（またはアイコン）
            RotationTransition(
              turns: _spinController,
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF1F1A0F),
                  border: Border.all(
                    color: AppColors.accentGold.withValues(alpha: 0.7),
                    width: 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasArt
                    ? CachedNetworkImage(
                        imageUrl: widget.bgm.artworkUrl!,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => Icon(
                          Icons.music_note_rounded,
                          size: 11,
                          color: AppColors.accentGold,
                        ),
                      )
                    : Icon(
                        widget.isMuted
                            ? Icons.volume_off_rounded
                            : Icons.music_note_rounded,
                        size: 11,
                        color: AppColors.accentGold,
                      ),
              ),
            ),
            const SizedBox(width: 6),
            // ミュート時はオフアイコン、再生中は踊る3本ゴールド音波バー
            if (widget.isMuted)
              Icon(
                Icons.volume_off_rounded,
                size: 12,
                color: Colors.white.withValues(alpha: 0.6),
              )
            else
              AnimatedBuilder(
                animation: _eqController,
                builder: (context, _) {
                  final phase = _eqController.value * 2 * math.pi;
                  final h1 = 4 + 7 * (0.5 + 0.5 * math.sin(phase));
                  final h2 = 5 + 8 * (0.5 + 0.5 * math.sin(phase + 1.8));
                  final h3 = 4 + 6 * (0.5 + 0.5 * math.sin(phase + 3.4));
                  return SizedBox(
                    width: 11,
                    height: 13,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        _eqBar(h1),
                        _eqBar(h2),
                        _eqBar(h3),
                      ],
                    ),
                  );
                },
              ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 86),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                child: Text(
                  widget.bgm.title,
                  key: ValueKey(widget.bgm.previewUrl),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.notoSansJp(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _eqBar(double height) {
    return Container(
      width: 2.3,
      height: height.clamp(3.0, 13.0),
      decoration: BoxDecoration(
        color: AppColors.accentGold,
        borderRadius: BorderRadius.circular(1.5),
      ),
    );
  }
}
