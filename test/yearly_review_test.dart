import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:v_effect/l10n/app_localizations.dart';
import 'package:v_effect/models/post.dart';
import 'package:v_effect/models/yearly_review.dart';
import 'package:v_effect/providers/dev_blog_provider.dart';
import 'package:v_effect/providers/weekly_review_provider.dart';
import 'package:v_effect/providers/yearly_review_provider.dart';
import 'package:v_effect/widgets/home/announcement_area.dart';
import 'package:v_effect/widgets/v_rewind_banner.dart';
import 'package:v_effect/widgets/v_rewind_loading_view.dart';

void main() {
  group('YearlyReview モデル & JSON ラウンドトリップ', () {
    test('フルデータのシリアライズ・デシリアライズが完全に一致する', () {
      const original = YearlyReview(
        year: 2026,
        uid: 'user_123',
        username: 'Renn',
        userHandle: 'rennlikeu',
        mode: 'full',
        isFinalized: true,
        totalPosts: 84,
        secretPostsCount: 5,
        publicPostsCount: 12,
        wearablePostsCount: 3,
        activeDays: 72,
        maxStreakInYear: 21,
        allTimeMaxStreak: 25,
        firstPostDate: '2026-01-04',
        heatmapDates: ['2026-01-04', '2026-01-05', '2026-12-20'],
        monthlyCounts: [6, 5, 7, 8, 6, 7, 5, 8, 7, 10, 8, 7],
        peakMonth: 10,
        peakMonthCount: 10,
        mostActiveDayOfWeek: 3,
        mostActiveDayCount: 18,
        goldenTimeRange: 'morning',
        triviaType: 'earliest_morning',
        triviaValue: '05:18',
        triviaMeta: '2026-06-12',
        topTasks: [
          YearlyTaskRank(name: '朝ラン', count: 40, sharePercent: 51),
          YearlyTaskRank(name: '筋トレ', count: 25, sharePercent: 32),
        ],
        categoryBreakdown: [
          YearlyCategoryShare(category: 'ワークアウト', count: 65, sharePercent: 82),
        ],
        originPost: YearlyHighlightPost(
          postId: 'p_origin',
          imageUrl: 'https://example.com/1.jpg',
          taskName: '朝ラン',
          dateYmd: '2026-01-04',
          reactionCount: 10,
        ),
        latestPost: YearlyHighlightPost(
          postId: 'p_latest',
          imageUrl: 'https://example.com/2.jpg',
          taskName: '朝ラン',
          dateYmd: '2026-12-20',
          reactionCount: 45,
        ),
        evolutionDays: 350,
        legendPost: YearlyHighlightPost(
          postId: 'p_legend',
          imageUrl: 'https://example.com/3.jpg',
          taskName: '朝ラン',
          caption: '10km完走！',
          dateYmd: '2026-10-15',
          reactionCount: 180,
          emojiCount: 5,
          topEmojis: ['👏', '👑'],
        ),
        mosaicImageUrls: [
          'https://example.com/1.jpg',
          'https://example.com/2.jpg',
        ],
        topBgm: YearlyBgmHighlight(
          title: 'Victory Anthem',
          artist: 'Artist X',
          previewUrl: 'https://example.com/audio.m4a',
          count: 14,
        ),
        topBgms: [
          YearlyBgmHighlight(
            title: 'Victory Anthem',
            artist: 'Artist X',
            previewUrl: 'https://example.com/audio.m4a',
            count: 14,
          ),
          YearlyBgmHighlight(
            title: 'Morning Spark',
            artist: 'Artist Y',
            previewUrl: 'https://example.com/audio2.m4a',
            count: 8,
          ),
        ],
        totalVFireReceived: 1200,
        totalEmojiReceived: 88,
        totalVFireSent: 950,
        biggestSupporter: YearlyFriendHighlight(
          uid: 'f_1',
          name: 'Yusuke',
          count: 420,
        ),
        topCheeree: YearlyFriendHighlight(
          uid: 'f_2',
          name: 'Ken',
          count: 310,
        ),
        rescueRevivedCount: 2,
        helpedRescueCount: 1,
        archetype: YearlyArchetype(
          id: 'iron_phoenix',
          titleEn: 'IRON PHOENIX',
          titleJa: '不屈の不死鳥',
          subtitleEn: 'No setback could extinguish your flame.',
          subtitleJa: '何度でも立ち上がり、炎を燃やし続けた不屈の魂。',
        ),
        aiNarrativeJa: '素晴らしい1年でした。',
        aiNarrativeEn: 'What an incredible year.',
        aiNextYearThemeJa: '2027年も朝ランを極める',
        aiNextYearThemeEn: 'Master morning runs in 2027',
        isAiGenerated: true,
        generatedAtMs: 1798000000000,
      );

      final restored = YearlyReview.fromJsonString(original.toJsonString());

      expect(restored.year, 2026);
      expect(restored.uid, 'user_123');
      expect(restored.totalPosts, 84);
      expect(restored.maxStreakInYear, 21);
      expect(restored.hasBeforeAfter, isTrue);
      expect(restored.hasLegendPost, isTrue);
      expect(restored.hasBonds, isTrue);
      expect(restored.topTasks.first.name, '朝ラン');
      expect(restored.biggestSupporter?.name, 'Yusuke');
      expect(restored.archetype.id, 'iron_phoenix');
      expect(restored.effectiveBgmList.length, 2);
      expect(restored.effectiveBgmList[1].title, 'Morning Spark');
      expect(restored.narrativeForLocale(true), '素晴らしい1年でした。');
      expect(restored.narrativeForLocale(false), 'What an incredible year.');
    });

    test('不正・欠損マップでも例外を出さず安全にフォールバックする', () {
      final broken = YearlyReview.fromMap({
        'year': 'not_a_number',
        'monthlyCounts': [1, 2],
        'topTasks': ['invalid_item'],
      });
      expect(broken.year, 2026);
      expect(broken.isZero, isTrue);
      expect(broken.monthlyCounts.length, 12);
    });
  });

  group('ローカルフォールバック集計ロジック（シークレット保護＆モード判定）', () {
    test('シークレット投稿のタスク名と写真はランキング・Before/After・モザイクから完全に除外される', () {
      final posts = [
        Post(
          id: 'secret_1',
          userId: 'u1',
          taskName: '秘密の特訓',
          imageUrl: 'https://example.com/secret.jpg',
          createdAt: DateTime(2026, 2, 10, 7, 30),
          expiresAt: DateTime(2026, 2, 11),
          reactionCount: 999,
          isSecret: true,
        ),
        Post(
          id: 'pub_1',
          userId: 'u1',
          taskName: '読書',
          imageUrl: 'https://example.com/book1.jpg',
          createdAt: DateTime(2026, 3, 1, 8, 0),
          expiresAt: DateTime(2026, 3, 2),
          reactionCount: 15,
        ),
        Post(
          id: 'pub_2',
          userId: 'u1',
          taskName: '読書',
          imageUrl: 'https://example.com/book2.jpg',
          createdAt: DateTime(2026, 11, 20, 8, 15),
          expiresAt: DateTime(2026, 11, 21),
          reactionCount: 60,
        ),
        // 対象年以外の投稿は無視される
        Post(
          id: 'prev_year',
          userId: 'u1',
          taskName: '2025のタスク',
          imageUrl: 'https://example.com/2025.jpg',
          createdAt: DateTime(2025, 12, 31, 22, 0),
          expiresAt: DateTime(2026, 1, 1),
        ),
      ];

      final review = aggregatePostsLocallyForFallback(
        uid: 'u1',
        year: 2026,
        username: 'Renn',
        userHandle: 'renn',
        allTimeMaxStreak: 5,
        posts: posts,
      );

      expect(review.totalPosts, 3);
      expect(review.secretPostsCount, 1);
      expect(review.isPrologue, isTrue);
      expect(review.topTasks.length, 1);
      expect(review.topTasks.first.name, '読書');
      expect(review.originPost?.postId, 'pub_1');
      expect(review.latestPost?.postId, 'pub_2');
      expect(review.legendPost?.postId, 'pub_2');
      expect(review.mosaicImageUrls.contains('https://example.com/secret.jpg'), isFalse);
      expect(review.hasBeforeAfter, isTrue);
    });
  });

  group('VRewindBanner & AnnouncementArea UI描画テスト', () {
    testWidgets('enabled=true かつ未読時に AnnouncementArea に MY V EFFECT 2026 バナーが表示されタップ可能',
        (tester) async {
      int? openedYear;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            yearlyReviewConfigProvider.overrideWithValue(
              const YearlyReviewConfig(enabled: true, year: 2026),
            ),
            isYearlyReviewReadProvider(2026).overrideWith((ref) async => false),
            isWeeklyReviewReadProvider.overrideWith((ref) async => true),
            hasUnreadBlogProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            locale: const Locale('ja'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const [Locale('ja'), Locale('en')],
            home: Scaffold(
              body: Stack(
                children: [
                  Positioned(
                    top: 60,
                    left: 12,
                    right: 12,
                    child: AnnouncementArea(
                      onOpenWeeklyReview: () {},
                      onOpenVRewind: (y) => openedYear = y,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(VRewindBanner), findsOneWidget);
      expect(find.text('MY V EFFECT 2026'), findsOneWidget);

      await tester.tap(find.byType(VRewindBanner));
      await tester.pump();
      expect(openedYear, 2026);
    });

    testWidgets('VRewindLoadingView がオーバーフローなく MY V EFFECT 2026 と進行メッセージを描画する',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          locale: Locale('ja'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: [Locale('ja'), Locale('en')],
          home: Scaffold(
            body: VRewindLoadingView(year: 2026),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('MY V EFFECT'), findsOneWidget);
      expect(find.text('2026'), findsOneWidget);
      expect(find.text('2026年の軌跡を集めています...'), findsOneWidget);

      // タイマー（VisibilityDetector の500msデバウンス含む）をクリーンに消化
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 600));
    });
  });
}
