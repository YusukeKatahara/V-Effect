import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../../../config/app_colors.dart';
import '../../../models/yearly_review.dart';

/// 新チャプター「THE FLASHBACK REEL」：1年間の証拠写真を映画の予告編のように高速フラッシュ再生
///
/// 1月→12月へ向かって写真がテンポよく切り替わり、最後に黄金グリッドへ収束します。
/// 親ストーリーの一時停止状態と完全連動し、0.5x / 1x 速度切替・再再生もサポートします。
class VRewindFlashbackSlide extends StatefulWidget {
  final int year;
  final List<YearlyFlashbackPhoto> photos;
  final bool isPaused;
  final VoidCallback? onOpenShare;

  const VRewindFlashbackSlide({
    super.key,
    required this.year,
    required this.photos,
    required this.isPaused,
    this.onOpenShare,
  });

  @override
  State<VRewindFlashbackSlide> createState() => _VRewindFlashbackSlideState();
}

class _VRewindFlashbackSlideState extends State<VRewindFlashbackSlide> {
  static const Color _cinemaSurface = Color(0xFF141414);
  static const Color _cinemaWhite = Color(0xFFFFFFFF);
  static const Color _cinemaSubtle = Color(0xFFA6A6A6);

  int _frameIndex = 0;
  bool _showConvergedGrid = false;
  bool _isHalfSpeed = false;
  Timer? _frameTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _precacheAllFrames();
      _scheduleNextFrame();
    });
  }

  @override
  void didUpdateWidget(covariant VRewindFlashbackSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPaused != widget.isPaused) {
      if (widget.isPaused) {
        _frameTimer?.cancel();
      } else if (!_showConvergedGrid) {
        _scheduleNextFrame();
      }
    }
  }

  @override
  void dispose() {
    _frameTimer?.cancel();
    super.dispose();
  }

  void _precacheAllFrames() {
    for (final p in widget.photos) {
      final url = p.bestImageUrl;
      if (url.isNotEmpty) {
        precacheImage(CachedNetworkImageProvider(url), context)
            .catchError((_) {});
      }
    }
  }

  /// 序盤はゆったり、中盤〜終盤にかけて徐々に加速する映画予告編ペーシング
  Duration _durationForFrame(int idx, int total) {
    final progress = total <= 1 ? 1.0 : idx / (total - 1);
    final baseMs = (620 - 280 * progress).round().clamp(300, 650);
    return Duration(milliseconds: _isHalfSpeed ? baseMs * 2 : baseMs);
  }

  void _scheduleNextFrame() {
    _frameTimer?.cancel();
    if (!mounted || widget.isPaused || widget.photos.isEmpty || _showConvergedGrid) {
      return;
    }
    final delay = _durationForFrame(_frameIndex, widget.photos.length);
    _frameTimer = Timer(delay, () {
      if (!mounted || widget.isPaused) return;
      if (_frameIndex < widget.photos.length - 1) {
        setState(() {
          _frameIndex += 1;
        });
        // クライマックス終盤に繊細な触覚の鼓動を添える
        if (_frameIndex == widget.photos.length - 1) {
          HapticFeedback.lightImpact();
        }
        _scheduleNextFrame();
      } else {
        // 全写真フラッシュ完了後、黄金モザイクグリッドへ収束
        HapticFeedback.mediumImpact();
        setState(() {
          _showConvergedGrid = true;
        });
      }
    });
  }

  void _replayReel() {
    HapticFeedback.selectionClick();
    setState(() {
      _frameIndex = 0;
      _showConvergedGrid = false;
    });
    _scheduleNextFrame();
  }

  void _toggleSpeed() {
    HapticFeedback.selectionClick();
    setState(() {
      _isHalfSpeed = !_isHalfSpeed;
    });
    if (!_showConvergedGrid && !widget.isPaused) {
      _scheduleNextFrame();
    }
  }

  String _formatDate(String? ymd) {
    if (ymd == null || ymd.isEmpty) return '${widget.year}';
    return ymd.replaceAll('-', '.');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final total = widget.photos.length;
    final current = total > 0
        ? widget.photos[_frameIndex.clamp(0, total - 1)]
        : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 82, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'THE FLASHBACK REEL',
                style: GoogleFonts.orbitron(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accentGold,
                  letterSpacing: 2.3,
                ),
              ),
              const Spacer(),
              // フレーム進行カウンター
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.accentGold.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  _showConvergedGrid
                      ? '$total / $total'
                      : '${(_frameIndex + 1).toString().padLeft(2, '0')} / ${total.toString().padLeft(2, '0')}',
                  style: GoogleFonts.orbitron(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppColors.accentGold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            l10n.vRewindFlashbackHeadline(widget.year),
            style: GoogleFonts.notoSansJp(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: _cinemaWhite,
            ),
          ),
          const SizedBox(height: 14),

          // メインステージ（高速フラッシュ再生 → 最終黄金モザイク収束）
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 420),
              switchInCurve: Curves.easeOutExpo,
              child: _showConvergedGrid
                  ? _buildConvergedMosaic(l10n)
                  : _buildActiveFrameStage(current),
            ),
          ),

          const SizedBox(height: 14),

          // 下部コントロールバー（0.5x/1x速度切替・再再生・V-WALLシェア）
          Row(
            children: [
              GestureDetector(
                onTap: _toggleSpeed,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: _isHalfSpeed
                        ? AppColors.accentGold.withValues(alpha: 0.2)
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _isHalfSpeed
                          ? AppColors.accentGold
                          : Colors.white.withValues(alpha: 0.16),
                    ),
                  ),
                  child: Text(
                    _isHalfSpeed ? '0.5x SLOW' : '1.0x SPEED',
                    style: GoogleFonts.orbitron(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: _isHalfSpeed ? AppColors.accentGold : _cinemaWhite,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (_showConvergedGrid || _frameIndex > 0)
                GestureDetector(
                  onTap: _replayReel,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.16),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.replay_rounded,
                          size: 13,
                          color: _cinemaWhite,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          l10n.vRewindFlashbackReplay,
                          style: GoogleFonts.notoSansJp(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _cinemaWhite,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const Spacer(),
              if (widget.onOpenShare != null)
                GestureDetector(
                  onTap: widget.onOpenShare,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: AppColors.accentGold.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: AppColors.accentGold.withValues(alpha: 0.7),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.ios_share_rounded,
                          size: 13,
                          color: AppColors.accentGold,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          l10n.vRewindShareThisSlide,
                          style: GoogleFonts.notoSansJp(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.accentGold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActiveFrameStage(YearlyFlashbackPhoto? photo) {
    if (photo == null) {
      return const SizedBox.shrink();
    }
    return Container(
      key: const ValueKey('active_reel_stage'),
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: AppColors.accentGold.withValues(alpha: 0.8),
          width: 1.8,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.accentGold.withValues(alpha: 0.2),
            blurRadius: 26,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // フィルムのように即座に切り替わるメイン写真
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 140),
              child: CachedNetworkImage(
                key: ValueKey(photo.bestImageUrl),
                imageUrl: photo.bestImageUrl,
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                placeholder: (_, __) => Container(color: _cinemaSurface),
                errorWidget: (_, __, ___) => Container(color: _cinemaSurface),
              ),
            ),
            // 上下シネマティック・ビネット
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.35),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.85),
                    ],
                    stops: const [0.0, 0.45, 1.0],
                  ),
                ),
              ),
            ),
            // 左上タイムスタンプ刻印（カメラフィルム風）
            Positioned(
              top: 14,
              left: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.accentGold.withValues(alpha: 0.55),
                  ),
                ),
                child: Text(
                  _formatDate(photo.dateYmd),
                  style: GoogleFonts.orbitron(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.accentGold,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ),
            // 下部字幕（タスク名＋一言キャプション）
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    photo.taskName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: _cinemaWhite,
                    ),
                  ),
                  if (photo.caption != null && photo.caption!.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '“${photo.caption!.trim()}”',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.notoSansJp(
                        fontSize: 12.5,
                        color: _cinemaWhite.withValues(alpha: 0.86),
                        fontStyle: FontStyle.italic,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// フラッシュ完了後に全写真が黄金フレームのモザイクグリッドへ収束するフィニッシュ演出
  Widget _buildConvergedMosaic(AppLocalizations l10n) {
    final displayPhotos = widget.photos.take(12).toList();
    final cols = displayPhotos.length <= 4 ? 2 : 3;

    return Container(
      key: const ValueKey('converged_mosaic'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _cinemaSurface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: AppColors.accentGold,
          width: 1.6,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.accentGold.withValues(alpha: 0.25),
            blurRadius: 24,
          ),
        ],
      ),
      child: Column(
        children: [
          Expanded(
            child: GridView.builder(
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 6,
                mainAxisSpacing: 6,
                childAspectRatio: 0.78,
              ),
              itemCount: displayPhotos.length,
              itemBuilder: (context, idx) {
                final item = displayPhotos[idx];
                return ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CachedNetworkImage(
                    imageUrl: item.thumbnailUrl ?? item.bestImageUrl,
                    fit: BoxFit.cover,
                    placeholder: (_, __) => Container(color: const Color(0xFF1E1E1E)),
                    errorWidget: (_, __, ___) => Container(color: const Color(0xFF1E1E1E)),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Text(
            l10n.vRewindFlashbackSub,
            textAlign: TextAlign.center,
            style: GoogleFonts.notoSansJp(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _cinemaSubtle,
            ),
          ),
        ],
      ),
    );
  }
}
