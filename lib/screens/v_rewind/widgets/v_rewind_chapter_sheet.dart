import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../../../config/app_colors.dart';

/// チャプター一覧シートの各項目データ
class VRewindChapterEntry {
  final int index;
  final String title;
  final IconData icon;

  const VRewindChapterEntry({
    required this.index,
    required this.title,
    required this.icon,
  });
}

/// 好きなチャプターへ1タップでジャンプできるボトムシート（ライト・ダーク両対応）
class VRewindChapterSheet extends StatelessWidget {
  final int year;
  final int currentIndex;
  final List<VRewindChapterEntry> chapters;
  final ValueChanged<int> onSelectChapter;

  const VRewindChapterSheet({
    super.key,
    required this.year,
    required this.currentIndex,
    required this.chapters,
    required this.onSelectChapter,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.bgElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(
            color: AppColors.accentGold.withValues(alpha: 0.45),
            width: 1.2,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ドラッグハンドル
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Text(
                    'MY V EFFECT $year',
                    style: GoogleFonts.orbitron(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppColors.accentGold,
                      letterSpacing: 1.6,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    l10n.vRewindChaptersTitle,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: chapters.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, idx) {
                    final item = chapters[idx];
                    final isCurrent = item.index == currentIndex;
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        Navigator.pop(context);
                        onSelectChapter(item.index);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: isCurrent
                              ? AppColors.accentGold.withValues(
                                  alpha: AppColors.isDark ? 0.18 : 0.14,
                                )
                              : AppColors.bgSurface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isCurrent
                                ? AppColors.accentGold
                                : AppColors.border,
                            width: isCurrent ? 1.4 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Text(
                              (idx + 1).toString().padLeft(2, '0'),
                              style: GoogleFonts.orbitron(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: isCurrent
                                    ? AppColors.accentGold
                                    : AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Icon(
                              item.icon,
                              size: 18,
                              color: isCurrent
                                  ? AppColors.accentGold
                                  : AppColors.textPrimary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                item.title,
                                style: GoogleFonts.notoSansJp(
                                  fontSize: 14,
                                  fontWeight: isCurrent
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            if (isCurrent)
                              Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                                color: AppColors.accentGold,
                              ),
                          ],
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
  }
}
