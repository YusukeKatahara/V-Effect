import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../config/app_colors.dart';
import '../../../models/post.dart';
import '../../../models/quote.dart';
import '../../../widgets/v_badge_widget.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/vfire_provider.dart';
import 'rescue_speech_bubble.dart';
import 'top_runner_badge.dart';
import '../../../widgets/v_flame_icon.dart';

/// フィード画面に表示される各投稿のカード型UIコンポーネント。
class FeedCard extends StatelessWidget {
  const FeedCard({
    super.key,
    required this.post,
    required this.username,
    this.userPhotoUrl,
    this.userBadgeUrl,
    this.userBadgeAnimation,
    required this.dimAlpha,
    required this.onReaction,
    required this.isTop,
    required this.tierColor,
    this.onProfileTap,
    this.onOptionsTap,
    this.isTopRunner = false,
  });

  final Post post;
  final String username;
  final String? userPhotoUrl;
  final String? userBadgeUrl;
  final String? userBadgeAnimation;
  final double dimAlpha;
  final void Function({String? emoji}) onReaction;
  final bool isTop;
  final Color tierColor;
  final VoidCallback? onProfileTap;
  final VoidCallback? onOptionsTap;
  final bool isTopRunner;

  @override
  Widget build(BuildContext context) {
    final isSecretPost = post.isSecret;
    
    final locale = Localizations.localeOf(context).languageCode;
    final quotes = Quote.getQuotes(locale);
    final quoteIndex = isSecretPost && quotes.isNotEmpty ? (post.id.hashCode.abs() % quotes.length) : 0;
    final randomQuote = isSecretPost && quotes.isNotEmpty ? quotes[quoteIndex] : null;
    final quoteText = randomQuote != null
        ? (locale == 'en' ? '“${randomQuote.text}”' : '「${randomQuote.text}」')
        : '';
    final quoteAuthor = randomQuote != null ? '- ${randomQuote.author}' : '';

    final cardWidget = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.6),
            blurRadius: 30,
            offset: const Offset(0, 15),
          ),
          if (isTop)
            BoxShadow(
              color: AppColors.accentGold.withValues(alpha: 0.15),
              blurRadius: 40,
              spreadRadius: 2,
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 背景色 (白枠対策で内側に移動)
            Container(color: AppColors.grey15),

            // 写真 (RepaintBoundary + CachedNetworkImage)
            RepaintBoundary(
              child: post.imageUrl != null
                  ? SizedBox.expand(
                      child: isSecretPost
                          ? ImageFiltered(
                              imageFilter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                              child: CachedNetworkImage(
                                imageUrl: post.thumbnailUrl ?? post.imageUrl!,
                                fit: BoxFit.cover,
                                alignment: Alignment.center,
                                memCacheWidth: 150,
                                placeholder: (ctx, url) => Container(color: AppColors.grey10),
                                errorWidget: (ctx, url, error) => Container(color: AppColors.grey10),
                              ),
                            )
                          : CachedNetworkImage(
                              imageUrl: post.imageUrl!,
                              fit: BoxFit.cover,
                              alignment: Alignment.center,
                              memCacheWidth: 1080,
                              memCacheHeight: 1920,
                              placeholder: (ctx, url) => post.thumbnailUrl != null
                                  ? Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        CachedNetworkImage(
                                          imageUrl: post.thumbnailUrl!,
                                          fit: BoxFit.cover,
                                          memCacheWidth: 150,
                                        ),
                                        BackdropFilter(
                                          filter: ImageFilter.blur(sigmaX: 10.0, sigmaY: 10.0),
                                          child: Container(color: Colors.black.withValues(alpha: 0.1)),
                                        ),
                                      ],
                                    )
                                  : Container(
                                      color: AppColors.grey10,
                                      child: Center(
                                        child: CircularProgressIndicator(
                                          color: AppColors.accentGold,
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    ),
                              errorWidget: (ctx, url, error) => Center(
                                child: Icon(
                                  Icons.broken_image,
                                  color: AppColors.grey30,
                                  size: 40,
                                ),
                              ),
                            ),
                    )
                  : Container(
                      color: AppColors.grey10,
                      child: Center(
                        child: Icon(
                          Icons.image,
                          color: AppColors.grey30,
                          size: 60,
                        ),
                      ),
                    ),
            ),

            // シークレットタスク用のブランドロゴオーバーレイ
            if (isSecretPost)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 90,
                      height: 90,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.accentGold.withValues(alpha: 0.3),
                            blurRadius: 20,
                            spreadRadius: 2,
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.5),
                            blurRadius: 10,
                            offset: const Offset(0, 5),
                          ),
                        ],
                        border: Border.all(
                          color: AppColors.accentGold.withValues(alpha: 0.6),
                          width: 1.5,
                        ),
                      ),
                      child: ClipOval(
                        child: Image.asset(
                          'assets/icon/splash_logo.png',
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (randomQuote != null) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Text(
                          quoteText,
                          textAlign: TextAlign.center,
                          style: locale == 'ja'
                              ? GoogleFonts.notoSansJp(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.pureWhite,
                                  height: 1.5,
                                  shadows: [
                                    Shadow(
                                      color: Colors.black.withValues(alpha: 0.8),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                )
                              : GoogleFonts.outfit(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.pureWhite,
                                  height: 1.5,
                                  shadows: [
                                    Shadow(
                                      color: Colors.black.withValues(alpha: 0.8),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        quoteAuthor,
                        textAlign: TextAlign.center,
                        style: locale == 'ja'
                            ? GoogleFonts.notoSansJp(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: AppColors.accentGold.withValues(alpha: 0.9),
                                shadows: [
                                  Shadow(
                                    color: Colors.black.withValues(alpha: 0.8),
                                    blurRadius: 6,
                                    offset: const Offset(0, 1),
                                  ),
                                ],
                              )
                            : GoogleFonts.outfit(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: AppColors.accentGold.withValues(alpha: 0.9),
                                shadows: [
                                  Shadow(
                                    color: Colors.black.withValues(alpha: 0.8),
                                    blurRadius: 6,
                                    offset: const Offset(0, 1),
                                  ),
                                ],
                              ),
                      ),
                    ],
                  ],
                ),
              ),

            // ウェアラブル撮影ソースのマイクロバッジ（POV / V-CARD / INSTANT）
            if (!isSecretPost &&
                (post.captureSource == Post.sourceMetaGlasses ||
                    post.captureSource == Post.sourceAppleWatchVCard ||
                    post.captureSource == Post.sourceShortcut))
              Positioned(
                top: 16,
                left: 16,
                child: _buildCaptureSourceBadge(post.captureSource!),
              ),

            // 三点リーダーボタン
            Positioned(
              top: 14,
              right: 10,
              child: IconButton(
                icon: Icon(Icons.more_horiz_rounded, color: AppColors.pureWhite),
                onPressed: onOptionsTap,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: 0.2),
                  padding: const EdgeInsets.all(8),
                ),
              ),
            ),

            // グラデーションオーバーレイ（下部を暗くしてテキストを読みやすく）
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              height: 250,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.9),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),

            // ユーザー情報とタスク情報 (Zenly-style Thought Bubble / Content Floor)
            Positioned(
              bottom: 60, // ピルバーの上に美しく寄り添う引き締まった基準線
              left: 20,
              right: 16,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // IG Reels style
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Avatar + Username (triggers profile tap)
                        GestureDetector(
                          onTap: onProfileTap,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              CircleAvatar(
                                radius: 16,
                                backgroundColor: AppColors.grey20,
                                backgroundImage: userPhotoUrl != null
                                    ? ResizeImage(
                                        CachedNetworkImageProvider(userPhotoUrl!),
                                        width: 120)
                                    : null,
                                child: userPhotoUrl == null
                                    ? Text(
                                        username[0].toUpperCase(),
                                        style: TextStyle(
                                          color: AppColors.pureWhite,
                                          fontSize: 12,
                                        ),
                                      )
                                    : null,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                username,
                                textAlign: TextAlign.left,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.pureWhite,
                                  letterSpacing: 0.5,
                                  shadows: [
                                    Shadow(
                                      color: Colors.black54,
                                      blurRadius: 4,
                                      offset: Offset(0, 1),
                                    ),
                                  ],
                                ),
                              ),
                              if (userBadgeUrl != null && userBadgeUrl!.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                VBadgeWidget(
                                  imageUrl: userBadgeUrl,
                                  animationType: userBadgeAnimation ?? 'none',
                                  size: 14,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (post.caption != null && post.caption!.isNotEmpty && !isSecretPost) ...[
                          const SizedBox(height: 8),
                          // Caption (no tap handler — not a profile link)
                          Text(
                            post.caption!,
                            style: TextStyle(
                              color: AppColors.pureWhite,
                              fontSize: 15,
                              fontWeight: FontWeight.w400,
                              height: 1.3,
                              shadows: [
                                Shadow(
                                  color: Colors.black54,
                                  blurRadius: 4,
                                  offset: Offset(0, 1),
                                ),
                              ],
                            ),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),

                  // リアクションボタン: [アバター] [＋/チェック] [🔥]
                  if (isTop)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // V Fire ボタン＋カウント（表示専用 - Instagramスタイル）
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onReaction(),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 48,
                                height: 48,
                                child: Center(
                                  child: VFlameIcon(
                                    size: 30,
                                    isGlowing: true,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 2),
                              SizedBox(
                                height: 16,
                                child: Consumer(
                                  builder: (context, ref, _) {
                                    final count = ref.watch(vfireProvider.select((state) => state.getAdjustedReactionCount(post)));
                                    return Text(
                                      '$count',
                                      style: GoogleFonts.outfit(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.pureWhite,
                                        shadows: const [
                                          Shadow(
                                            color: Color(0x80000000),
                                            blurRadius: 6,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),

            // 暗幕レイヤー（奥にあるカードを暗くする）
            if (dimAlpha > 0)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: dimAlpha),
                ),
              ),

            // 最前面にボーダーを配置してアンチエイリアスの隙間(白枠)を隠す
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: isTop
                          ? AppColors.accentGold.withValues(alpha: 0.8)
                          : tierColor.withValues(alpha: 0.1),
                      width: isTop ? 1.5 : 0.5,
                      strokeAlign: BorderSide.strokeAlignInside,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        cardWidget,
        if (post.isRescuePost)
          Positioned(
            top: -44,
            left: 20,
            child: Consumer(
              builder: (context, ref, _) {
                final count = ref.watch(vfireProvider.select((state) => state.getAdjustedReactionCount(post)));
                return RescueSpeechBubble(
                  postId: post.id,
                  currentCount: count,
                );
              },
            ),
          ),
        if (isTopRunner)
          const Positioned(
            top: 16,
            right: 16,
            child: TopRunnerBadge(),
          ),
      ],
    );
  }

  /// Metaグラス / Apple Watch / ショートカット撮影を示す控えめなマイクロバッジ
  Widget _buildCaptureSourceBadge(String captureSource) {
    final String label;
    final IconData icon;
    switch (captureSource) {
      case Post.sourceMetaGlasses:
        label = 'POV';
        icon = Icons.visibility_rounded;
        break;
      case Post.sourceAppleWatchVCard:
        label = 'V-CARD';
        icon = Icons.watch_rounded;
        break;
      default:
        label = 'INSTANT';
        icon = Icons.bolt_rounded;
        break;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: AppColors.accentGold.withValues(alpha: 0.45),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12, color: AppColors.accentGold),
              const SizedBox(width: 4),
              Text(
                label,
                style: GoogleFonts.outfit(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: AppColors.pureWhite,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
