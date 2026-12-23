import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/dev_blog_provider.dart';
import '../../providers/weekly_review_provider.dart';
import '../../providers/yearly_review_provider.dart';
import '../../widgets/v_rewind_banner.dart';
import '../../widgets/weekly_review_banner.dart';

import 'dev_blog_banner.dart';

class AnnouncementArea extends ConsumerWidget {
  final VoidCallback onOpenWeeklyReview;
  final void Function(int year)? onOpenVRewind;

  const AnnouncementArea({
    super.key,
    required this.onOpenWeeklyReview,
    this.onOpenVRewind,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isWeeklyReviewReadAsync = ref.watch(isWeeklyReviewReadProvider);
    final isWeeklyReviewRead = isWeeklyReviewReadAsync.value ?? false;
    final hasUnreadBlog = ref.watch(hasUnreadBlogProvider);
    final isWeekend = DateTime.now().weekday == DateTime.saturday ||
        DateTime.now().weekday == DateTime.sunday;

    // V-REWIND（年間振り返り）公開状態と未読チェック
    final rewindConfig = ref.watch(yearlyReviewConfigProvider);
    final isVRewindReadAsync =
        ref.watch(isYearlyReviewReadProvider(rewindConfig.year));
    final isVRewindRead = isVRewindReadAsync.value ?? false;

    final List<Widget> banners = [];

    // 期間限定イベントの V-REWIND を最優先表示（未読のあいだ）
    if (rewindConfig.enabled && !isVRewindRead && onOpenVRewind != null) {
      banners.add(
        VRewindBanner(
          year: rewindConfig.year,
          onTap: () => onOpenVRewind!(rewindConfig.year),
        ),
      );
    }

    if (hasUnreadBlog) {
      banners.add(const DevBlogBanner());
    }

    if (isWeekend && !isWeeklyReviewRead) {
      banners.add(
        SizedBox(
          height: 76,
          child: Center(
            child: WeeklyReviewBanner(onTap: onOpenWeeklyReview),
          ),
        ),
      );
    }

    if (banners.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < banners.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          banners[i],
        ],
      ],
    );
  }
}
