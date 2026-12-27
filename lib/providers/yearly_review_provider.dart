import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/post.dart';
import '../models/yearly_review.dart';
import '../services/force_update_service.dart';
import '../services/post_service.dart';

/// V-REWIND の公開設定（Firebase Remote Config で無審査制御）
class YearlyReviewConfig {
  final bool enabled;
  final int year;

  const YearlyReviewConfig({
    required this.enabled,
    required this.year,
  });
}

/// Remote Config から V-REWIND の公開ON/OFFと対象年を取得する Provider
///
/// 本番（Release）では Remote Config の `yearly_review_enabled == true` のときだけ表示されます。
/// デバッグビルド（開発テスト中）では動作確認しやすいよう常に有効として扱います。
/// `ForceUpdateService.instance.configRevision` を監視しているため、
/// アプリ起動直後に非同期で Remote Config の取得が完了した瞬間に UI が自動で再描画されます。
final yearlyReviewConfigProvider = Provider<YearlyReviewConfig>((ref) {
  void onRemoteConfigUpdated() {
    ref.invalidateSelf();
  }

  final revisionNotifier = ForceUpdateService.instance.configRevision;
  revisionNotifier.addListener(onRemoteConfigUpdated);
  ref.onDispose(() {
    revisionNotifier.removeListener(onRemoteConfigUpdated);
  });

  try {
    final rc = FirebaseRemoteConfig.instance;
    final remoteEnabled = rc.getBool('yearly_review_enabled');
    final rawYear = rc.getInt('yearly_review_year');
    final year = (rawYear >= 2024 && rawYear <= 2035) ? rawYear : 2026;
    debugPrint(
      '[V-REWIND] Config evaluated (rev=${revisionNotifier.value}): '
      'kDebugMode=$kDebugMode, remoteEnabled=$remoteEnabled, year=$year',
    );
    return YearlyReviewConfig(
      enabled: kDebugMode ? true : remoteEnabled,
      year: year,
    );
  } catch (e) {
    debugPrint('[V-REWIND] RemoteConfig read fallback: $e');
    return YearlyReviewConfig(enabled: kDebugMode, year: 2026);
  }
});

/// 指定年の V-REWIND をすでに一度開いたか（既読状態）を管理する Provider
final isYearlyReviewReadProvider =
    FutureProvider.family<bool, int>((ref, year) async {
  final prefs = await SharedPreferences.getInstance();
  final uid = FirebaseAuth.instance.currentUser?.uid ?? 'guest';
  return prefs.getBool('v_rewind_read_${uid}_$year') ?? false;
});

/// V-REWIND を既読状態に更新するヘルパー関数
Future<void> markYearlyReviewAsRead(WidgetRef ref, int year) async {
  final prefs = await SharedPreferences.getInstance();
  final uid = FirebaseAuth.instance.currentUser?.uid ?? 'guest';
  await prefs.setBool('v_rewind_read_${uid}_$year', true);
  ref.invalidate(isYearlyReviewReadProvider(year));
}

