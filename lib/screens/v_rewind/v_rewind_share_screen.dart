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
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../../config/app_colors.dart';
import '../../models/yearly_review.dart';
import '../../providers/service_providers.dart';
import 'widgets/v_rewind_share_cards.dart';

export 'widgets/v_rewind_share_cards.dart' show VRewindShareTemplate;

/// MY V EFFECT 2026 次世代シェアスタジオ 2.0
///
/// - 全6テンプレート（総合 / レシート / 称号カード / 写真重ね / V-WALL / 成長比較）
/// - プライバシー配慮の「@ID 表示 ON/OFF」トグル
/// - アスペクト比切替（9:16 ストーリーズ ⇄ 4:5 X・フィード）
/// - カードテーマ切替（DARK / LIGHT）
/// - カード内写真の1タップ差し替え（2026年公開写真候補＋カメラロール選択対応）
class VRewindShareScreen extends ConsumerStatefulWidget {
  final YearlyReview review;
  final VRewindShareTemplate? initialTemplate;

  const VRewindShareScreen({
    super.key,
    required this.review,
    this.initialTemplate,
  });

  @override
  ConsumerState<VRewindShareScreen> createState() => _VRewindShareScreenState();
}

class _VRewindShareScreenState extends ConsumerState<VRewindShareScreen> {
  late final List<VRewindShareTemplate> _templates;
  late final PageController _pageController;
  final Map<VRewindShareTemplate, GlobalKey> _boundaryKeys = {};

  int _selectedIndex = 0;
  bool _isLightCard = false;
  bool _showUserHandle = true;
  VRewindShareAspect _aspect = VRewindShareAspect.story9x16;
  bool _isExporting = false;

  // ユーザーが差し替えた写真の上書き状態
  String? _overlayPhotoUrl;
  String? _overlayLocalFilePath;
  late List<String> _vWallPhotos;
  String? _beforePhotoUrl;
  String? _afterPhotoUrl;

