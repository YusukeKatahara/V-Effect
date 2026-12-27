import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../config/app_colors.dart';
import '../../../models/yearly_review.dart';
import '../../../widgets/v_flame_icon.dart';
import '../../../widgets/v_rewind_heatmap.dart';

/// シェアスタジオで利用可能な全6種類のテンプレート
enum VRewindShareTemplate {
  summary,
  receipt,
  archetype,
  photoOverlay,
  vWall,
  beforeAfter,
}

/// シェア画像の出力アスペクト比
enum VRewindShareAspect {
  /// Instagram ストーリーズ / TikTok / Reels 最適（9:16）
  story9x16,

  /// X / Instagram フィード最適（4:5）
  feed4x5,
}

extension VRewindShareAspectX on VRewindShareAspect {
  double get ratio => this == VRewindShareAspect.story9x16 ? 9 / 16 : 4 / 5;
  String get label => this == VRewindShareAspect.story9x16 ? '9:16' : '4:5';
}

/// MY V EFFECT シェアカード全6テンプレートの描画キャンバス
///
/// 9:16（ストーリーズ）と 4:5（フィード）のどちらの比率でも
/// レイアウト崩れ（オーバーフロー）が起きないレスポンシブ構造で設計しています。
class VRewindShareCardCanvas extends StatelessWidget {
  final YearlyReview review;
  final VRewindShareTemplate template;
  final bool isLightCard;
  final bool showUserHandle;
  final VRewindShareAspect aspect;
  final String? overlayPhotoUrl;
  final String? overlayLocalFilePath;
  final List<String> vWallPhotos;
  final String? beforePhotoUrl;
  final String? afterPhotoUrl;
  final VoidCallback? onTapOverlayPhoto;
  final ValueChanged<int>? onTapVWallTile;
  final VoidCallback? onTapBeforePhoto;
  final VoidCallback? onTapAfterPhoto;

  const VRewindShareCardCanvas({
    super.key,
    required this.review,
    required this.template,
    required this.isLightCard,
    required this.showUserHandle,
    required this.aspect,
    this.overlayPhotoUrl,
    this.overlayLocalFilePath,
    this.vWallPhotos = const [],
    this.beforePhotoUrl,
    this.afterPhotoUrl,
    this.onTapOverlayPhoto,
    this.onTapVWallTile,
    this.onTapBeforePhoto,
    this.onTapAfterPhoto,
  });

  Color get _cardBg =>
      isLightCard ? const Color(0xFFFAFAFA) : const Color(0xFF080808);
  Color get _cardSurface =>
      isLightCard ? const Color(0xFFFFFFFF) : const Color(0xFF151412);
  Color get _cardText =>
      isLightCard ? const Color(0xFF121212) : const Color(0xFFFFFFFF);
  Color get _cardMuted =>
      isLightCard ? const Color(0xFF666666) : const Color(0xFFA0A0A0);
  Color get _cardBorder => isLightCard
      ? const Color(0xFF121212).withValues(alpha: 0.1)
      : Colors.white.withValues(alpha: 0.12);

  bool get _isCompactHeight => aspect == VRewindShareAspect.feed4x5;

  @override
  Widget build(BuildContext context) {
    // 基準論理キャンバス（9:16 = 360x640 / 4:5 = 360x450）を FittedBox で拡縮することで、
    // iPhone SE〜Pro Max・iPad いずれの画面幅でも文字切れ・オーバーフローゼロかつ
    // 常に雑誌クオリティの黄金比レイアウトを維持する。
    final double logicalHeight = _isCompactHeight ? 450.0 : 640.0;
    return FittedBox(
      fit: BoxFit.contain,
      child: SizedBox(
        width: 360.0,
        height: logicalHeight,
        child: _buildTemplateBody(context),
      ),
    );
  }

  Widget _buildTemplateBody(BuildContext context) {
    switch (template) {
      case VRewindShareTemplate.summary:
        return _buildSummaryCard(context);
      case VRewindShareTemplate.receipt:
        return _buildReceiptCard(context);
      case VRewindShareTemplate.archetype:
        return _buildArchetypeCard(context);
      case VRewindShareTemplate.photoOverlay:
        return _buildPhotoOverlayCard(context);
      case VRewindShareTemplate.vWall:
        return _buildVWallCard(context);
      case VRewindShareTemplate.beforeAfter:
        return _buildBeforeAfterCard(context);
    }
  }

