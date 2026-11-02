import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:v_effect/models/app_user.dart';
import 'package:v_effect/models/app_task.dart';
import 'package:v_effect/models/post.dart';
import 'package:v_effect/providers/home_provider.dart';

void main() {
  test('HomeData.toJson with AppUser containing task with completedAt throws or serializes', () {
    final user = AppUser(
      uid: 'u1',
      username: 'user1',
      tasks: [
        AppTask(
          title: 'task1',
          completedAt: DateTime.now(),
        ),
      ],
      mutualFires: {
        'f1': DateTime.now(),
      },
    );

    final rescuePost = Post(
      id: 'p_rescue',
      userId: 'u1',
      taskName: 'task1',
      createdAt: DateTime(2026, 11, 2, 10, 0),
      expiresAt: DateTime(2026, 11, 3, 0, 0),
      reactionCount: 42,
      isPublic: true,
      isRescuePost: true,
    );

    final homeData = HomeData(
      streak: 5,
      postedToday: true,
      isAllTasksCompleted: false,
      username: 'user1',
      tasks: [],
      followingUids: [],
      feedPosts: [rescuePost],
      postedFriends: [],
      userNames: {},
      userPhotos: {},
      userStreaks: {},
      userBadgeUrls: {},
      userBadgeAnimations: {},
      isRecommended: false,
      totalPosts: 0,
      user: user,
    );

    final jsonMap = homeData.toJson();
    final jsonStr = jsonEncode(jsonMap);
    final decodedMap = jsonDecode(jsonStr) as Map<String, dynamic>;
    final restoredHomeData = HomeData.fromJson(decodedMap);

    expect(restoredHomeData.user, isNotNull);
    expect(restoredHomeData.user!.username, equals('user1'));
    expect(restoredHomeData.user!.tasks.first.title, equals('task1'));
    expect(restoredHomeData.user!.tasks.first.completedAt, isNotNull);
    expect(restoredHomeData.user!.mutualFires['f1'], isNotNull);

    // 救済投稿フラグ (isRescuePost) と公開フラグ (isPublic) がキャッシュ復元後も維持されること
    expect(restoredHomeData.feedPosts, hasLength(1));
    expect(restoredHomeData.feedPosts.first.isRescuePost, isTrue);
    expect(restoredHomeData.feedPosts.first.isPublic, isTrue);
  });

  test('Post.copyWith and equality preserve and detect isRescuePost', () {
    final post = Post(
      id: 'p1',
      userId: 'u1',
      taskName: '筋トレ',
      createdAt: DateTime(2026, 11, 2, 10, 0),
      expiresAt: DateTime(2026, 11, 3, 0, 0),
      reactionCount: 10,
      isRescuePost: true,
    );

    // リアクション更新時 (copyWith) に isRescuePost が true のまま維持されること
    final updatedPost = post.copyWith(
      reactionCount: 20,
      userReactions: {'u2': '👍'},
      emojiReactedUserIds: ['u2'],
    );
    expect(updatedPost.isRescuePost, isTrue);
    expect(updatedPost.reactionCount, 20);

    // 救済完了時 (isRescuePost: false) に等価比較 (==) で変更が検知されること
    final finishedRescuePost = post.copyWith(isRescuePost: false);
    expect(finishedRescuePost.isRescuePost, isFalse);
    expect(finishedRescuePost == post, isFalse);
  });
}