  @override
  void initState() {
    super.initState();
    final r = widget.review;
    final hasAnyPhoto = r.effectiveFlashbackPhotos.isNotEmpty ||
        r.legendPost?.bestImageUrl != null ||
        r.latestPost?.bestImageUrl != null;

    _templates = [
      VRewindShareTemplate.summary,
      VRewindShareTemplate.receipt,
      VRewindShareTemplate.archetype,
      if (hasAnyPhoto) VRewindShareTemplate.photoOverlay,
      if (r.effectiveFlashbackPhotos.length >= 2) VRewindShareTemplate.vWall,
      if (r.hasBeforeAfter) VRewindShareTemplate.beforeAfter,
    ];

    for (final t in _templates) {
      _boundaryKeys[t] = GlobalKey();
    }

    // 初期テンプレートが指定されており利用可能なら該当ページを開く
    if (widget.initialTemplate != null) {
      final idx = _templates.indexOf(widget.initialTemplate!);
      if (idx >= 0) _selectedIndex = idx;
    }

    _pageController = PageController(
      initialPage: _selectedIndex,
      viewportFraction: 0.86,
    );

    // 初期写真のセットアップ
    _overlayPhotoUrl = r.legendPost?.bestImageUrl ??
        r.latestPost?.bestImageUrl ??
        (r.effectiveFlashbackPhotos.isNotEmpty
            ? r.effectiveFlashbackPhotos.last.bestImageUrl
            : null);

    _vWallPhotos = r.effectiveFlashbackPhotos
        .map((p) => p.thumbnailUrl ?? p.bestImageUrl)
        .where((u) => u.isNotEmpty)
        .toList();
    if (_vWallPhotos.length < 2) {
      _vWallPhotos = List<String>.from(r.mosaicImageUrls);
    }

    _beforePhotoUrl = r.originPost?.bestImageUrl;
    _afterPhotoUrl = r.latestPost?.bestImageUrl;
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  bool get _isCurrentTemplatePhotoEditable {
    final t = _templates[_selectedIndex];
    return t == VRewindShareTemplate.photoOverlay ||
        t == VRewindShareTemplate.vWall ||
        t == VRewindShareTemplate.beforeAfter;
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
              platform: 'v_rewind_${_templates[_selectedIndex].name}_${_aspect.name}',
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

  /// 2026年の公開写真候補（またはカメラロール）から差し替え写真を選択するボトムシート
  Future<void> _openPhotoSwapSheet({
    required ValueChanged<String> onSelectUrl,
    VoidCallback? onPickGallery,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final candidates = <String>{
      ...widget.review.effectiveFlashbackPhotos.map((p) => p.bestImageUrl),
      ...widget.review.mosaicImageUrls,
      if (widget.review.originPost?.bestImageUrl != null)
        widget.review.originPost!.bestImageUrl!,
      if (widget.review.latestPost?.bestImageUrl != null)
        widget.review.latestPost!.bestImageUrl!,
      if (widget.review.legendPost?.bestImageUrl != null)
        widget.review.legendPost!.bestImageUrl!,
    }.where((u) => u.isNotEmpty).toList();

    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.62,
          ),
          decoration: BoxDecoration(
            color: AppColors.bgElevated,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(
              top: BorderSide(
                color: AppColors.accentGold.withValues(alpha: 0.45),
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.vRewindShareSwapPhotoTitle,
                          style: GoogleFonts.notoSansJp(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      if (onPickGallery != null && !kIsWeb)
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetCtx);
                            onPickGallery();
                          },
                          icon: Icon(
                            Icons.photo_library_outlined,
                            size: 16,
                            color: AppColors.accentGold,
                          ),
                          label: Text(
                            l10n.vRewindSharePickFromGallery,
                            style: GoogleFonts.notoSansJp(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.accentGold,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: GridView.builder(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 0.78,
                      ),
                      itemCount: candidates.length,
                      itemBuilder: (context, idx) {
                        final url = candidates[idx];
                        return GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            Navigator.pop(sheetCtx);
                            onSelectUrl(url);
                          },
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: CachedNetworkImage(
                              imageUrl: url,
                              fit: BoxFit.cover,
                              placeholder: (_, __) =>
                                  Container(color: AppColors.bgSurface),
                              errorWidget: (_, __, ___) =>
                                  Container(color: AppColors.bgSurface),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _pickOverlayFromGallery() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 90,
      );
      if (picked != null && mounted) {
        setState(() {
          _overlayLocalFilePath = picked.path;
        });
      }
    } catch (e) {
      debugPrint('[V-REWIND Share] Gallery pick skipped: $e');
    }
  }

  String _templateLabel(VRewindShareTemplate t, AppLocalizations l10n) {
    switch (t) {
      case VRewindShareTemplate.summary:
        return l10n.vRewindCardSummary;
      case VRewindShareTemplate.receipt:
        return l10n.vRewindCardReceipt;
      case VRewindShareTemplate.archetype:
        return l10n.vRewindCardArchetype;
      case VRewindShareTemplate.photoOverlay:
        return l10n.vRewindCardPhotoOverlay;
      case VRewindShareTemplate.vWall:
        return l10n.vRewindCardVWall;
      case VRewindShareTemplate.beforeAfter:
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
          icon: Icon(
            Icons.arrow_back_ios_new_rounded,
            color: AppColors.textPrimary,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          l10n.vRewindShareStudioTitle,
          style: GoogleFonts.notoSansJp(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w800,
            fontSize: 15.5,
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Column(
          children: [
            // 1. テンプレート選択ピル（横スクロール対応で6種が綺麗に収まる）
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _templates.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (context, idx) {
                  final active = idx == _selectedIndex;
                  return GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _pageController.animateToPage(
                        idx,
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeOutCubic,
                      );
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      decoration: BoxDecoration(
                        color: active
                            ? AppColors.accentGold
                            : AppColors.bgElevated,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: active ? AppColors.accentGold : AppColors.border,
                        ),
                      ),
                      child: Text(
                        _templateLabel(_templates[idx], l10n),
                        style: GoogleFonts.notoSansJp(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: active
                              ? AppColors.pureBlack
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            const SizedBox(height: 10),

            // 2. カスタマイズバー（DARK/LIGHT・9:16/4:5・@IDプライバシー切替）
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  _buildControlChip(
                    icon: _isLightCard
                        ? Icons.light_mode_rounded
                        : Icons.dark_mode_rounded,
                    label: _isLightCard ? 'LIGHT' : 'DARK',
                    active: true,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _isLightCard = !_isLightCard);
                    },
                  ),
                  _buildControlChip(
                    icon: Icons.aspect_ratio_rounded,
                    label: _aspect.label,
                    active: true,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _aspect = _aspect == VRewindShareAspect.story9x16
                            ? VRewindShareAspect.feed4x5
                            : VRewindShareAspect.story9x16;
                      });
                    },
                  ),
                  if (widget.review.userHandle.isNotEmpty)
                    _buildControlChip(
                      icon: _showUserHandle
                          ? Icons.alternate_email_rounded
                          : Icons.visibility_off_outlined,
                      label: l10n.vRewindShareShowId,
                      active: _showUserHandle,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _showUserHandle = !_showUserHandle);
                      },
                    ),
                ],
              ),
            ),

            const SizedBox(height: 6),

            // 3. カードプレビュー PageView（9:16 ⇄ 4:5 動的切替）
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _templates.length,
                onPageChanged: (idx) => setState(() => _selectedIndex = idx),
                itemBuilder: (context, idx) {
                  final template = _templates[idx];
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: AspectRatio(
                        aspectRatio: _aspect.ratio,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: RepaintBoundary(
                            key: _boundaryKeys[template],
                            child: VRewindShareCardCanvas(
                              review: widget.review,
                              template: template,
                              isLightCard: _isLightCard,
                              showUserHandle: _showUserHandle,
                              aspect: _aspect,
                              overlayPhotoUrl: _overlayPhotoUrl,
                              overlayLocalFilePath: _overlayLocalFilePath,
                              vWallPhotos: _vWallPhotos,
                              beforePhotoUrl: _beforePhotoUrl,
                              afterPhotoUrl: _afterPhotoUrl,
                              onTapOverlayPhoto: () => _openPhotoSwapSheet(
                                onSelectUrl: (url) => setState(() {
                                  _overlayPhotoUrl = url;
                                  _overlayLocalFilePath = null;
                                }),
                                onPickGallery: _pickOverlayFromGallery,
                              ),
                              onTapVWallTile: (tileIdx) => _openPhotoSwapSheet(
                                onSelectUrl: (url) => setState(() {
                                  if (tileIdx >= 0 &&
                                      tileIdx < _vWallPhotos.length) {
                                    _vWallPhotos[tileIdx] = url;
                                  }
                                }),
                              ),
                              onTapBeforePhoto: () => _openPhotoSwapSheet(
                                onSelectUrl: (url) =>
                                    setState(() => _beforePhotoUrl = url),
                              ),
                              onTapAfterPhoto: () => _openPhotoSwapSheet(
                                onSelectUrl: (url) =>
                                    setState(() => _afterPhotoUrl = url),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            // 写真タップ入替の控えめなガイド（書き出しPNGの外側に配置）
            if (_isCurrentTemplatePhotoEditable)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.swap_horiz_rounded,
                      size: 14,
                      color: AppColors.accentGold,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      l10n.vRewindShareTapPhotoHint,
                      style: GoogleFonts.notoSansJp(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),

            // 4. 下部アクション（保存 ＆ SNSシェア）
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              child: Row(
                children: [
                  if (!kIsWeb) ...[
                    SizedBox(
                      height: 54,
                      child: OutlinedButton(
                        onPressed:
                            _isExporting ? null : _saveCurrentCardToGallery,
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
                            : const Icon(
                                Icons.ios_share_rounded,
                                color: Colors.black,
                              ),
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

  Widget _buildControlChip({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? AppColors.accentGold.withValues(alpha: AppColors.isDark ? 0.14 : 0.12)
              : AppColors.bgElevated,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active
                ? AppColors.accentGold.withValues(alpha: 0.6)
                : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: active ? AppColors.accentGold : AppColors.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: GoogleFonts.notoSansJp(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: active ? AppColors.textPrimary : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