  // ════════════════════════════════════════════════════════════════
  // 1. 王道総合カード（Summary）
  // ════════════════════════════════════════════════════════════════
  Widget _buildSummaryCard(BuildContext context) {
    final r = review;
    final isJa = Localizations.localeOf(context).languageCode == 'ja';
    final padV = _isCompactHeight ? 14.0 : 22.0;

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isLightCard
              ? const [Color(0xFFFFFFFF), Color(0xFFF3EFE4)]
              : const [Color(0xFF1C170B), Color(0xFF060606)],
        ),
      ),
      padding: EdgeInsets.fromLTRB(18, padV, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeaderRow(),
          SizedBox(height: _isCompactHeight ? 10 : 14),

          // レアリティ等級付きアーキタイプ称号カード
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: 14,
              vertical: _isCompactHeight ? 10 : 13,
            ),
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppColors.accentGold.withValues(alpha: 0.78),
                width: 1.4,
              ),
            ),
            child: Column(
              children: [
                Text(
                  r.rarityDisplayLabel,
                  style: GoogleFonts.orbitron(
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    color: _cardMuted,
                    letterSpacing: 1.8,
                  ),
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    r.archetype.titleEn,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.orbitron(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: AppColors.accentGold,
                      letterSpacing: 1.5,
                    ),
                  ),
                ),
                if (isJa) ...[
                  const SizedBox(height: 2),
                  Text(
                    r.archetype.titleJa,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: _cardText,
                    ),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(height: _isCompactHeight ? 8 : 12),

          // 主要3スタッツ
          Row(
            children: [
              Expanded(child: _buildMiniStat('VICTORIES', '${r.totalPosts}')),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMiniStat('MAX STREAK', '${r.maxStreakInYear}d'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMiniStat('VFIRE', '${r.totalVFireReceived}'),
              ),
            ],
          ),
          SizedBox(height: _isCompactHeight ? 8 : 12),

          // TOP タスク
          if (r.topTasks.isNotEmpty)
            Container(
              padding: EdgeInsets.all(_isCompactHeight ? 9 : 11),
              decoration: BoxDecoration(
                color: _cardSurface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'TOP HERO TASKS',
                    style: GoogleFonts.orbitron(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.accentGold,
                      letterSpacing: 1.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (int i = 0; i < r.topTasks.length; i++)
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: i == r.topTasks.length - 1 ? 0 : 4,
                      ),
                      child: Row(
                        children: [
                          Text(
                            '#${i + 1}',
                            style: GoogleFonts.orbitron(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.accentGold,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              r.topTasks[i].name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.notoSansJp(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: _cardText,
                              ),
                            ),
                          ),
                          Text(
                            '${r.topTasks[i].count}',
                            style: GoogleFonts.outfit(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: _cardMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),

          const Spacer(),

          // 365日ミニヒートマップ
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _cardBorder),
            ),
            child: VRewindHeatmap(
              year: r.year,
              activeDates: r.heatmapDates,
              isLightSurface: isLightCard,
              height: _isCompactHeight ? 42 : 52,
            ),
          ),

          SizedBox(height: _isCompactHeight ? 8 : 12),
          _buildShareFooter(),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════
  // 2. 2026 V-RECEIPT（努力のモノクロ＆ゴールド高級レシート）
  // ════════════════════════════════════════════════════════════════
  Widget _buildReceiptCard(BuildContext context) {
    final r = review;
    final paperBg =
        isLightCard ? const Color(0xFFF6F4EE) : const Color(0xFF0B0B0A);
    final ink = isLightCard ? const Color(0xFF141414) : const Color(0xFFF4F1E8);
    final muted =
        isLightCard ? const Color(0xFF6B6860) : const Color(0xFF9E9889);
    final divider =
        isLightCard ? Colors.black.withValues(alpha: 0.18) : AppColors.accentGold.withValues(alpha: 0.3);
    final asOf = (r.asOfDateYmd ?? '${r.year}-12-31').replaceAll('-', '.');

    return Container(
      color: paperBg,
      padding: EdgeInsets.fromLTRB(20, _isCompactHeight ? 14 : 22, 20, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // レシートヘッダー
          Center(
            child: Column(
              children: [
                Text(
                  'V EFFECT OFFICIAL RECEIPT',
                  style: GoogleFonts.orbitron(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    color: AppColors.accentGold,
                    letterSpacing: 2.0,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'MY V EFFECT ${r.year} • ${r.rarityDisplayLabel}',
                  style: GoogleFonts.spaceMono(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    color: muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _dashedLine(divider),
          const SizedBox(height: 8),

          // メタ情報行
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  showUserHandle && r.userHandle.isNotEmpty
                      ? 'USER: @${r.userHandle}'
                      : 'USER: V-CHALLENGER',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceMono(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'DATE: $asOf',
                style: GoogleFonts.spaceMono(
                  fontSize: 9,
                  color: muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _dashedLine(divider),
          const SizedBox(height: 8),

          // 項目ヘッダー
          Row(
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  'QTY',
                  style: GoogleFonts.spaceMono(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    color: muted,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  'ITEM (EFFORT LOG)',
                  style: GoogleFonts.spaceMono(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    color: muted,
                  ),
                ),
              ),
              Text(
                'SHARE',
                style: GoogleFonts.spaceMono(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                  color: muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // TOP3 タスク明細
          for (final task in r.topTasks.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Text(
                      task.count.toString().padLeft(2, '0'),
                      style: GoogleFonts.spaceMono(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.accentGold,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      task.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.notoSansJp(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: ink,
                      ),
                    ),
                  ),
                  Text(
                    '${task.sharePercent}%',
                    style: GoogleFonts.spaceMono(
                      fontSize: 10,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ),

          if (r.topBgm != null && !_isCompactHeight) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Text(
                    '♪',
                    style: GoogleFonts.spaceMono(
                      fontSize: 11,
                      color: AppColors.accentGold,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    'ANTHEM: ${r.topBgm!.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 10,
                      color: muted,
                    ),
                  ),
                ),
                Text(
                  '×${r.topBgm!.count}',
                  style: GoogleFonts.spaceMono(fontSize: 9.5, color: muted),
                ),
              ],
            ),
          ],

          const SizedBox(height: 8),
          _dashedLine(divider),
          const SizedBox(height: 8),

          // 集計明細
          _receiptStatRow('TOTAL VICTORIES', '${r.totalPosts}', ink, muted),
          _receiptStatRow('ACTIVE DAYS', '${r.activeDays} DAYS', ink, muted),
          _receiptStatRow('MAX STREAK', '${r.maxStreakInYear} DAYS', ink, muted),
          _receiptStatRow('VFIRE RECEIVED', '${r.totalVFireReceived} 🔥', ink, muted),
          if (r.totalVFireSent > 0 && !_isCompactHeight)
            _receiptStatRow('VFIRE SENT', '${r.totalVFireSent} 🔥', ink, muted),

          const SizedBox(height: 8),
          _dashedLine(divider),
          const SizedBox(height: 8),

          // 合計 & 称号
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'TOTAL WORTH',
                style: GoogleFonts.spaceMono(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: ink,
                ),
              ),
              Text(
                'PRICELESS',
                style: GoogleFonts.orbitron(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: AppColors.accentGold,
                  letterSpacing: 1.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'ARCHETYPE',
                style: GoogleFonts.spaceMono(fontSize: 9.5, color: muted),
              ),
              Flexible(
                child: Text(
                  r.archetype.titleEn,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.orbitron(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: ink,
                  ),
                ),
              ),
            ],
          ),

          const Spacer(),

          // 装飾バーコード
          SizedBox(
            height: _isCompactHeight ? 24 : 34,
            child: CustomPaint(
              painter: _ReceiptBarcodePainter(
                color: ink.withValues(alpha: 0.8),
                seed: r.uid.hashCode ^ r.totalPosts ^ r.year,
              ),
            ),
          ),
          const SizedBox(height: 6),
          _buildShareFooter(),
        ],
      ),
    );
  }

  Widget _receiptStatRow(String label, String val, Color ink, Color muted) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.spaceMono(fontSize: 9.5, color: muted),
          ),
          Text(
            val,
            style: GoogleFonts.spaceMono(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
        ],
      ),
    );
  }

  Widget _dashedLine(Color color) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = (constraints.maxWidth / 7).floor().clamp(10, 60);
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: List.generate(
            count,
            (_) => Container(width: 4, height: 1, color: color),
          ),
        );
      },
    );
  }

  // ════════════════════════════════════════════════════════════════
  // 3. ARCHETYPE CARD（称号主役トレーディングカード：ライト層も映える！）
  // ════════════════════════════════════════════════════════════════
  Widget _buildArchetypeCard(BuildContext context) {
    final r = review;
    final isJa = Localizations.localeOf(context).languageCode == 'ja';
    final oneLiner = r.cardOneLinerForLocale(isJa);

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isLightCard
              ? const [Color(0xFFFFFFFF), Color(0xFFF2EBDA), Color(0xFFFAF7F0)]
              : const [Color(0xFF281F0B), Color(0xFF0A0A0A), Color(0xFF1D170B)],
        ),
      ),
      padding: EdgeInsets.fromLTRB(18, _isCompactHeight ? 16 : 24, 18, 16),
      child: Container(
        padding: EdgeInsets.all(_isCompactHeight ? 14 : 18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: AppColors.accentGold,
            width: 1.8,
          ),
          color: isLightCard
              ? Colors.white.withValues(alpha: 0.72)
              : Colors.black.withValues(alpha: 0.38),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    'MY V EFFECT ${r.year}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.orbitron(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: AppColors.accentGold,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.accentGold.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.accentGold.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Text(
                    r.rarityDisplayLabel,
                    style: GoogleFonts.orbitron(
                      fontSize: 7.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.accentGold,
                    ),
                  ),
                ),
              ],
            ),
            const Spacer(),
            Center(
              child: Container(
                width: _isCompactHeight ? 62 : 76,
                height: _isCompactHeight ? 62 : 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.accentGold.withValues(alpha: 0.15),
                  border: Border.all(color: AppColors.accentGold, width: 1.6),
                ),
                child: Icon(
                  _archetypeIcon(r.archetype.id),
                  color: AppColors.accentGold,
                  size: _isCompactHeight ? 32 : 38,
                ),
              ),
            ),
            SizedBox(height: _isCompactHeight ? 12 : 16),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                r.archetype.titleEn,
                textAlign: TextAlign.center,
                style: GoogleFonts.orbitron(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: AppColors.accentGold,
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
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: _cardText,
                ),
              ),
            ],
            SizedBox(height: _isCompactHeight ? 10 : 14),
            Divider(color: AppColors.accentGold.withValues(alpha: 0.3)),
            SizedBox(height: _isCompactHeight ? 10 : 14),
            Text(
              '“$oneLiner”',
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.notoSansJp(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: _cardText.withValues(alpha: 0.9),
                height: 1.55,
              ),
            ),
            const Spacer(),
            if (showUserHandle && r.userHandle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '@${r.userHandle}',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.outfit(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _cardMuted,
                  ),
                ),
              ),
            _buildShareFooter(),
          ],
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════
  // 4. PHOTO OVERLAY（お気に入り写真＋ミニマル・ゴールド統計重ね）
  // ════════════════════════════════════════════════════════════════
  Widget _buildPhotoOverlayCard(BuildContext context) {
    final r = review;
    final hasLocalFile =
        !kIsWeb && overlayLocalFilePath != null && overlayLocalFilePath!.isNotEmpty;
    final remoteUrl = overlayPhotoUrl ??
        r.legendPost?.bestImageUrl ??
        r.latestPost?.bestImageUrl ??
        (r.effectiveFlashbackPhotos.isNotEmpty
            ? r.effectiveFlashbackPhotos.last.bestImageUrl
            : null);

    return GestureDetector(
      onTap: onTapOverlayPhoto,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasLocalFile)
            Image.file(
              File(overlayLocalFilePath!),
              fit: BoxFit.cover,
            )
          else if (remoteUrl != null && remoteUrl.isNotEmpty)
            CachedNetworkImage(
              imageUrl: remoteUrl,
              fit: BoxFit.cover,
              placeholder: (_, __) => Container(color: const Color(0xFF141414)),
              errorWidget: (_, __, ___) => Container(color: const Color(0xFF141414)),
            )
          else
            Container(color: const Color(0xFF141414)),

          // 上下可読性グラデーションベール
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.58),
                    Colors.transparent,
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.86),
                  ],
                  stops: const [0.0, 0.25, 0.52, 1.0],
                ),
              ),
            ),
          ),

          // 透過ステッカー風オーバーレイUI
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.accentGold,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ],
                    ),
                    if (showUserHandle && r.userHandle.isNotEmpty)
                      Text(
                        '@${r.userHandle}',
                        style: GoogleFonts.outfit(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white.withValues(alpha: 0.85),
                        ),
                      ),
                  ],
                ),
                const Spacer(),

                // 下部ミニマル・ゴールド統計ブロック
                Text(
                  r.archetype.titleEn,
                  style: GoogleFonts.orbitron(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: AppColors.accentGold,
                    letterSpacing: 1.8,
                    shadows: [
                      Shadow(
                        color: Colors.black.withValues(alpha: 0.65),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.48),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.accentGold.withValues(alpha: 0.65),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _overlayStat('${r.totalPosts}', 'VICTORIES'),
                      _overlayDivider(),
                      _overlayStat('${r.maxStreakInYear}d', 'STREAK'),
                      _overlayDivider(),
                      _overlayStat('${r.totalVFireReceived}', 'VFIRE'),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'V EFFECT',
                      style: GoogleFonts.outfit(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: 2.8,
                      ),
                    ),
                    Text(
                      'veffect.web.app',
                      style: GoogleFonts.outfit(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _overlayStat(String val, String label) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          val,
          style: GoogleFonts.orbitron(
            fontSize: 16,
            fontWeight: FontWeight.w900,
            color: Colors.white,
          ),
        ),
        Text(
          label,
          style: GoogleFonts.outfit(
            fontSize: 8,
            fontWeight: FontWeight.w700,
            color: AppColors.accentGold,
            letterSpacing: 1.0,
          ),
        ),
      ],
    );
  }

  Widget _overlayDivider() {
    return Container(
      width: 1,
      height: 22,
      color: Colors.white.withValues(alpha: 0.2),
    );
  }

  // ════════════════════════════════════════════════════════════════
  // 5. 2026 V-WALL（写真モザイクポスター・各タイルタップで入替可能）
  // ════════════════════════════════════════════════════════════════
  Widget _buildVWallCard(BuildContext context) {
    final r = review;
    final photos = vWallPhotos.take(_isCompactHeight ? 6 : 9).toList();
    final crossAxis = photos.length <= 4 ? 2 : 3;

    return Container(
      color: _cardBg,
      padding: EdgeInsets.fromLTRB(16, _isCompactHeight ? 14 : 20, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${r.year} V-WALL',
                style: GoogleFonts.orbitron(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                  color: AppColors.accentGold,
                  letterSpacing: 2.0,
                ),
              ),
              Text(
                '${r.totalPosts} VICTORIES',
                style: GoogleFonts.orbitron(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: _cardText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: GridView.builder(
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxis,
                crossAxisSpacing: 6,
                mainAxisSpacing: 6,
                childAspectRatio: _isCompactHeight ? 0.92 : 0.72,
              ),
              itemCount: photos.length,
              itemBuilder: (context, index) {
                return GestureDetector(
                  onTap: onTapVWallTile != null
                      ? () => onTapVWallTile!(index)
                      : null,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: CachedNetworkImage(
                      imageUrl: photos[index],
                      fit: BoxFit.cover,
                      placeholder: (_, __) => Container(color: _cardSurface),
                      errorWidget: (_, __, ___) =>
                          Container(color: _cardSurface),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Text(
            r.archetype.titleEn,
            textAlign: TextAlign.center,
            style: GoogleFonts.orbitron(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: AppColors.accentGold,
              letterSpacing: 1.6,
            ),
          ),
          const SizedBox(height: 8),
          _buildShareFooter(),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════
  // 6. ORIGIN → NOW（成長比較Before/After・タップ入替対応）
  // ════════════════════════════════════════════════════════════════
  Widget _buildBeforeAfterCard(BuildContext context) {
    final r = review;
    final origin = r.originPost!;
    final latest = r.latestPost!;
    final beforeUrl = beforePhotoUrl ?? origin.bestImageUrl;
    final afterUrl = afterPhotoUrl ?? latest.bestImageUrl;

    return Container(
      color: _cardBg,
      padding: EdgeInsets.fromLTRB(16, _isCompactHeight ? 14 : 20, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'MY V EFFECT ${r.year}',
                style: GoogleFonts.orbitron(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.accentGold,
                  letterSpacing: 1.4,
                ),
              ),
              if (r.evolutionDays > 0)
                Text(
                  '+${r.evolutionDays} DAYS',
                  style: GoogleFonts.orbitron(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: _cardText,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: onTapBeforePhoto,
                    child: _buildBeforeAfterTile(
                      'ORIGIN',
                      beforeUrl,
                      origin.dateYmd,
                      origin.taskName,
                      false,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onTap: onTapAfterPhoto,
                    child: _buildBeforeAfterTile(
                      'NOW',
                      afterUrl,
                      latest.dateYmd,
                      latest.taskName,
                      true,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '${r.totalPosts} VICTORIES  •  ${r.maxStreakInYear}D MAX STREAK',
            textAlign: TextAlign.center,
            style: GoogleFonts.orbitron(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: _cardText,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          _buildShareFooter(),
        ],
      ),
    );
  }

  Widget _buildBeforeAfterTile(
    String tag,
    String? imageUrl,
    String? dateYmd,
    String taskName,
    bool goldBorder,
  ) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: goldBorder ? AppColors.accentGold : _cardBorder,
          width: goldBorder ? 2 : 1,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (imageUrl != null && imageUrl.isNotEmpty)
              CachedNetworkImage(
                imageUrl: imageUrl,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(color: _cardSurface),
                errorWidget: (_, __, ___) => Container(color: _cardSurface),
              )
            else
              Container(color: _cardSurface),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.4),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.78),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: goldBorder
                      ? AppColors.accentGold
                      : Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  tag,
                  style: GoogleFonts.orbitron(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    color: goldBorder ? Colors.black : Colors.white,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (dateYmd != null)
                    Text(
                      dateYmd,
                      style: GoogleFonts.outfit(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.accentGold,
                      ),
                    ),
                  Text(
                    taskName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderRow() {
    final r = review;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const VFlameIcon(size: 16, isGlowing: false),
            const SizedBox(width: 5),
            Text(
              'MY V EFFECT ${r.year}',
              style: GoogleFonts.orbitron(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: AppColors.accentGold,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
        if (showUserHandle && r.userHandle.isNotEmpty) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '@${r.userHandle}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.outfit(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: _cardMuted,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMiniStat(String label, String value) {
    return Container(
      padding: EdgeInsets.symmetric(
        vertical: _isCompactHeight ? 7 : 9,
        horizontal: 6,
      ),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _cardBorder),
      ),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: GoogleFonts.orbitron(
                fontSize: 17,
                fontWeight: FontWeight.w900,
                color: _cardText,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.outfit(
              fontSize: 8,
              fontWeight: FontWeight.w700,
              color: AppColors.accentGold,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }

  /// 本番LPへ確実に誘導する公式フッター（veffect.web.app 統一）
  Widget _buildShareFooter() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          'V EFFECT',
          style: GoogleFonts.outfit(
            fontSize: 11.5,
            fontWeight: FontWeight.w900,
            color: _cardText,
            letterSpacing: 2.8,
          ),
        ),
        Text(
          'veffect.web.app',
          style: GoogleFonts.outfit(
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
            color: _cardMuted,
            letterSpacing: 0.6,
          ),
        ),
      ],
    );
  }

  IconData _archetypeIcon(String id) {
    switch (id) {
      case 'dawnbreaker':
        return Icons.wb_twilight_rounded;
      case 'midnight_architect':
        return Icons.nights_stay_rounded;
      case 'iron_phoenix':
        return Icons.local_fire_department_rounded;
      case 'flamekeeper':
        return Icons.volunteer_activism_rounded;
      case 'silent_titan':
        return Icons.shield_rounded;
      case 'iron_athlete':
        return Icons.fitness_center_rounded;
      case 'knowledge_seeker':
        return Icons.menu_book_rounded;
      case 'spark_igniter':
      default:
        return Icons.auto_awesome_rounded;
    }
  }
}

/// レシート下部の装飾用モノクロバーコード描画
class _ReceiptBarcodePainter extends CustomPainter {
  final Color color;
  final int seed;

  _ReceiptBarcodePainter({
    required this.color,
    required this.seed,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    double x = 0;
    int step = 0;
    while (x < size.width) {
      final hash = ((seed + step * 31) ^ (step * 17)).abs();
      final barWidth = (hash % 3 == 0) ? 2.8 : ((hash % 2 == 0) ? 1.6 : 1.0);
      final gap = (hash % 4 == 0) ? 2.8 : 1.5;
      if (x + barWidth <= size.width) {
        canvas.drawRect(Rect.fromLTWH(x, 0, barWidth, size.height), paint);
      }
      x += barWidth + gap;
      step++;
    }
  }

  @override
  bool shouldRepaint(covariant _ReceiptBarcodePainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.seed != seed;
  }
}
