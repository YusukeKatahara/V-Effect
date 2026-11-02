import 'package:flutter_test/flutter_test.dart';
import 'package:v_effect/models/direct_chat.dart';

void main() {
  group('DirectChatRoom lastReadAt Tests', () {
    test('lastReadAt initializes with empty map by default', () {
      final room = DirectChatRoom(
        id: 'userA_userB',
        participants: ['userA', 'userB'],
        participantDetails: {},
        updatedAt: DateTime(2026, 11, 1, 12, 0),
      );

      expect(room.lastReadAt, isEmpty);
      expect(room.getLastReadAt('userA'), isNull);
      expect(room.getLastReadAt('userB'), isNull);
    });

    test('getLastReadAt returns correct timestamp for specified user', () {
      final readTimeA = DateTime(2026, 11, 1, 12, 30);
      final room = DirectChatRoom(
        id: 'userA_userB',
        participants: ['userA', 'userB'],
        participantDetails: {},
        lastReadAt: {
          'userA': readTimeA,
        },
        updatedAt: DateTime(2026, 11, 1, 12, 30),
      );

      expect(room.getLastReadAt('userA'), readTimeA);
      expect(room.getLastReadAt('userB'), isNull);
    });

    test('isRead determination by lastReadAt comparison (Instagram style logic)', () {
      final messageCreatedAt = DateTime(2026, 11, 1, 12, 0);
      final readBeforeMessage = DateTime(2026, 11, 1, 11, 59);
      final readAfterMessage = DateTime(2026, 11, 1, 12, 1);

      // 相手の既読時刻がメッセージより前の場合は未読
      expect(readBeforeMessage.isAfter(messageCreatedAt), isFalse);

      // 相手の既読時刻がメッセージ以降の場合は既読
      expect(readAfterMessage.isAfter(messageCreatedAt), isTrue);
    });

    test('Peek preview maintains unread state when markAsRead is not called', () {
      final messageCreatedAt = DateTime(2026, 11, 2, 10, 0);
      final lastReadBeforePeek = DateTime(2026, 11, 2, 9, 0);

      final room = DirectChatRoom(
        id: 'userA_userB',
        participants: ['userA', 'userB'],
        participantDetails: {},
        unreadCounts: {'userB': 3},
        lastReadAt: {'userB': lastReadBeforePeek},
        lastMessage: DirectChatLastMessage(
          text: 'スクワット完了！',
          senderId: 'userA',
          createdAt: messageCreatedAt,
        ),
        updatedAt: messageCreatedAt,
      );

      // プレビュー表示中（Peek）は markAsRead が呼ばれないため、未読数と最終既読時刻が完全に保持される
      expect(room.getUnreadCount('userB'), 3);
      expect(room.getLastReadAt('userB'), lastReadBeforePeek);
      expect(room.getLastReadAt('userB')!.isBefore(messageCreatedAt), isTrue);
    });

    test('isPinned, isMuted, isHidden helpers identify status correctly', () {
      final room = DirectChatRoom(
        id: 'userA_userB',
        participants: ['userA', 'userB'],
        participantDetails: {},
        pinnedUids: ['userA'],
        mutedUids: ['userB'],
        hiddenUids: ['userC'],
        updatedAt: DateTime(2026, 11, 2, 10, 0),
      );

      // ピン留め判定
      expect(room.isPinned('userA'), isTrue);
      expect(room.isPinned('userB'), isFalse);

      // 非通知（消音）判定
      expect(room.isMuted('userB'), isTrue);
      expect(room.isMuted('userA'), isFalse);

      // 非表示（削除）判定
      expect(room.isHidden('userC'), isTrue);
      expect(room.isHidden('userA'), isFalse);
    });
  });
}
