import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:v_effect/models/post.dart';
import 'package:v_effect/providers/home_provider.dart';
import 'package:v_effect/services/wearable_capture_service.dart';

void main() {
  group('WearableCaptureService.isMetaGlassesExif', () {
    test('Ray-Ban Meta / Meta AI / Oakley Meta を正しく検知する', () {
      expect(
        WearableCaptureService.isMetaGlassesExif(
          'Meta AI',
          'Ray-Ban Meta Smart Glasses',
        ),
        isTrue,
      );
      expect(
        WearableCaptureService.isMetaGlassesExif(
          'Meta',
          'Ray-Ban Meta Gen 2',
        ),
        isTrue,
      );
      expect(
        WearableCaptureService.isMetaGlassesExif(
          null,
          'Oakley Meta Smart Glasses',
        ),
        isTrue,
      );
    });

    test('iPhone・他社カメラ・空値は誤検知しない', () {
      expect(
        WearableCaptureService.isMetaGlassesExif('Apple', 'iPhone 16 Pro'),
        isFalse,
      );
      expect(
        WearableCaptureService.isMetaGlassesExif('SONY', 'ILCE-7M4'),
        isFalse,
      );
      expect(WearableCaptureService.isMetaGlassesExif(null, null), isFalse);
      expect(WearableCaptureService.isMetaGlassesExif('', '   '), isFalse);
    });
  });

  group('WearableCaptureService.shouldSurfaceAsset', () {
    test('未処理の有効 Asset ID のみ true を返す', () {
      final handled = {'asset_1', 'asset_2'};
      expect(
        WearableCaptureService.shouldSurfaceAsset('asset_3', handled),
        isTrue,
      );
      expect(
        WearableCaptureService.shouldSurfaceAsset('asset_1', handled),
        isFalse,
      );
      expect(WearableCaptureService.shouldSurfaceAsset('', handled), isFalse);
      expect(WearableCaptureService.shouldSurfaceAsset(null, handled), isFalse);
    });
  });

  group('Post & HomeData captureSource serialization and compatibility', () {
    test('captureSource のシリアライズ・復元・copyWith・等価比較が正しく動作する', () {
      final metaPost = Post(
        id: 'p_meta',
        userId: 'u1',
        taskName: '筋トレ',
        createdAt: DateTime(2026, 12, 13, 8, 30),
        expiresAt: DateTime(2026, 12, 14, 0, 0),
        captureSource: Post.sourceMetaGlasses,
      );

      final homeData = HomeData(
        streak: 14,
        postedToday: true,
        isAllTasksCompleted: false,
        username: 'renn',
        tasks: const [],
        followingUids: const [],
        feedPosts: [metaPost],
        postedFriends: const [],
        userNames: const {},
        userPhotos: const {},
        userStreaks: const {},
        userBadgeUrls: const {},
        userBadgeAnimations: const {},
        isRecommended: false,
        totalPosts: 14,
      );

      final encoded = jsonEncode(homeData.toJson());
      final restored = HomeData.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );

      expect(restored.feedPosts, hasLength(1));
      expect(restored.feedPosts.first.captureSource, Post.sourceMetaGlasses);

      // copyWith で維持・変更検知できること
      final reacted = metaPost.copyWith(reactionCount: 5);
      expect(reacted.captureSource, Post.sourceMetaGlasses);

      final changedSource = metaPost.copyWith(
        captureSource: Post.sourceAppleWatchVCard,
      );
      expect(changedSource == metaPost, isFalse);
    });

    test('captureSource を持たない既存キャッシュ（後方互換）でも安全に復元できる', () {
      final legacyPostMap = {
        'id': 'p_legacy',
        'userId': 'u1',
        'taskName': '読書',
        'createdAt': DateTime(2026, 12, 13, 9, 0).toIso8601String(),
        'expiresAt': DateTime(2026, 12, 14, 0, 0).toIso8601String(),
        'reactionCount': 3,
        'emojiReactedUserIds': <String>[],
        'userReactions': <String, String>{},
      };

      final restored = HomeData.fromJson({
        'streak': 3,
        'postedToday': true,
        'isAllTasksCompleted': false,
        'username': 'renn',
        'tasks': const [],
        'followingUids': const [],
        'feedPosts': [legacyPostMap],
        'postedFriends': const [],
        'userNames': const {},
        'userPhotos': const {},
        'userStreaks': const {},
        'userBadgeUrls': const {},
        'userBadgeAnimations': const {},
        'isRecommended': false,
        'totalPosts': 3,
      });

      expect(restored.feedPosts, hasLength(1));
      expect(restored.feedPosts.first.captureSource, isNull);
    });
  });
}
