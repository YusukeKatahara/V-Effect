import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/post.dart';
import '../models/app_task.dart';
import '../models/app_user.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/block_service.dart';
import '../services/post_service.dart';
import '../utils/date_helper.dart';

/// ホーム画面に表示する主要なデータを一括管理・提供するProvider
class HomeData {
  final int streak;
  final bool postedToday;
  final bool isAllTasksCompleted;
  final String username;
  final List<AppTask> tasks;
  final List<String> followingUids;
  final List<Post> feedPosts;
  final List<Map<String, dynamic>> postedFriends; // {uid, username, photoUrl}
  final Map<String, String> userNames; // userId -> username
  final Map<String, String?> userPhotos; // userId -> photoUrl
  final Map<String, int> userStreaks; // userId -> streak
  final Map<String, String?> userBadgeUrls; // userId -> badgeUrl
  final Map<String, String?> userBadgeAnimations; // userId -> badgeAnimation
  final bool isRecommended;
  final int totalPosts;
  final AppUser? user;
  final Map<String, List<String>> taskSchedules;

  HomeData({
    required this.streak,
    required this.postedToday,
    required this.isAllTasksCompleted,
    required this.username,
    required this.tasks,
    required this.followingUids,
    required this.feedPosts,
    required this.postedFriends,
    required this.userNames,
    required this.userPhotos,
    required this.userStreaks,
    required this.userBadgeUrls,
    required this.userBadgeAnimations,
    required this.isRecommended,
    required this.totalPosts,
    this.user,
    this.taskSchedules = const {},
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeData &&
          runtimeType == other.runtimeType &&
          streak == other.streak &&
          postedToday == other.postedToday &&
          isAllTasksCompleted == other.isAllTasksCompleted &&
          username == other.username &&
          _listEquals(tasks, other.tasks) &&
          _listEquals(followingUids, other.followingUids) &&
          _listEquals(feedPosts, other.feedPosts) &&
          _listEquals(postedFriends, other.postedFriends) &&
          _mapEquals(userNames, other.userNames) &&
          _mapEquals(userPhotos, other.userPhotos) &&
          _mapEquals(userStreaks, other.userStreaks) &&
          _mapEquals(userBadgeUrls, other.userBadgeUrls) &&
          _mapEquals(userBadgeAnimations, other.userBadgeAnimations) &&
          isRecommended == other.isRecommended &&
          totalPosts == other.totalPosts &&
          _userEquals(user, other.user) &&
          _mapEquals(taskSchedules, other.taskSchedules);

  @override
  int get hashCode =>
      streak.hashCode ^
      postedToday.hashCode ^
      isAllTasksCompleted.hashCode ^
      username.hashCode ^
      tasks.hashCode ^
      followingUids.hashCode ^
      feedPosts.hashCode ^
      postedFriends.hashCode ^
      userNames.hashCode ^
      userPhotos.hashCode ^
      userStreaks.hashCode ^
      userBadgeUrls.hashCode ^
      userBadgeAnimations.hashCode ^
      isRecommended.hashCode ^
      totalPosts.hashCode ^
      user.hashCode ^
      taskSchedules.hashCode;

  bool _listEquals(List? a, List? b) {
    if (identical(a, b)) return true;
    if (a == null) return b == null;
    if (b == null || a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool _mapEquals(Map? a, Map? b) {
    if (identical(a, b)) return true;
    if (a == null) return b == null;
    if (b == null || a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key)) return false;
      final valA = a[key];
      final valB = b[key];
      if (valA is List && valB is List) {
        if (!_listEquals(valA, valB)) return false;
      } else if (valA is Map && valB is Map) {
        if (!_mapEquals(valA, valB)) return false;
      } else if (valA != valB) {
        return false;
      }
    }
    return true;
  }

  bool _userEquals(AppUser? a, AppUser? b) {
    if (identical(a, b)) return true;
    if (a == null) return b == null;
    if (b == null) return false;
    return a.uid == b.uid &&
        a.username == b.username &&
        a.displayName == b.displayName &&
        a.streak == b.streak &&
        a.streakProtections == b.streakProtections &&
        _mapEquals(a.taskSchedules, b.taskSchedules);
  }

  Map<String, dynamic> toJson() {
    return {
      'streak': streak,
      'postedToday': postedToday,
      'isAllTasksCompleted': isAllTasksCompleted,
      'username': username,
      'tasks': tasks.map((t) => {
        'title': t.title,
        'trigger': t.trigger,
        'frequencyType': t.frequencyType.name,
        'targetCount': t.targetCount,
        'isOneTime': t.isOneTime,
        'isSeason': t.isSeason,
        'seasonId': t.seasonId,
        'completedAt': t.completedAt?.toIso8601String(),
      }).toList(),
      'followingUids': followingUids,
      'feedPosts': feedPosts.map((p) => {
         'id': p.id,
         'userId': p.userId,
         'imageUrl': p.imageUrl,
         'taskName': p.taskName,
         'caption': p.caption,
         'createdAt': p.createdAt.toIso8601String(),
         'expiresAt': p.expiresAt.toIso8601String(),
         'reactionCount': p.reactionCount,
         'emojiReactedUserIds': p.emojiReactedUserIds,
         'userReactions': p.userReactions,
         'bgmUrl': p.bgmUrl,
         'bgmTitle': p.bgmTitle,
         'bgmArtist': p.bgmArtist,
         'bgmArtworkUrl': p.bgmArtworkUrl,
         'thumbnailUrl': p.thumbnailUrl,
         'taskId': p.taskId,
         'isSecret': p.isSecret,
         'isPublic': p.isPublic,
         'isRescuePost': p.isRescuePost,
         'captureSource': p.captureSource,
      }).toList(),
      'postedFriends': postedFriends,
      'userNames': userNames,
      'userPhotos': userPhotos,
      'userStreaks': userStreaks,
      'userBadgeUrls': userBadgeUrls,
      'userBadgeAnimations': userBadgeAnimations,
      'isRecommended': isRecommended,
      'totalPosts': totalPosts,
      'user': user != null ? {'uid': user!.uid, ...user!.toJson()} : null,
      'taskSchedules': taskSchedules,
    };
  }

  factory HomeData.fromJson(Map<String, dynamic> json) {
    return HomeData(
      streak: json['streak'] as int? ?? 0,
      postedToday: json['postedToday'] as bool? ?? false,
      isAllTasksCompleted: json['isAllTasksCompleted'] as bool? ?? false,
      username: json['username'] as String? ?? '',
      tasks: (json['tasks'] as List<dynamic>? ?? []).map((t) {
        final freqStr = t['frequencyType']?.toString();
        TaskFrequencyType freq = TaskFrequencyType.daily;
        if (freqStr == 'weeklyTarget' || freqStr == 'weekly') {
          freq = TaskFrequencyType.weeklyTarget;
        } else if (freqStr == 'monthlyTarget' || freqStr == 'monthly') {
          freq = TaskFrequencyType.monthlyTarget;
        }
        return AppTask(
          title: t['title'] as String? ?? '',
          trigger: t['trigger'] as String?,
          frequencyType: freq,
          targetCount: (t['targetCount'] as num?)?.toInt() ?? 1,
          isOneTime: t['isOneTime'] as bool? ?? false,
          isSeason: t['isSeason'] as bool? ?? false,
          seasonId: t['seasonId'] as String?,
          completedAt: t['completedAt'] != null ? DateTime.tryParse(t['completedAt']) : null,
        );
      }).toList(),
      followingUids: (json['followingUids'] as List<dynamic>? ?? []).cast<String>(),
      feedPosts: (json['feedPosts'] as List<dynamic>? ?? []).map((p) => Post(
         id: p['id'] as String? ?? '',
         userId: p['userId'] as String? ?? '',
         imageUrl: p['imageUrl'] as String?,
         taskName: p['taskName'] as String? ?? '',
         caption: p['caption'] as String?,
         createdAt: p['createdAt'] != null ? DateTime.tryParse(p['createdAt']) ?? DateTime.now() : DateTime.now(),
         expiresAt: p['expiresAt'] != null ? DateTime.tryParse(p['expiresAt']) ?? DateTime.now() : DateTime.now(),
         reactionCount: p['reactionCount'] as int? ?? 0,
         emojiReactedUserIds: (p['emojiReactedUserIds'] as List<dynamic>? ?? []).cast<String>(),
         userReactions: Map<String, String>.from(p['userReactions'] ?? {}),
         bgmUrl: p['bgmUrl'] as String?,
         bgmTitle: p['bgmTitle'] as String?,
         bgmArtist: p['bgmArtist'] as String?,
         bgmArtworkUrl: p['bgmArtworkUrl'] as String?,
         thumbnailUrl: p['thumbnailUrl'] as String?,
         taskId: p['taskId'] as String?,
         isSecret: p['isSecret'] as bool? ?? false,
         isPublic: p['isPublic'] as bool? ?? false,
         isRescuePost: p['isRescuePost'] as bool? ?? false,
         captureSource: p['captureSource'] as String?,
      )).toList(),
      postedFriends: (json['postedFriends'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>(),
      userNames: Map<String, String>.from(json['userNames'] ?? {}),
      userPhotos: Map<String, String?>.from(json['userPhotos'] ?? {}),
      userStreaks: Map<String, int>.from(json['userStreaks'] ?? {}),
      userBadgeUrls: Map<String, String?>.from(json['userBadgeUrls'] ?? {}),
      userBadgeAnimations: Map<String, String?>.from(json['userBadgeAnimations'] ?? {}),
      isRecommended: json['isRecommended'] as bool? ?? false,
      totalPosts: json['totalPosts'] as int? ?? 0,
      user: json['user'] != null && json['user'] is Map<String, dynamic>
          ? AppUser.fromMap(
              (json['user'] as Map<String, dynamic>)['uid'] as String? ?? '',
              json['user'] as Map<String, dynamic>,
            )
          : null,
      taskSchedules: (json['taskSchedules'] as Map<String, dynamic>?)?.map(
            (k, v) => MapEntry(
              k,
              (v as List<dynamic>).map((e) => e.toString()).toList(),
            ),
          ) ??
          const {},
    );
  }
}

final postUpdateProvider = StreamProvider.autoDispose<void>((ref) {
  return PostService.instance.updateStream;
});

final homeDataProvider = StreamProvider.autoDispose<HomeData>((ref) async* {
  // PostService からの更新信号を監視。信号が届くたびにこの Provider は再実行される。
  ref.watch(postUpdateProvider);
  
  final postService = PostService.instance;
  final myUid = FirebaseAuth.instance.currentUser?.uid;
  if (myUid == null) return;

  final prefs = await SharedPreferences.getInstance();
  final cacheKey = 'homeData_$myUid';

  final now = DateTime.now();
  final todayStr = DateHelper.toDateString(now);

  // 1. まずローカルキャッシュから即座に表示（ゼロ・ディレイ起動）
  HomeData? initialData;
  bool isDateChanged = false;

  final cachedDate = prefs.getString('${cacheKey}_date');
  if (cachedDate != todayStr) {
    isDateChanged = true;
  }

  final cachedStr = prefs.getString(cacheKey);
  if (cachedStr != null) {
    try {
      final cachedJson = jsonDecode(cachedStr) as Map<String, dynamic>;
      initialData = HomeData.fromJson(cachedJson);
    } catch (e) {
      debugPrint('HomeData cache decode error: $e');
    }
  }

  if (initialData != null) {
    if (isDateChanged) {
      // 日付が変わっている場合は、日付依存のデータをリセットして表示のフラッシュを防ぐ
      final resetTasks = initialData.tasks.map((task) {
        if (task.completedAt != null) {
          final cat = task.completedAt!;
          final isToday = cat.year == now.year && cat.month == now.month && cat.day == now.day;
          if (!isToday) {
            return task.copyWith(completedAt: null);
          }
        }
        return task;
      }).toList();

      initialData = HomeData(
        streak: initialData.streak,
        postedToday: false,
        isAllTasksCompleted: false,
        username: initialData.username,
        tasks: resetTasks,
        followingUids: initialData.followingUids,
        feedPosts: const [],
        postedFriends: const [],
        userNames: initialData.userNames,
        userPhotos: initialData.userPhotos,
        userStreaks: initialData.userStreaks,
        userBadgeUrls: initialData.userBadgeUrls,
        userBadgeAnimations: initialData.userBadgeAnimations,
        isRecommended: initialData.isRecommended,
        totalPosts: initialData.totalPosts,
        user: initialData.user,
        taskSchedules: initialData.taskSchedules,
      );
    }
    yield initialData;
  }
  
  // 2. 裏でFirestoreから最新データを取得
  try {
    final initialParallelResults = await Future.wait([
      postService.getHomeData(),
      BlockService.instance.getBlockedUids(),
    ]);
    final homeDataMap = initialParallelResults[0] as Map<String, dynamic>;
    final blockedUids = initialParallelResults[1] as List<String>;

    final allFriendUids = (homeDataMap['friends'] as List<dynamic>?)?.cast<String>() ?? [];

    // ブロックしたユーザーをフィードから除外
    final friendUids = allFriendUids
        .where((uid) => !blockedUids.contains(uid))
        .toList();

    // 自分のステータスも含めてフレンド情報を取得
    final uidsToFetch = List<String>.from(friendUids);
    if (!uidsToFetch.contains(myUid)) {
      uidsToFetch.add(myUid);
    }

    // フィード投稿とフレンドの詳細情報を一括（並列）で取得して高速化
    final parallelResults = await Future.wait([
      postService.getAllFriendsPosts(friendUids, includeMe: false),
      postService.getFriendsListFromUids(uidsToFetch),
    ]);
    final feedPosts = parallelResults[0] as List<Post>;
    final friendStatuses = parallelResults[1] as List<Map<String, dynamic>>;

    final names = <String, String>{};
    final photos = <String, String?>{};
    final streaks = <String, int>{};
    final badgeUrls = <String, String?>{};
    final badgeAnimations = <String, String?>{};
    for (final f in friendStatuses) {
      final uid = f['uid'] as String;
      names[uid] = f['username'] as String;
      photos[uid] = f['photoUrl'] as String?;
      streaks[uid] = (f['streak'] as num?)?.toInt() ?? 0;
      badgeUrls[uid] = f['equippedBadgeUrl'] as String?;
      badgeAnimations[uid] = f['equippedBadgeAnimation'] as String?;
    }

    // 4. 投稿済みのフレンドを抽出
    final postedFriends = <Map<String, dynamic>>[];
    final seenUids = <String>{};
    for (final post in feedPosts) {
      if (!seenUids.contains(post.userId)) {
        seenUids.add(post.userId);
        postedFriends.add({
          'uid': post.userId,
          'username': names[post.userId] ?? 'Unknown',
          'photoUrl': photos[post.userId],
        });
      }
    }

    final latestData = HomeData(
      streak: homeDataMap['streak'] as int? ?? 0,
      postedToday: homeDataMap['postedToday'] as bool? ?? false,
      isAllTasksCompleted: homeDataMap['isAllTasksCompleted'] as bool? ?? false,
      username: homeDataMap['username'] as String? ?? '',
      tasks: (homeDataMap['tasks'] as List<dynamic>?)?.cast<AppTask>() ?? [],
      followingUids: friendUids,
      feedPosts: feedPosts,
      postedFriends: postedFriends,
      userNames: names,
      userPhotos: photos,
      userStreaks: streaks,
      userBadgeUrls: badgeUrls,
      userBadgeAnimations: badgeAnimations,
      isRecommended: homeDataMap['isRecommended'] as bool? ?? false,
      totalPosts: homeDataMap['totalPosts'] as int? ?? 0,
      user: homeDataMap['user'] as AppUser?,
      taskSchedules: (homeDataMap['taskSchedules'] as Map<String, dynamic>?)?.map(
            (k, v) => MapEntry(k, (v as List<dynamic>).map((e) => e.toString()).toList()),
          ) ??
          (homeDataMap['user'] as AppUser?)?.taskSchedules ??
          const {},
    );

    // 3. 取得した最新データをキャッシュに保存し、UIへ反映
    try {
      prefs.setString(cacheKey, jsonEncode(latestData.toJson()));
      prefs.setString('${cacheKey}_date', todayStr);
    } catch (cacheError) {
      debugPrint('Failed to save HomeData cache (non-fatal): $cacheError');
    }
    yield latestData;
  } catch (e) {
    debugPrint('HomeDataProvider background fetch error (fallback to cache): $e');
    if (initialData != null) {
      // キャッシュが存在する場合はキャッシュをそのまま維持
      yield initialData;
    } else {
      rethrow;
    }
  }
});

/// キャッシュ内の特定の投稿のリアクション情報を更新します
Future<void> updateHomeDataCacheWithReaction(
  String myUid,
  String postId, {
  String? emoji,
  int? flameIncrement,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final cacheKey = 'homeData_$myUid';
  final cachedStr = prefs.getString(cacheKey);
  if (cachedStr == null) return;

  try {
    final cachedJson = jsonDecode(cachedStr) as Map<String, dynamic>;
    final homeData = HomeData.fromJson(cachedJson);

    final updatedFeedPosts = homeData.feedPosts.map((post) {
      if (post.id == postId) {
        if (emoji != null) {
          final newUserReactions = Map<String, String>.from(post.userReactions);
          newUserReactions[myUid] = emoji;
          final updatedIds = List<String>.from(post.emojiReactedUserIds);
          if (!updatedIds.contains(myUid)) updatedIds.add(myUid);
          return post.copyWith(
            userReactions: newUserReactions,
            emojiReactedUserIds: updatedIds,
          );
        } else if (flameIncrement != null) {
          return post.copyWith(
            reactionCount: post.reactionCount + flameIncrement,
          );
        }
      }
      return post;
    }).toList();

    final updatedHomeData = HomeData(
      streak: homeData.streak,
      postedToday: homeData.postedToday,
      isAllTasksCompleted: homeData.isAllTasksCompleted,
      username: homeData.username,
      tasks: homeData.tasks,
      followingUids: homeData.followingUids,
      feedPosts: updatedFeedPosts,
      postedFriends: homeData.postedFriends,
      userNames: homeData.userNames,
      userPhotos: homeData.userPhotos,
      userStreaks: homeData.userStreaks,
      userBadgeUrls: homeData.userBadgeUrls,
      userBadgeAnimations: homeData.userBadgeAnimations,
      isRecommended: homeData.isRecommended,
      totalPosts: homeData.totalPosts,
      user: homeData.user,
      taskSchedules: homeData.taskSchedules,
    );

    await prefs.setString(cacheKey, jsonEncode(updatedHomeData.toJson()));
  } catch (e) {
    debugPrint('Failed to update HomeData cache with reaction: $e');
  }
}

