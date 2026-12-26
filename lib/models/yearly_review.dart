import 'dart:convert';
import 'package:flutter/foundation.dart';

/// V-REWIND（年間振り返り）のタスクランキング1項目
class YearlyTaskRank {
  final String name;
  final int count;
  final int sharePercent;

  const YearlyTaskRank({
    required this.name,
    required this.count,
    required this.sharePercent,
  });

  factory YearlyTaskRank.fromMap(Map<String, dynamic> map) {
    return YearlyTaskRank(
      name: map['name']?.toString() ?? '',
      count: (map['count'] as num?)?.toInt() ?? 0,
      sharePercent: (map['sharePercent'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'count': count,
        'sharePercent': sharePercent,
      };
}

/// V-REWIND の AI カテゴリ構成比1項目
class YearlyCategoryShare {
  final String category;
  final int count;
  final int sharePercent;

  const YearlyCategoryShare({
    required this.category,
    required this.count,
    required this.sharePercent,
  });

  factory YearlyCategoryShare.fromMap(Map<String, dynamic> map) {
    return YearlyCategoryShare(
      category: map['category']?.toString() ?? '',
      count: (map['count'] as num?)?.toInt() ?? 0,
      sharePercent: (map['sharePercent'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'category': category,
        'count': count,
        'sharePercent': sharePercent,
      };
}

/// V-REWIND 内でハイライト表示する代表投稿スナップショット
class YearlyHighlightPost {
  final String postId;
  final String? imageUrl;
  final String? thumbnailUrl;
  final String taskName;
  final String? caption;
  final String? createdAtIso;
  final String? dateYmd;
  final int reactionCount;
  final int emojiCount;
  final List<String> topEmojis;
  final String? bgmUrl;
  final String? bgmTitle;
  final String? bgmArtist;
  final String? bgmArtworkUrl;

  const YearlyHighlightPost({
    required this.postId,
    this.imageUrl,
    this.thumbnailUrl,
    required this.taskName,
    this.caption,
    this.createdAtIso,
    this.dateYmd,
    this.reactionCount = 0,
    this.emojiCount = 0,
    this.topEmojis = const [],
    this.bgmUrl,
    this.bgmTitle,
    this.bgmArtist,
    this.bgmArtworkUrl,
  });

  /// 表示に最適な画像URL（サムネイルより高画質な元画像を優先）
  String? get bestImageUrl {
    if (imageUrl != null && imageUrl!.isNotEmpty) return imageUrl;
    if (thumbnailUrl != null && thumbnailUrl!.isNotEmpty) return thumbnailUrl;
    return null;
  }

  factory YearlyHighlightPost.fromMap(Map<String, dynamic> map) {
    final rawEmojis = map['topEmojis'];
    final emojis = <String>[];
    if (rawEmojis is Iterable) {
      for (final e in rawEmojis) {
        final s = e?.toString() ?? '';
        if (s.isNotEmpty) emojis.add(s);
      }
    }
    return YearlyHighlightPost(
      postId: map['postId']?.toString() ?? '',
      imageUrl: map['imageUrl']?.toString(),
      thumbnailUrl: map['thumbnailUrl']?.toString(),
      taskName: map['taskName']?.toString() ?? 'Hero Task',
      caption: map['caption']?.toString(),
      createdAtIso: map['createdAtIso']?.toString(),
      dateYmd: map['dateYmd']?.toString(),
      reactionCount: (map['reactionCount'] as num?)?.toInt() ?? 0,
      emojiCount: (map['emojiCount'] as num?)?.toInt() ?? 0,
      topEmojis: emojis,
      bgmUrl: map['bgmUrl']?.toString(),
      bgmTitle: map['bgmTitle']?.toString(),
      bgmArtist: map['bgmArtist']?.toString(),
      bgmArtworkUrl: map['bgmArtworkUrl']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'postId': postId,
        if (imageUrl != null) 'imageUrl': imageUrl,
        if (thumbnailUrl != null) 'thumbnailUrl': thumbnailUrl,
        'taskName': taskName,
        if (caption != null) 'caption': caption,
        if (createdAtIso != null) 'createdAtIso': createdAtIso,
        if (dateYmd != null) 'dateYmd': dateYmd,
        'reactionCount': reactionCount,
        'emojiCount': emojiCount,
        'topEmojis': topEmojis,
        if (bgmUrl != null) 'bgmUrl': bgmUrl,
        if (bgmTitle != null) 'bgmTitle': bgmTitle,
        if (bgmArtist != null) 'bgmArtist': bgmArtist,
        if (bgmArtworkUrl != null) 'bgmArtworkUrl': bgmArtworkUrl,
      };
}

/// V-REWIND で紹介するフレンド（最多応援者・最多応援先）
class YearlyFriendHighlight {
  final String uid;
  final String name;
  final String? photoUrl;
  final int count;

  const YearlyFriendHighlight({
    required this.uid,
    required this.name,
    this.photoUrl,
    required this.count,
  });

  factory YearlyFriendHighlight.fromMap(Map<String, dynamic> map) {
    return YearlyFriendHighlight(
      uid: map['uid']?.toString() ?? '',
      name: map['name']?.toString() ?? 'フレンド',
      photoUrl: map['photoUrl']?.toString(),
      count: (map['count'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'name': name,
        if (photoUrl != null) 'photoUrl': photoUrl,
        'count': count,
      };
}

/// V-REWIND で自動再生する今年No.1 BGM情報
class YearlyBgmHighlight {
  final String title;
  final String artist;
  final String previewUrl;
  final String? artworkUrl;
  final int count;

  const YearlyBgmHighlight({
    required this.title,
    required this.artist,
    required this.previewUrl,
    this.artworkUrl,
    required this.count,
  });

  factory YearlyBgmHighlight.fromMap(Map<String, dynamic> map) {
    return YearlyBgmHighlight(
      title: map['title']?.toString() ?? '',
      artist: map['artist']?.toString() ?? '',
      previewUrl: map['previewUrl']?.toString() ?? '',
      artworkUrl: map['artworkUrl']?.toString(),
      count: (map['count'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
        'previewUrl': previewUrl,
        if (artworkUrl != null) 'artworkUrl': artworkUrl,
        'count': count,
      };
}

/// 2026年の称号（アーキタイプ）情報
class YearlyArchetype {
  final String id;
  final String titleEn;
  final String titleJa;
  final String subtitleEn;
  final String subtitleJa;

  const YearlyArchetype({
    required this.id,
    required this.titleEn,
    required this.titleJa,
    required this.subtitleEn,
    required this.subtitleJa,
  });

  factory YearlyArchetype.fromMap(Map<String, dynamic> map) {
    return YearlyArchetype(
      id: map['id']?.toString() ?? 'spark_igniter',
      titleEn: map['titleEn']?.toString() ?? 'SPARK IGNITER',
      titleJa: map['titleJa']?.toString() ?? '始まりの点火者',
      subtitleEn: map['subtitleEn']?.toString() ??
          'You broke through the hardest wall of all: Day One.',
      subtitleJa: map['subtitleJa']?.toString() ??
          '最も高い壁である「最初の一歩」を打ち破った挑戦者。',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'titleEn': titleEn,
        'titleJa': titleJa,
        'subtitleEn': subtitleEn,
        'subtitleJa': subtitleJa,
      };
}

/// V-REWIND（年間振り返り）1ドキュメント分の完全スナップショットモデル
///
/// Firestore: `users/{uid}/yearly_reviews/{year}` および
/// ローカルキャッシュ（SharedPreferences）と1対1で対応します。
class YearlyReview {
  /// 現在のスナップショットスキーマバージョン（複数BGM対応 = 2）
  static const int currentSchemaVersion = 2;

  final int schemaVersion;
  final int year;
  final String uid;
  final String username;
  final String userHandle;
  final String mode; // 'zero' | 'prologue' | 'full'
  final bool isFinalized;
  final int totalPosts;
  final int secretPostsCount;
  final int publicPostsCount;
  final int wearablePostsCount;
  final int activeDays;
  final int maxStreakInYear;
  final int allTimeMaxStreak;
  final String? firstPostDate;
  final List<String> heatmapDates;
  final List<int> monthlyCounts;
  final int peakMonth;
  final int peakMonthCount;
  final int mostActiveDayOfWeek;
  final int mostActiveDayCount;
  final String? goldenTimeRange;
  final String? triviaType;
  final String? triviaValue;
  final String? triviaMeta;
  final List<YearlyTaskRank> topTasks;
  final List<YearlyCategoryShare> categoryBreakdown;
  final YearlyHighlightPost? originPost;
  final YearlyHighlightPost? latestPost;
  final int evolutionDays;
  final YearlyHighlightPost? legendPost;
  final List<String> mosaicImageUrls;
  final YearlyBgmHighlight? topBgm;
  final List<YearlyBgmHighlight> topBgms;
  final int totalVFireReceived;
  final int totalEmojiReceived;
  final int totalVFireSent;
  final YearlyFriendHighlight? biggestSupporter;
  final YearlyFriendHighlight? topCheeree;
  final int rescueRevivedCount;
  final int helpedRescueCount;
  final int topRunnerCount;
  final YearlyArchetype archetype;
  final String aiNarrativeJa;
  final String aiNarrativeEn;
  final String aiNextYearThemeJa;
  final String aiNextYearThemeEn;
  final bool isAiGenerated;
  final int generatedAtMs;

  // ── フィールド名定数 ──
  static const String fieldSchemaVersion = 'schemaVersion';
  static const String fieldYear = 'year';
  static const String fieldUid = 'uid';
  static const String fieldUsername = 'username';
  static const String fieldUserHandle = 'userHandle';
  static const String fieldMode = 'mode';
  static const String fieldIsFinalized = 'isFinalized';
  static const String fieldTotalPosts = 'totalPosts';
  static const String fieldSecretPostsCount = 'secretPostsCount';
  static const String fieldPublicPostsCount = 'publicPostsCount';
  static const String fieldWearablePostsCount = 'wearablePostsCount';
  static const String fieldActiveDays = 'activeDays';
  static const String fieldMaxStreakInYear = 'maxStreakInYear';
  static const String fieldAllTimeMaxStreak = 'allTimeMaxStreak';
  static const String fieldFirstPostDate = 'firstPostDate';
  static const String fieldHeatmapDates = 'heatmapDates';
  static const String fieldMonthlyCounts = 'monthlyCounts';
  static const String fieldPeakMonth = 'peakMonth';
  static const String fieldPeakMonthCount = 'peakMonthCount';
  static const String fieldMostActiveDayOfWeek = 'mostActiveDayOfWeek';
  static const String fieldMostActiveDayCount = 'mostActiveDayCount';
  static const String fieldGoldenTimeRange = 'goldenTimeRange';
  static const String fieldTriviaType = 'triviaType';
  static const String fieldTriviaValue = 'triviaValue';
  static const String fieldTriviaMeta = 'triviaMeta';
  static const String fieldTopTasks = 'topTasks';
  static const String fieldCategoryBreakdown = 'categoryBreakdown';
  static const String fieldOriginPost = 'originPost';
  static const String fieldLatestPost = 'latestPost';
  static const String fieldEvolutionDays = 'evolutionDays';
  static const String fieldLegendPost = 'legendPost';
  static const String fieldMosaicImageUrls = 'mosaicImageUrls';
  static const String fieldTopBgm = 'topBgm';
  static const String fieldTopBgms = 'topBgms';
  static const String fieldTotalVFireReceived = 'totalVFireReceived';
  static const String fieldTotalEmojiReceived = 'totalEmojiReceived';
  static const String fieldTotalVFireSent = 'totalVFireSent';
  static const String fieldBiggestSupporter = 'biggestSupporter';
  static const String fieldTopCheeree = 'topCheeree';
  static const String fieldRescueRevivedCount = 'rescueRevivedCount';
  static const String fieldHelpedRescueCount = 'helpedRescueCount';
  static const String fieldTopRunnerCount = 'topRunnerCount';
  static const String fieldArchetype = 'archetype';
  static const String fieldAiNarrativeJa = 'aiNarrativeJa';
  static const String fieldAiNarrativeEn = 'aiNarrativeEn';
  static const String fieldAiNextYearThemeJa = 'aiNextYearThemeJa';
  static const String fieldAiNextYearThemeEn = 'aiNextYearThemeEn';
  static const String fieldIsAiGenerated = 'isAiGenerated';
  static const String fieldGeneratedAtMs = 'generatedAtMs';

  const YearlyReview({
    this.schemaVersion = 1,
    required this.year,
    required this.uid,
    this.username = '',
    this.userHandle = '',
    this.mode = 'zero',
    this.isFinalized = false,
    this.totalPosts = 0,
    this.secretPostsCount = 0,
    this.publicPostsCount = 0,
    this.wearablePostsCount = 0,
    this.activeDays = 0,
    this.maxStreakInYear = 0,
    this.allTimeMaxStreak = 0,
    this.firstPostDate,
    this.heatmapDates = const [],
    this.monthlyCounts = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.peakMonth = 0,
    this.peakMonthCount = 0,
    this.mostActiveDayOfWeek = 0,
    this.mostActiveDayCount = 0,
    this.goldenTimeRange,
    this.triviaType,
    this.triviaValue,
    this.triviaMeta,
    this.topTasks = const [],
    this.categoryBreakdown = const [],
    this.originPost,
    this.latestPost,
    this.evolutionDays = 0,
    this.legendPost,
    this.mosaicImageUrls = const [],
    this.topBgm,
    this.topBgms = const [],
    this.totalVFireReceived = 0,
    this.totalEmojiReceived = 0,
    this.totalVFireSent = 0,
    this.biggestSupporter,
    this.topCheeree,
    this.rescueRevivedCount = 0,
    this.helpedRescueCount = 0,
    this.topRunnerCount = 0,
    this.archetype = const YearlyArchetype(
      id: 'spark_igniter',
      titleEn: 'SPARK IGNITER',
      titleJa: '始まりの点火者',
      subtitleEn: 'You broke through the hardest wall of all: Day One.',
      subtitleJa: '最も高い壁である「最初の一歩」を打ち破った挑戦者。',
    ),
    this.aiNarrativeJa = '',
    this.aiNarrativeEn = '',
    this.aiNextYearThemeJa = '',
    this.aiNextYearThemeEn = '',
    this.isAiGenerated = false,
    this.generatedAtMs = 0,
  });

  /// スライド別再生に利用できる有効なBGMリスト（複数曲優先、旧データ時は topBgm にフォールバック）
  List<YearlyBgmHighlight> get effectiveBgmList {
    final list = topBgms.where((b) => b.previewUrl.isNotEmpty).toList();
    if (list.isNotEmpty) return list;
    if (topBgm != null && topBgm!.previewUrl.isNotEmpty) {
      return [topBgm!];
    }
    return const [];
  }

  /// 今年まだ1件も投稿がないか
  bool get isZero => mode == 'zero' || totalPosts <= 0;

  /// ビギナー向けのコンパクト「序章」モードか（1〜9件）
  bool get isPrologue => !isZero && (mode == 'prologue' || totalPosts < 10);

  /// Before → After 比較スライドを表示可能か
  bool get hasBeforeAfter =>
      originPost != null &&
      latestPost != null &&
      originPost!.postId != latestPost!.postId &&
      originPost!.bestImageUrl != null &&
      latestPost!.bestImageUrl != null;

  /// 殿堂入り1枚スライドを表示可能か
  bool get hasLegendPost =>
      legendPost != null &&
      legendPost!.bestImageUrl != null &&
      (legendPost!.reactionCount > 0 || legendPost!.emojiCount > 0);

  /// 仲間との絆スライドを表示可能か
  bool get hasBonds =>
      totalVFireReceived > 0 ||
      totalVFireSent > 0 ||
      biggestSupporter != null ||
      topCheeree != null ||
      rescueRevivedCount > 0 ||
      helpedRescueCount > 0;

  /// 言語に応じた総評テキストを返す
  String narrativeForLocale(bool isJa) {
    if (isJa) {
      return aiNarrativeJa.isNotEmpty ? aiNarrativeJa : aiNarrativeEn;
    }
    return aiNarrativeEn.isNotEmpty ? aiNarrativeEn : aiNarrativeJa;
  }

  /// 言語に応じた来年テーマを返す
  String nextYearThemeForLocale(bool isJa) {
    if (isJa) {
      return aiNextYearThemeJa.isNotEmpty ? aiNextYearThemeJa : aiNextYearThemeEn;
    }
    return aiNextYearThemeEn.isNotEmpty ? aiNextYearThemeEn : aiNextYearThemeJa;
  }

  static Map<String, dynamic>? _asStringKeyedMap(dynamic raw) {
    if (raw is Map) {
      final result = <String, dynamic>{};
      raw.forEach((key, value) {
        if (key != null) {
          result[key.toString()] = value;
        }
      });
      return result;
    }
    return null;
  }

  /// Firestore / Cloud Functions / ローカルJSON から安全にモデルを復元する
  factory YearlyReview.fromMap(Map<String, dynamic> data) {
    try {
      final rawHeatmap = data[fieldHeatmapDates];
      final heatmapDates = <String>[];
      if (rawHeatmap is Iterable) {
        for (final item in rawHeatmap) {
          final s = item?.toString() ?? '';
          if (s.isNotEmpty) heatmapDates.add(s);
        }
      }

      final rawMonthly = data[fieldMonthlyCounts];
      final monthlyCounts = List<int>.filled(12, 0);
      if (rawMonthly is List) {
        for (int i = 0; i < 12 && i < rawMonthly.length; i++) {
          monthlyCounts[i] = (rawMonthly[i] as num?)?.toInt() ?? 0;
        }
      }

      final rawTasks = data[fieldTopTasks];
      final topTasks = <YearlyTaskRank>[];
      if (rawTasks is Iterable) {
        for (final item in rawTasks) {
          final m = _asStringKeyedMap(item);
          if (m != null) topTasks.add(YearlyTaskRank.fromMap(m));
        }
      }

      final rawCategories = data[fieldCategoryBreakdown];
      final categoryBreakdown = <YearlyCategoryShare>[];
      if (rawCategories is Iterable) {
        for (final item in rawCategories) {
          final m = _asStringKeyedMap(item);
          if (m != null) categoryBreakdown.add(YearlyCategoryShare.fromMap(m));
        }
      }

      final rawMosaic = data[fieldMosaicImageUrls];
      final mosaicImageUrls = <String>[];
      if (rawMosaic is Iterable) {
        for (final item in rawMosaic) {
          final s = item?.toString() ?? '';
          if (s.isNotEmpty) mosaicImageUrls.add(s);
        }
      }

      final originMap = _asStringKeyedMap(data[fieldOriginPost]);
      final latestMap = _asStringKeyedMap(data[fieldLatestPost]);
      final legendMap = _asStringKeyedMap(data[fieldLegendPost]);
      final bgmMap = _asStringKeyedMap(data[fieldTopBgm]);
      final rawTopBgms = data[fieldTopBgms];
      final topBgms = <YearlyBgmHighlight>[];
      if (rawTopBgms is Iterable) {
        for (final item in rawTopBgms) {
          final m = _asStringKeyedMap(item);
          if (m != null) {
            final track = YearlyBgmHighlight.fromMap(m);
            if (track.previewUrl.isNotEmpty) topBgms.add(track);
          }
        }
      }
      final supporterMap = _asStringKeyedMap(data[fieldBiggestSupporter]);
      final cheereeMap = _asStringKeyedMap(data[fieldTopCheeree]);
      final archMap = _asStringKeyedMap(data[fieldArchetype]);

      return YearlyReview(
        schemaVersion: (data[fieldSchemaVersion] as num?)?.toInt() ?? 1,
        year: (data[fieldYear] as num?)?.toInt() ?? 2026,
        uid: data[fieldUid]?.toString() ?? '',
        username: data[fieldUsername]?.toString() ?? '',
        userHandle: data[fieldUserHandle]?.toString() ?? '',
        mode: data[fieldMode]?.toString() ?? 'zero',
        isFinalized: data[fieldIsFinalized] == true,
        totalPosts: (data[fieldTotalPosts] as num?)?.toInt() ?? 0,
        secretPostsCount: (data[fieldSecretPostsCount] as num?)?.toInt() ?? 0,
        publicPostsCount: (data[fieldPublicPostsCount] as num?)?.toInt() ?? 0,
        wearablePostsCount: (data[fieldWearablePostsCount] as num?)?.toInt() ?? 0,
        activeDays: (data[fieldActiveDays] as num?)?.toInt() ?? 0,
        maxStreakInYear: (data[fieldMaxStreakInYear] as num?)?.toInt() ?? 0,
        allTimeMaxStreak: (data[fieldAllTimeMaxStreak] as num?)?.toInt() ?? 0,
        firstPostDate: data[fieldFirstPostDate]?.toString(),
        heatmapDates: heatmapDates,
        monthlyCounts: monthlyCounts,
        peakMonth: (data[fieldPeakMonth] as num?)?.toInt() ?? 0,
        peakMonthCount: (data[fieldPeakMonthCount] as num?)?.toInt() ?? 0,
        mostActiveDayOfWeek: (data[fieldMostActiveDayOfWeek] as num?)?.toInt() ?? 0,
        mostActiveDayCount: (data[fieldMostActiveDayCount] as num?)?.toInt() ?? 0,
        goldenTimeRange: data[fieldGoldenTimeRange]?.toString(),
        triviaType: data[fieldTriviaType]?.toString(),
        triviaValue: data[fieldTriviaValue]?.toString(),
        triviaMeta: data[fieldTriviaMeta]?.toString(),
        topTasks: topTasks,
        categoryBreakdown: categoryBreakdown,
        originPost: originMap != null ? YearlyHighlightPost.fromMap(originMap) : null,
        latestPost: latestMap != null ? YearlyHighlightPost.fromMap(latestMap) : null,
        evolutionDays: (data[fieldEvolutionDays] as num?)?.toInt() ?? 0,
        legendPost: legendMap != null ? YearlyHighlightPost.fromMap(legendMap) : null,
        mosaicImageUrls: mosaicImageUrls,
        topBgm: bgmMap != null ? YearlyBgmHighlight.fromMap(bgmMap) : null,
        topBgms: topBgms,
        totalVFireReceived: (data[fieldTotalVFireReceived] as num?)?.toInt() ?? 0,
        totalEmojiReceived: (data[fieldTotalEmojiReceived] as num?)?.toInt() ?? 0,
        totalVFireSent: (data[fieldTotalVFireSent] as num?)?.toInt() ?? 0,
        biggestSupporter:
            supporterMap != null ? YearlyFriendHighlight.fromMap(supporterMap) : null,
        topCheeree: cheereeMap != null ? YearlyFriendHighlight.fromMap(cheereeMap) : null,
        rescueRevivedCount: (data[fieldRescueRevivedCount] as num?)?.toInt() ?? 0,
        helpedRescueCount: (data[fieldHelpedRescueCount] as num?)?.toInt() ?? 0,
        topRunnerCount: (data[fieldTopRunnerCount] as num?)?.toInt() ?? 0,
        archetype: archMap != null
            ? YearlyArchetype.fromMap(archMap)
            : const YearlyArchetype(
                id: 'spark_igniter',
                titleEn: 'SPARK IGNITER',
                titleJa: '始まりの点火者',
                subtitleEn: 'You broke through the hardest wall of all: Day One.',
                subtitleJa: '最も高い壁である「最初の一歩」を打ち破った挑戦者。',
              ),
        aiNarrativeJa: data[fieldAiNarrativeJa]?.toString() ?? '',
        aiNarrativeEn: data[fieldAiNarrativeEn]?.toString() ?? '',
        aiNextYearThemeJa: data[fieldAiNextYearThemeJa]?.toString() ?? '',
        aiNextYearThemeEn: data[fieldAiNextYearThemeEn]?.toString() ?? '',
        isAiGenerated: data[fieldIsAiGenerated] == true,
        generatedAtMs: (data[fieldGeneratedAtMs] as num?)?.toInt() ?? 0,
      );
    } catch (e) {
      debugPrint('Error parsing YearlyReview: $e');
      return const YearlyReview(year: 2026, uid: '');
    }
  }

  /// ローカルキャッシュ（SharedPreferences）用の JSON Map へ変換する
  Map<String, dynamic> toJson() => {
        fieldSchemaVersion: schemaVersion,
        fieldYear: year,
        fieldUid: uid,
        fieldUsername: username,
        fieldUserHandle: userHandle,
        fieldMode: mode,
        fieldIsFinalized: isFinalized,
        fieldTotalPosts: totalPosts,
        fieldSecretPostsCount: secretPostsCount,
        fieldPublicPostsCount: publicPostsCount,
        fieldWearablePostsCount: wearablePostsCount,
        fieldActiveDays: activeDays,
        fieldMaxStreakInYear: maxStreakInYear,
        fieldAllTimeMaxStreak: allTimeMaxStreak,
        if (firstPostDate != null) fieldFirstPostDate: firstPostDate,
        fieldHeatmapDates: heatmapDates,
        fieldMonthlyCounts: monthlyCounts,
        fieldPeakMonth: peakMonth,
        fieldPeakMonthCount: peakMonthCount,
        fieldMostActiveDayOfWeek: mostActiveDayOfWeek,
        fieldMostActiveDayCount: mostActiveDayCount,
        if (goldenTimeRange != null) fieldGoldenTimeRange: goldenTimeRange,
        if (triviaType != null) fieldTriviaType: triviaType,
        if (triviaValue != null) fieldTriviaValue: triviaValue,
        if (triviaMeta != null) fieldTriviaMeta: triviaMeta,
        fieldTopTasks: topTasks.map((e) => e.toJson()).toList(),
        fieldCategoryBreakdown: categoryBreakdown.map((e) => e.toJson()).toList(),
        if (originPost != null) fieldOriginPost: originPost!.toJson(),
        if (latestPost != null) fieldLatestPost: latestPost!.toJson(),
        fieldEvolutionDays: evolutionDays,
        if (legendPost != null) fieldLegendPost: legendPost!.toJson(),
        fieldMosaicImageUrls: mosaicImageUrls,
        if (topBgm != null) fieldTopBgm: topBgm!.toJson(),
        fieldTopBgms: topBgms.map((e) => e.toJson()).toList(),
        fieldTotalVFireReceived: totalVFireReceived,
        fieldTotalEmojiReceived: totalEmojiReceived,
        fieldTotalVFireSent: totalVFireSent,
        if (biggestSupporter != null) fieldBiggestSupporter: biggestSupporter!.toJson(),
        if (topCheeree != null) fieldTopCheeree: topCheeree!.toJson(),
        fieldRescueRevivedCount: rescueRevivedCount,
        fieldHelpedRescueCount: helpedRescueCount,
        fieldTopRunnerCount: topRunnerCount,
        fieldArchetype: archetype.toJson(),
        fieldAiNarrativeJa: aiNarrativeJa,
        fieldAiNarrativeEn: aiNarrativeEn,
        fieldAiNextYearThemeJa: aiNextYearThemeJa,
        fieldAiNextYearThemeEn: aiNextYearThemeEn,
        fieldIsAiGenerated: isAiGenerated,
        fieldGeneratedAtMs: generatedAtMs,
      };

  String toJsonString() => jsonEncode(toJson());

  factory YearlyReview.fromJsonString(String source) {
    final decoded = jsonDecode(source);
    final map = _asStringKeyedMap(decoded);
    if (map == null) {
      return const YearlyReview(year: 2026, uid: '');
    }
    return YearlyReview.fromMap(map);
  }
}