/// V-REWIND（年間振り返り）データを3層キャッシュで高速・低コストに取得する Provider
///
/// 第1層: SharedPreferences（0 Firestore Read）
/// 第2層: Firestore `users/{uid}/yearly_reviews/{year}`（1 Firestore Read）
/// 第3層: Cloud Functions `getYearlyReview`（初回生成 / 年明け確定アップデート時のみ）
/// 保険 : Functions 未デプロイ時などでもクライアント側でフォールバック集計
final yearlyReviewProvider =
    FutureProvider.autoDispose.family<YearlyReview, int>((ref, year) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) {
    return YearlyReview(year: year, uid: '');
  }
  final uid = user.uid;
  final now = DateTime.now();
  final isAfterYearEnd = now.year > year;
  final prefs = await SharedPreferences.getInstance();
  final localCacheKey = 'v_rewind_cache_${uid}_$year';

  // ── 第1層: 端末ローカルキャッシュ確認（Firestore Read 0回）──
  try {
    final cachedStr = prefs.getString(localCacheKey);
    if (cachedStr != null && cachedStr.isNotEmpty) {
      final cached = YearlyReview.fromJsonString(cachedStr);
      final isSchemaLatest = cached.schemaVersion >= YearlyReview.currentSchemaVersion;
      final isFreshEnough = isSchemaLatest &&
          (cached.isFinalized ||
              (!isAfterYearEnd &&
                  now.millisecondsSinceEpoch - cached.generatedAtMs <
                      const Duration(hours: 6).inMilliseconds));
      if (cached.uid == uid && cached.year == year && isFreshEnough) {
        return cached;
      }
    }
  } catch (e) {
    debugPrint('[V-REWIND] Local cache parse skipped: $e');
  }

  // ── 第2層: Firestore の1ドキュメントキャッシュを確認（1 Read）──
  try {
    final docSnap = await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('yearly_reviews')
        .doc('$year')
        .get();

    if (docSnap.exists && docSnap.data() != null) {
      final fromFirestore = YearlyReview.fromMap(docSnap.data()!);
      final needsFinalization = !fromFirestore.isFinalized && isAfterYearEnd;
      final needsSchemaUpgrade =
          fromFirestore.schemaVersion < YearlyReview.currentSchemaVersion;
      if (!needsFinalization && !needsSchemaUpgrade) {
        await prefs.setString(localCacheKey, fromFirestore.toJsonString());
        return fromFirestore;
      }
    }
  } catch (e) {
    // 権限や一時的な通信エラー時は第3層の Callable にフォールバック
    debugPrint('[V-REWIND] Firestore cache lookup skipped: $e');
  }

  // ── 第3層: Cloud Functions `getYearlyReview` で初回生成＆キャッシュ保存 ──
  try {
    final callable = FirebaseFunctions.instance.httpsCallable(
      'getYearlyReview',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 45)),
    );
    final res = await callable.call({
      'year': year,
      'tzOffsetMinutes': now.timeZoneOffset.inMinutes,
    });

    if (res.data != null && res.data is Map) {
      final rawMap = <String, dynamic>{};
      (res.data as Map).forEach((k, v) {
        if (k != null) rawMap[k.toString()] = v;
      });
      final review = YearlyReview.fromMap(rawMap);
      await prefs.setString(localCacheKey, review.toJsonString());
      return review;
    }
  } catch (e) {
    debugPrint('[V-REWIND] Callable getYearlyReview failed, using client fallback: $e');
  }

  // ── 安全フォールバック（Functions 未デプロイ環境やオフライン時の保険）──
  final fallback = await buildClientFallbackYearlyReview(uid: uid, year: year);
  return fallback;
});

/// Cloud Functions が未デプロイ・通信不可の場合でも画面が崩れないよう、
/// 自分の過去投稿からローカルで安全に集計するフォールバック関数
Future<YearlyReview> buildClientFallbackYearlyReview({
  required String uid,
  required int year,
}) async {
  final posts = await PostService.instance.getAllMyPastPosts();
  final userDoc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
  final userData = userDoc.data() ?? {};

  return aggregatePostsLocallyForFallback(
    uid: uid,
    year: year,
    username: (userData['displayName'] ?? userData['username'] ?? '').toString(),
    userHandle: (userData['userId'] ?? userData['username'] ?? '').toString(),
    allTimeMaxStreak: (userData['maxStreak'] as num?)?.toInt() ?? 0,
    posts: posts,
  );
}

