import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../../config/app_colors.dart';
import '../../models/yearly_review.dart';
import '../../providers/service_providers.dart';
import '../../widgets/v_flame_icon.dart';
import '../../widgets/v_rewind_heatmap.dart';

enum _ShareCardTemplate {
  summary,
  vWall,
  beforeAfter,
}

/// V-REWIND 2026 シェアスタジオ（Instagram ストーリーズ 9:16 最適化）
///
/// 複数テンプレートを横スワイプで選び、黒×ゴールド / 白×ゴールド のテーマ切替、
/// SNS直接シェア（share_plus）、カメラロール保存（gal）ができます。
class VRewindShareScreen extends ConsumerStatefulWidget {
  final YearlyReview review;

  const VRewindShareScreen({
    super.key,
    required this.review,
  });

  @override
  ConsumerState<VRewindShareScreen> createState() => _VRewindShareScreenState();
}

class _VRewindShareScreenState extends ConsumerState<VRewindShareScreen> {
  late final List<_ShareCardTemplate> _templates;
  late final PageController _pageController;
  final Map<_ShareCardTemplate, GlobalKey> _boundaryKeys = {};

  int _selectedIndex = 0;
  bool _isLightCard = false;
  bool _isExporting = false;

  @override
  void initState() {
    super.initState();
    _templates = [
      _ShareCardTemplate.summary,
      if (widget.review.mosaicImageUrls.length >= 2) _ShareCardTemplate.vWall,
      if (widget.review.hasBeforeAfter) _ShareCardTemplate.beforeAfter,
    ];
    for (final t in _templates) {
      _boundaryKeys[t] = GlobalKey();
    }
    _pageController = PageController(viewportFraction: 0.88);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<Uint8List?> _captureCurrentCardPng() async {
    final template = _templates[_selectedIndex];
    final key = _boundaryKeys[template];
    final boundary =
        key?.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;

    final image = await boundary.toImage(pixelRatio: 3.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _shareCurrentCard() async {
    if (_isExporting) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isExporting = true);
    HapticFeedback.mediumImpact();

    try {
      final pngBytes = await _captureCurrentCardPng();
      if (pngBytes == null) return;

      final XFile shareFile;
      if (kIsWeb) {
        shareFile = XFile.fromData(
          pngBytes,
          mimeType: 'image/png',
          name: 'my_v_effect_${widget.review.year}.png',
        );
      } else {
        final dir = await getTemporaryDirectory();
        final path =
            '${dir.path}/my_v_effect_${widget.review.year}_${DateTime.now().millisecondsSinceEpoch}.png';
        final file = File(path);
        await file.writeAsBytes(pngBytes);
        shareFile = XFile(path);
      }

      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [shareFile],
          text: l10n.vRewindSharePostText(
            widget.review.year,
            widget.review.totalPosts,
            widget.review.archetype.titleEn,
          ),
        ),
      );
      if (mounted) {
        ref.read(analyticsServiceProvider).logPostShared(
              platform: 'v_rewind_${_templates[_selectedIndex].name}',
            );
      }
    } catch (e) {
      debugPrint('[V-REWIND Share] error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.sharePreviewFailed)),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _saveCurrentCardToGallery() async {
    if (_isExporting || kIsWeb) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isExporting = true);
    HapticFeedback.mediumImpact();

    try {
      final pngBytes = await _captureCurrentCardPng();
      if (pngBytes == null) return;

      await Gal.putImageBytes(pngBytes);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l10n.vRewindSavedToGallery,
            style: GoogleFonts.notoSansJp(
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          backgroundColor: const Color(0xFF1F1D18),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
    } catch (e) {
      debugPrint('[V-REWIND Save] error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.sharePreviewFailed)),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  String _templateLabel(_ShareCardTemplate t, AppLocalizations l10n) {
    switch (t) {
      case _ShareCardTemplate.summary:
        return l10n.vRewindCardSummary;
      case _ShareCardTemplate.vWall:
        return l10n.vRewindCardVWall;
      case _ShareCardTemplate.beforeAfter:
        return l10n.vRewindCardBeforeAfter;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: AppColors.bgBase,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded, color: AppColors.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          l10n.vRewindShareStudioTitle,
          style: GoogleFonts.notoSansJp(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w800,
            fontSize: 16,
          ),
        ),
        centerTitle: true,
        actions: [
          // カードカラー切替（Obsidian Dark / Pure Light）
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _isLightCard = !_isLightCard);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.bgElevated,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.accentGold.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isLightCard ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                      size: 14,
                      color: AppColors.accentGold,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _isLightCard ? 'LIGHT' : 'DARK',
                      style: GoogleFonts.orbitron(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // テンプレート名ピル
            if (_templates.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(_templates.length, (idx) {
                    final active = idx == _selectedIndex;
                    return GestureDetector(
                      onTap: () {
                        _pageController.animateToPage(
                          idx,
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOutCubic,
                        );
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? AppColors.accentGold
                              : AppColors.bgElevated,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: active
                                ? AppColors.accentGold
                                : AppColors.border,
                          ),
                        ),
                        child: Text(
                          _templateLabel(_templates[idx], l10n),
                          style: GoogleFonts.notoSansJp(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: active
                                ? AppColors.pureBlack
                                : AppColors.textSecondary,
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),

            // 9:16 プレビュー PageView
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _templates.length,
                onPageChanged: (idx) => setState(() => _selectedIndex = idx),
                itemBuilder: (context, idx) {
                  final template = _templates[idx];
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      child: AspectRatio(
                        aspectRatio: 9 / 16,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: RepaintBoundary(
                            key: _boundaryKeys[template],
                            child: _buildCardByTemplate(template, l10n),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            // 下部アクション（SNSシェア ＆ 保存）
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Row(
                children: [
                  if (!kIsWeb) ...[
                    SizedBox(
                      height: 54,
                      child: OutlinedButton(
                        onPressed: _isExporting ? null : _saveCurrentCardToGallery,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textPrimary,
                          side: BorderSide(color: AppColors.border, width: 1.5),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                        ),
                        child: const Icon(Icons.download_rounded, size: 22),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: SizedBox(
                      height: 54,
                      child: ElevatedButton.icon(
                        onPressed: _isExporting ? null : _shareCurrentCard,
                        icon: _isExporting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.black,
                                ),
                              )
                            : const Icon(Icons.ios_share_rounded, color: Colors.black),
                        label: Text(
                          _isExporting
                              ? l10n.sharePreviewPreparing
                              : l10n.weeklyReviewShareToSns,
                          style: GoogleFonts.notoSansJp(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            color: Colors.black,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accentGold,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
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

  Widget _buildCardByTemplate(
    _ShareCardTemplate template,
    AppLocalizations l10n,
  ) {
    switch (template) {
      case _ShareCardTemplate.summary:
        return _buildSummaryShareCard(l10n);
      case _ShareCardTemplate.vWall:
        return _buildVWallShareCard(l10n);
      case _ShareCardTemplate.beforeAfter:
        return _buildBeforeAfterShareCard(l10n);
    }
  }

  Color get _cardBg => _isLightCard ? const Color(0xFFFAFAFA) : const Color(0xFF080808);
  Color get _cardSurface => _isLightCard ? const Color(0xFFFFFFFF) : const Color(0xFF151412);
  Color get _cardText => _isLightCard ? const Color(0xFF121212) : const Color(0xFFFFFFFF);
  Color get _cardMuted => _isLightCard ? const Color(0xFF666666) : const Color(0xFFA0A0A0);
  Color get _cardBorder => _isLightCard
      ? const Color(0xFF121212).withValues(alpha: 0.1)
      : Colors.white.withValues(alpha: 0.12);

  /// テンプレート1: 王道総合カード（称号＋主要数値＋TOP3タスク＋365日ヒートマップ）
  Widget _buildSummaryShareCard(AppLocalizations l10n) {
    final r = widget.review;
    final isJa = Localizations.localeOf(context).languageCode == 'ja';

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _isLightCard
              ? const [Color(0xFFFFFFFF), Color(0xFFF3EFE4)]
              : const [Color(0xFF1B160B), Color(0xFF060606)],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ヘッダー
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const VFlameIcon(size: 18, isGlowing: false),
                  const SizedBox(width: 6),
                  Text(
                    'MY V EFFECT ${r.year}',
                    style: GoogleFonts.orbitron(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppColors.accentGold,
                      letterSpacing: 1.4,
                    ),
                  ),
                ],
              ),
              if (r.userHandle.isNotEmpty)
                Text(
                  '@${r.userHandle}',
                  style: GoogleFonts.outfit(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: _cardMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),

          // アーキタイプ称号
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppColors.accentGold.withValues(alpha: 0.7),
                width: 1.4,
              ),
            ),
            child: Column(
              children: [
                Text(
                  r.archetype.titleEn,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.orbitron(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: AppColors.accentGold,
                    letterSpacing: 1.5,
                  ),
                ),
                if (isJa) ...[
                  const SizedBox(height: 2),
                  Text(
                    r.archetype.titleJa,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: _cardText,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 主要3スタッツ
          Row(
            children: [
              Expanded(
                child: _buildMiniStat('VICTORIES', '${r.totalPosts}'),
              ),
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
          const SizedBox(height: 14),

          // TOP タスク
          if (r.topTasks.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(12),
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
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: AppColors.accentGold,
                      letterSpacing: 1.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (int i = 0; i < r.topTasks.length; i++)
                    Padding(
                      padding: EdgeInsets.only(bottom: i == r.topTasks.length - 1 ? 0 : 6),
                      child: Row(
                        children: [
                          Text(
                            '#${i + 1}',
                            style: GoogleFonts.orbitron(
                              fontSize: 11,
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
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _cardText,
                              ),
                            ),
                          ),
                          Text(
                            '${r.topTasks[i].count}',
                            style: GoogleFonts.outfit(
                              fontSize: 12,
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
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _cardBorder),
            ),
            child: VRewindHeatmap(
              year: r.year,
              activeDates: r.heatmapDates,
              isLightSurface: _isLightCard,
              height: 54,
            ),
          ),

          const SizedBox(height: 14),
          _buildShareFooter(),
        ],
      ),
    );
  }

  Widget _buildMiniStat(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _cardBorder),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: GoogleFonts.orbitron(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: _cardText,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.outfit(
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              color: AppColors.accentGold,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }

  /// テンプレート2: 2026 V-WALL 写真モザイクポスター
  Widget _buildVWallShareCard(AppLocalizations l10n) {
    final r = widget.review;
    final photos = r.mosaicImageUrls.take(9).toList();
    final crossAxis = photos.length <= 4 ? 2 : 3;

    return Container(
      color: _cardBg,
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${r.year} V-WALL',
                style: GoogleFonts.orbitron(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: AppColors.accentGold,
                  letterSpacing: 2.0,
                ),
              ),
              Text(
                '${r.totalPosts} VICTORIES',
                style: GoogleFonts.orbitron(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: _cardText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: GridView.builder(
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxis,
                crossAxisSpacing: 6,
                mainAxisSpacing: 6,
                childAspectRatio: 0.72,
              ),
              itemCount: photos.length,
              itemBuilder: (context, index) {
                return ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CachedNetworkImage(
                    imageUrl: photos[index],
                    fit: BoxFit.cover,
                    placeholder: (_, __) => Container(color: _cardSurface),
                    errorWidget: (_, __, ___) => Container(color: _cardSurface),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Text(
            r.archetype.titleEn,
            textAlign: TextAlign.center,
            style: GoogleFonts.orbitron(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppColors.accentGold,
              letterSpacing: 1.6,
            ),
          ),
          const SizedBox(height: 10),
          _buildShareFooter(),
        ],
      ),
    );
  }

  /// テンプレート3: ORIGIN → NOW（成長のBefore / After）
  Widget _buildBeforeAfterShareCard(AppLocalizations l10n) {
    final r = widget.review;
    final origin = r.originPost!;
    final latest = r.latestPost!;

    return Container(
      color: _cardBg,
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'MY V EFFECT ${r.year}',
                style: GoogleFonts.orbitron(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: AppColors.accentGold,
                  letterSpacing: 1.4,
                ),
              ),
              if (r.evolutionDays > 0)
                Text(
                  '+${r.evolutionDays} DAYS',
                  style: GoogleFonts.orbitron(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: _cardText,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Row(
              children: [
                Expanded(child: _buildBeforeAfterTile('ORIGIN', origin, false)),
                const SizedBox(width: 8),
                Expanded(child: _buildBeforeAfterTile('NOW', latest, true)),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '${r.totalPosts} VICTORIES  •  ${r.maxStreakInYear}D MAX STREAK',
            textAlign: TextAlign.center,
            style: GoogleFonts.orbitron(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: _cardText,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 10),
          _buildShareFooter(),
        ],
      ),
    );
  }

  Widget _buildBeforeAfterTile(
    String tag,
    YearlyHighlightPost post,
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
            if (post.bestImageUrl != null)
              CachedNetworkImage(
                imageUrl: post.bestImageUrl!,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(color: _cardSurface),
                errorWidget: (_, __, ___) => Container(color: _cardSurface),
              ),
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
                  if (post.dateYmd != null)
                    Text(
                      post.dateYmd!,
                      style: GoogleFonts.outfit(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.accentGold,
                      ),
                    ),
                  Text(
                    post.taskName,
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

  Widget _buildShareFooter() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          'V EFFECT',
          style: GoogleFonts.outfit(
            fontSize: 12,
            fontWeight: FontWeight.w900,
            color: _cardText,
            letterSpacing: 3.0,
          ),
        ),
        Text(
          'v-effect.com',
          style: GoogleFonts.outfit(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: _cardMuted,
            letterSpacing: 0.8,
          ),
        ),
      ],
    );
  }
}
