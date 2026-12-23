import 'package:flutter/material.dart';
import '../config/app_colors.dart';

/// 1年間（365/366日）の努力の軌跡を GitHub 風の格子で描くゴールド・ヒートマップ
///
/// [revealProgress] を 0.0 -> 1.0 にアニメーションさせると、
/// 1月から12月へ向かって光の波のようにゴールドのマスが点灯します。
class VRewindHeatmap extends StatelessWidget {
  final int year;
  final List<String> activeDates;
  final double revealProgress;
  final bool isLightSurface;
  final double height;

  const VRewindHeatmap({
    super.key,
    required this.year,
    required this.activeDates,
    this.revealProgress = 1.0,
    this.isLightSurface = false,
    this.height = 84,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: height,
      child: CustomPaint(
        painter: _VRewindHeatmapPainter(
          year: year,
          activeDateSet: activeDates.toSet(),
          revealProgress: revealProgress.clamp(0.0, 1.0),
          isLightSurface: isLightSurface,
        ),
      ),
    );
  }
}

class _VRewindHeatmapPainter extends CustomPainter {
  final int year;
  final Set<String> activeDateSet;
  final double revealProgress;
  final bool isLightSurface;

  _VRewindHeatmapPainter({
    required this.year,
    required this.activeDateSet,
    required this.revealProgress,
    required this.isLightSurface,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final jan1 = DateTime(year, 1, 1);
    final dec31 = DateTime(year, 12, 31);
    final totalDays = dec31.difference(jan1).inDays + 1;
    // 月曜始まり（0=Mon .. 6=Sun）
    final startOffset = jan1.weekday - 1;
    final totalCells = startOffset + totalDays;
    final columns = (totalCells / 7).ceil();

    const gap = 2.0;
    final cellW = ((size.width - gap * (columns - 1)) / columns).clamp(2.0, 12.0);
    final cellH = ((size.height - gap * 6) / 7).clamp(2.0, 12.0);
    final cellSize = cellW < cellH ? cellW : cellH;

    final gridWidth = columns * cellSize + (columns - 1) * gap;
    final gridHeight = 7 * cellSize + 6 * gap;
    final offsetX = (size.width - gridWidth) / 2;
    final offsetY = (size.height - gridHeight) / 2;

    final inactiveColor = isLightSurface
        ? const Color(0xFF1A1A1A).withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: 0.09);
    final activeBaseColor = AppColors.accentGold;
    final activeHighlightColor = AppColors.accentGoldLight;

    final inactivePaint = Paint()..color = inactiveColor;
    final radius = Radius.circular((cellSize * 0.28).clamp(1.0, 3.0));

    for (int dayIndex = 0; dayIndex < totalDays; dayIndex++) {
      final date = jan1.add(Duration(days: dayIndex));
      final cellIdx = startOffset + dayIndex;
      final col = cellIdx ~/ 7;
      final row = cellIdx % 7;

      final left = offsetX + col * (cellSize + gap);
      final top = offsetY + row * (cellSize + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, cellSize, cellSize),
        radius,
      );

      final ymd =
          '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      final isActive = activeDateSet.contains(ymd);

      // 左から右へのリビール進捗を計算
      final colNormalized = columns <= 1 ? 1.0 : col / (columns - 1);
      final isRevealed = colNormalized <= revealProgress;

      if (isActive && isRevealed) {
        final distanceFromWave = (revealProgress - colNormalized).clamp(0.0, 1.0);
        final isWaveTip = distanceFromWave < 0.08 && revealProgress < 0.99;
        final activePaint = Paint()
          ..color = isWaveTip ? activeHighlightColor : activeBaseColor;
        canvas.drawRRect(rect, activePaint);

        if (isWaveTip && !isLightSurface) {
          final glowPaint = Paint()
            ..color = activeHighlightColor.withValues(alpha: 0.45)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
          canvas.drawRRect(rect, glowPaint);
        }
      } else {
        canvas.drawRRect(rect, inactivePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _VRewindHeatmapPainter oldDelegate) {
    return oldDelegate.revealProgress != revealProgress ||
        oldDelegate.year != year ||
        oldDelegate.isLightSurface != isLightSurface ||
        oldDelegate.activeDateSet.length != activeDateSet.length;
  }
}