/// テスト可能な純粋ローカルフォールバック集計関数
YearlyReview aggregatePostsLocallyForFallback({
  required String uid,
  required int year,
  required String username,
  required String userHandle,
  required int allTimeMaxStreak,
  required List<Post> posts,
}) {
  final yearPosts = posts.where((p) => p.createdAt.year == year).toList()
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  final totalPosts = yearPosts.length;
  final mode = totalPosts == 0 ? 'zero' : (totalPosts < 10 ? 'prologue' : 'full');

  final heatmapSet = <String>{};
  final monthlyCounts = List<int>.filled(12, 0);
  final weekdayCounts = <int, int>{for (int i = 1; i <= 7; i++) i: 0};
  final timeRangeCounts = <String, int>{
    'morning': 0,
    'afternoon': 0,
    'evening': 0,
    'lateNight': 0,
  };

  int secretPostsCount = 0;
  int publicPostsCount = 0;
  int totalVFireReceived = 0;
  int totalEmojiReceived = 0;

  final nonSecretPosts = <Post>[];
  final taskCounts = <String, int>{};
  final h1TaskCounts = <String, int>{};
  final h2TaskCounts = <String, int>{};
  final bgmCounts = <String, YearlyBgmHighlight>{};
  final postsPerDay = <String, int>{};
  final cheerEmojiCounts = <String, int>{};
  int? earliestMins;
  String? earliestTime;
  String? earliestDate;
  int? latestNightScore;
  String? latestNightTime;
  String? latestNightDate;

  for (final p in yearPosts) {
    final dt = p.createdAt;
    final ymd =
        '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    heatmapSet.add(ymd);
    postsPerDay[ymd] = (postsPerDay[ymd] ?? 0) + 1;
    monthlyCounts[dt.month - 1] += 1;
    weekdayCounts[dt.weekday] = (weekdayCounts[dt.weekday] ?? 0) + 1;

    final h = dt.hour;
    final hm = '${h.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    if (h >= 4 && h < 12) {
      final mins = h * 60 + dt.minute;
      if (earliestMins == null || mins < earliestMins) {
        earliestMins = mins;
        earliestTime = hm;
        earliestDate = ymd;
      }
    }
    if (h >= 22 || h < 4) {
      final score = h >= 22 ? (h - 22) * 60 + dt.minute : (h + 2) * 60 + dt.minute;
      if (latestNightScore == null || score > latestNightScore) {
        latestNightScore = score;
        latestNightTime = hm;
        latestNightDate = ymd;
      }
    }

    if (h >= 5 && h < 12) {
      timeRangeCounts['morning'] = timeRangeCounts['morning']! + 1;
    } else if (h >= 12 && h < 18) {
      timeRangeCounts['afternoon'] = timeRangeCounts['afternoon']! + 1;
    } else if (h >= 18 && h < 24) {
      timeRangeCounts['evening'] = timeRangeCounts['evening']! + 1;
    } else {
      timeRangeCounts['lateNight'] = timeRangeCounts['lateNight']! + 1;
    }

    if (p.isSecret) {
      secretPostsCount += 1;
    } else {
      nonSecretPosts.add(p);
      final tName = p.taskName.trim();
      if (tName.isNotEmpty) {
        taskCounts[tName] = (taskCounts[tName] ?? 0) + 1;
        if (dt.month <= 6) {
          h1TaskCounts[tName] = (h1TaskCounts[tName] ?? 0) + 1;
        } else {
          h2TaskCounts[tName] = (h2TaskCounts[tName] ?? 0) + 1;
        }
      }
      if (p.bgmTitle != null && p.bgmUrl != null && p.bgmUrl!.isNotEmpty) {
        final key = '${p.bgmTitle}__${p.bgmArtist ?? ''}';
        final prev = bgmCounts[key];
        bgmCounts[key] = YearlyBgmHighlight(
          title: p.bgmTitle!,
          artist: p.bgmArtist ?? '',
          previewUrl: p.bgmUrl!,
          artworkUrl: p.bgmArtworkUrl,
          count: (prev?.count ?? 0) + 1,
        );
      }
    }

    if (p.isPublic) publicPostsCount += 1;
    totalVFireReceived += p.reactionCount;
    final emojiCount = p.userReactions.values.where((v) => v != '🔥').length;
    totalEmojiReceived +=
        emojiCount > p.emojiReactedUserIds.length ? emojiCount : p.emojiReactedUserIds.length;
    for (final v in p.userReactions.values) {
      final trimmed = v.trim();
      if (trimmed.isNotEmpty && trimmed != '🔥') {
        cheerEmojiCounts[trimmed] = (cheerEmojiCounts[trimmed] ?? 0) + 1;
      }
    }
  }

  final heatmapDates = heatmapSet.toList()..sort();

  // 最長ストリーク計算
  int maxStreakInYear = 0;
  if (heatmapDates.isNotEmpty) {
    maxStreakInYear = 1;
    int current = 1;
    for (int i = 1; i < heatmapDates.length; i++) {
      final prev = DateTime.parse(heatmapDates[i - 1]);
      final curr = DateTime.parse(heatmapDates[i]);
      if (curr.difference(prev).inDays == 1) {
        current += 1;
        if (current > maxStreakInYear) maxStreakInYear = current;
      } else {
        current = 1;
      }
    }
  }

  int peakMonth = 0;
  int peakMonthCount = 0;
  for (int i = 0; i < 12; i++) {
    if (monthlyCounts[i] > peakMonthCount) {
      peakMonthCount = monthlyCounts[i];
      peakMonth = i + 1;
    }
  }

  int mostActiveDayOfWeek = 0;
  int mostActiveDayCount = 0;
  weekdayCounts.forEach((k, v) {
    if (v > mostActiveDayCount) {
      mostActiveDayCount = v;
      mostActiveDayOfWeek = k;
    }
  });

  String? goldenTimeRange;
  int maxTimeCnt = 0;
  timeRangeCounts.forEach((k, v) {
    if (v > maxTimeCnt) {
      maxTimeCnt = v;
      goldenTimeRange = k;
    }
  });

  final nonSecretDenom = nonSecretPosts.isEmpty ? 1 : nonSecretPosts.length;
  final sortedTasks = taskCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final topTasks = sortedTasks
      .take(3)
      .map((e) => YearlyTaskRank(
            name: e.key,
            count: e.value,
            sharePercent: ((e.value / nonSecretDenom) * 100).round(),
          ))
      .toList();

  final publicImagePosts = nonSecretPosts
      .where((p) => (p.imageUrl?.isNotEmpty ?? false) || (p.thumbnailUrl?.isNotEmpty ?? false))
      .toList();

  YearlyHighlightPost? toHighlight(Post? p) {
    if (p == null) return null;
    final dt = p.createdAt;
    final ymd =
        '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    return YearlyHighlightPost(
      postId: p.id,
      imageUrl: p.imageUrl ?? p.thumbnailUrl,
      thumbnailUrl: p.thumbnailUrl ?? p.imageUrl,
      taskName: p.taskName,
      caption: p.caption,
      createdAtIso: dt.toIso8601String(),
      dateYmd: ymd,
      reactionCount: p.reactionCount,
      emojiCount: p.userReactions.values.where((v) => v != '🔥').length,
      topEmojis: p.userReactions.values.where((v) => v != '🔥').toSet().take(6).toList(),
      bgmUrl: p.bgmUrl,
      bgmTitle: p.bgmTitle,
      bgmArtist: p.bgmArtist,
      bgmArtworkUrl: p.bgmArtworkUrl,
    );
  }

  Post? originRaw;
  Post? latestRaw;
  if (publicImagePosts.length >= 2) {
    final topName = topTasks.isNotEmpty ? topTasks.first.name : null;
    final sameTask = topName != null
        ? publicImagePosts.where((p) => p.taskName.trim() == topName).toList()
        : <Post>[];
    if (sameTask.length >= 2) {
      originRaw = sameTask.first;
      latestRaw = sameTask.last;
    } else {
      originRaw = publicImagePosts.first;
      latestRaw = publicImagePosts.last;
    }
  } else if (publicImagePosts.length == 1) {
    originRaw = publicImagePosts.first;
  }

  final evolutionDays = (originRaw != null && latestRaw != null)
      ? latestRaw.createdAt.difference(originRaw.createdAt).inDays.abs()
      : 0;

  Post? legendRaw;
  int bestScore = 0;
  for (final p in publicImagePosts) {
    final score = p.reactionCount + p.userReactions.length * 3;
    if (score > bestScore) {
      bestScore = score;
      legendRaw = p;
    }
  }

  final mosaicImageUrls = publicImagePosts
      .map((p) => p.thumbnailUrl ?? p.imageUrl ?? '')
      .where((u) => u.isNotEmpty)
      .toSet()
      .take(12)
      .toList();

  // フラッシュバック用写真スナップショット（時系列昇順・最大24枚・シークレット除外済み）
  final flashbackPhotos = <YearlyFlashbackPhoto>[];
  final seenFlashbackUrls = <String>{};
  final step = publicImagePosts.length <= 24 ? 1 : (publicImagePosts.length / 24).ceil();
  for (int i = 0; i < publicImagePosts.length && flashbackPhotos.length < 24; i += step) {
    final p = publicImagePosts[i];
    final img = p.imageUrl ?? p.thumbnailUrl ?? '';
    if (img.isEmpty || seenFlashbackUrls.contains(img)) continue;
    seenFlashbackUrls.add(img);
    final dt = p.createdAt;
    final ymd =
        '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    final rawCap = p.caption?.trim();
    flashbackPhotos.add(
      YearlyFlashbackPhoto(
        postId: p.id,
        imageUrl: img,
        thumbnailUrl: p.thumbnailUrl ?? img,
        dateYmd: ymd,
        taskName: p.taskName,
        caption: (rawCap != null && rawCap.isNotEmpty) ? rawCap : null,
      ),
    );
  }

  final sortedCheerEmojis = cheerEmojiCounts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final topCheerEmojis = sortedCheerEmojis
      .take(3)
      .map((e) => YearlyEmojiRank(emoji: e.key, count: e.value))
      .toList();

  final sortedH1 = h1TaskCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final sortedH2 = h2TaskCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final halfYearShift = (sortedH1.isNotEmpty && sortedH2.isNotEmpty)
      ? YearlyHalfShift(
          firstHalfTask: sortedH1.first.key,
          firstHalfCount: sortedH1.first.value,
          secondHalfTask: sortedH2.first.key,
          secondHalfCount: sortedH2.first.value,
          evolved: sortedH1.first.key != sortedH2.first.key,
        )
      : null;

  final triviaItems = <YearlyTriviaItem>[];
  if (earliestTime != null && earliestMins != null && earliestMins <= 9 * 60) {
    triviaItems.add(
      YearlyTriviaItem(
        type: 'earliest_morning',
        value: earliestTime,
        meta: earliestDate,
      ),
    );
  }
  String? bestDayYmd;
  int bestDayCount = 0;
  postsPerDay.forEach((k, v) {
    if (v > bestDayCount) {
      bestDayCount = v;
      bestDayYmd = k;
    }
  });
  if (bestDayCount >= 2 && bestDayYmd != null) {
    triviaItems.add(
      YearlyTriviaItem(
        type: 'most_unstoppable_day',
        value: '$bestDayCount',
        meta: bestDayYmd,
      ),
    );
  }
  if (latestNightTime != null && latestNightDate != null) {
    triviaItems.add(
      YearlyTriviaItem(
        type: 'latest_night',
        value: latestNightTime,
        meta: latestNightDate,
      ),
    );
  }
  if (publicPostsCount >= 5) {
    triviaItems.add(
      YearlyTriviaItem(
        type: 'global_sharer',
        value: '$publicPostsCount',
      ),
    );
  }

  final nowLocal = DateTime.now();
  final isFinalized = nowLocal.year > year;
  final asOfDateYmd = isFinalized
      ? '$year-12-31'
      : '${nowLocal.year.toString().padLeft(4, '0')}-${nowLocal.month.toString().padLeft(2, '0')}-${nowLocal.day.toString().padLeft(2, '0')}';
  final rarityTier = YearlyReview.computeRarityTier(
    totalPosts: totalPosts,
    maxStreakInYear: maxStreakInYear,
  );

  final sortedBgms = bgmCounts.values.toList()..sort((a, b) => b.count.compareTo(a.count));
  final topBgms = <YearlyBgmHighlight>[];
  final seenBgmUrls = <String>{};
  for (final track in sortedBgms) {
    if (track.previewUrl.isEmpty || seenBgmUrls.contains(track.previewUrl)) continue;
    seenBgmUrls.add(track.previewUrl);
    topBgms.add(track);
    if (topBgms.length >= 8) break;
  }
  final topBgm = topBgms.isNotEmpty ? topBgms.first : null;

  final archetype = totalPosts < 10
      ? const YearlyArchetype(
          id: 'spark_igniter',
          titleEn: 'SPARK IGNITER',
          titleJa: '始まりの点火者',
          subtitleEn: 'You broke through the hardest wall of all: Day One.',
          subtitleJa: '最も高い壁である「最初の一歩」を打ち破った挑戦者。',
        )
      : (goldenTimeRange == 'morning'
          ? const YearlyArchetype(
              id: 'dawnbreaker',
              titleEn: 'DAWNBREAKER',
              titleJa: '暁の開拓者',
              subtitleEn: 'You claimed your victories while the world was still waking.',
              subtitleJa: '世界が動き出す前に、すでに勝利を掴み取っていた朝型の開拓者。',
            )
          : const YearlyArchetype(
              id: 'silent_titan',
              titleEn: 'SILENT TITAN',
              titleJa: '静かなる巨人',
              subtitleEn: 'Unwavering focus on the craft that matters most.',
              subtitleJa: 'ブレない一点集中で、静かに圧倒的な積み上げを成し遂げた巨人。',
            ));

  final topTaskStr = topTasks.isNotEmpty ? '『${topTasks.first.name}』を軸に、' : '';
  final narrativeJa = totalPosts <= 0
      ? '$year年の幕引きは、まだこれから。たった1枚の証拠写真が、${year + 1}年の大きなうねりの起点になります。'
      : '$topTaskStr${heatmapDates.length}日間にわたり計$totalPosts回の勝利を積み上げた$year年。あなたの歩みは確かに未来へ繋がっています。';
  final narrativeEn = totalPosts <= 0
      ? '$year isn\'t over yet. One single proof photo can ignite your momentum for ${year + 1}.'
      : 'Across ${heatmapDates.length} days and $totalPosts victories in $year, you proved that small daily promises build unstoppable momentum.';

  return YearlyReview(
    schemaVersion: YearlyReview.currentSchemaVersion,
    year: year,
    uid: uid,
    username: username,
    userHandle: userHandle,
    mode: mode,
    isFinalized: isFinalized,
    asOfDateYmd: asOfDateYmd,
    rarityTier: rarityTier,
    totalPosts: totalPosts,
    secretPostsCount: secretPostsCount,
    publicPostsCount: publicPostsCount,
    activeDays: heatmapDates.length,
    maxStreakInYear: maxStreakInYear,
    allTimeMaxStreak: allTimeMaxStreak > maxStreakInYear ? allTimeMaxStreak : maxStreakInYear,
    firstPostDate: heatmapDates.isNotEmpty ? heatmapDates.first : null,
    heatmapDates: heatmapDates,
    monthlyCounts: monthlyCounts,
    peakMonth: peakMonth,
    peakMonthCount: peakMonthCount,
    mostActiveDayOfWeek: mostActiveDayOfWeek,
    mostActiveDayCount: mostActiveDayCount,
    goldenTimeRange: goldenTimeRange,
    triviaItems: triviaItems.take(4).toList(),
    topTasks: topTasks,
    halfYearShift: halfYearShift,
    originPost: toHighlight(originRaw),
    latestPost: toHighlight(latestRaw),
    evolutionDays: evolutionDays,
    legendPost: toHighlight(legendRaw),
    mosaicImageUrls: mosaicImageUrls,
    flashbackPhotos: flashbackPhotos,
    topBgm: topBgm,
    topBgms: topBgms,
    totalVFireReceived: totalVFireReceived,
    totalEmojiReceived: totalEmojiReceived,
    topCheerEmojis: topCheerEmojis,
    archetype: archetype,
    aiNarrativeJa: narrativeJa,
    aiNarrativeEn: narrativeEn,
    aiNextYearThemeJa: topTasks.isNotEmpty
        ? '『${topTasks.first.name}』を武器に${year + 1}年も突き進む'
        : '${year + 1}年は最初の7日間を走り切る',
    aiNextYearThemeEn: topTasks.isNotEmpty
        ? 'Carry "${topTasks.first.name}" even further in ${year + 1}'
        : 'Build an unstoppable 7-day spark in ${year + 1}',
    cardOneLinerJa: totalPosts <= 0
        ? '物語は、最初の一枚から動き出す。'
        : '$totalPosts回の勝利が刻んだ、揺るぎない進化。',
    cardOneLinerEn: totalPosts <= 0
        ? 'Every legend begins with a single spark.'
        : '$totalPosts victories forged into unstoppable momentum.',
    isAiGenerated: false,
    generatedAtMs: DateTime.now().millisecondsSinceEpoch,
  );
}
