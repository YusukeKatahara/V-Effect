import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/direct_chat.dart';
import 'push_notification_service.dart';

/// ダイレクトメッセージの送受信・Firestore通信を担当するサービスクラス
class DirectChatService {
  DirectChatService._();
  static final DirectChatService instance = DirectChatService._();

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _chatsCollection =>
      _firestore.collection('direct_chats');

  /// 自分が参加しているチャットルーム一覧をリアルタイム購読（クライアント側ソートでインデックス依存を排除）
  Stream<List<DirectChatRoom>> getRoomsStream(String currentUid) {
    if (currentUid.isEmpty) return Stream.value([]);
    return _chatsCollection
        .where('participants', arrayContains: currentUid)
        .snapshots()
        .map((snapshot) {
      final rooms = snapshot.docs
          .map((doc) => DirectChatRoom.fromFirestore(doc))
          .where((room) => !room.isHidden(currentUid)) // 削除（非表示）されたトークを除外
          .toList();

      // ソート順: 1. ピン留めされているトークを上部に固定, 2. 更新日時の新しい順
      rooms.sort((a, b) {
        final aPinned = a.isPinned(currentUid);
        final bPinned = b.isPinned(currentUid);
        if (aPinned && !bPinned) return -1;
        if (!aPinned && bPinned) return 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
      return rooms;
    }).handleError((error) {
      debugPrint('DirectChatService getRoomsStream error (suppressed): $error');
      return <DirectChatRoom>[];
    });
  }

  /// 指定したチャットルーム単体をリアルタイム購読（相手の既読状況・メタデータ同期用）
  Stream<DirectChatRoom?> getRoomStream(String chatId) {
    if (chatId.isEmpty) return Stream.value(null);
    return _chatsCollection.doc(chatId).snapshots().map((doc) {
      if (!doc.exists) return null;
      return DirectChatRoom.fromFirestore(doc);
    }).handleError((error) {
      debugPrint('DirectChatService getRoomStream error (suppressed): $error');
      return null;
    });
  }

  /// 指定したチャットルームのメッセージ一覧をリアルタイム購読（最新順）
  Stream<List<DirectChatMessage>> getMessagesStream(String chatId, {int limit = 50}) {
    if (chatId.isEmpty) return Stream.value([]);
    return _chatsCollection
        .doc(chatId)
        .collection('messages')
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map((doc) => DirectChatMessage.fromFirestore(doc))
          .toList();
    }).handleError((error) {
      debugPrint('DirectChatService getMessagesStream error (suppressed): $error');
      return <DirectChatMessage>[];
    });
  }

  /// 全チャットの自分宛ての未読合計件数をリアルタイム購読
  Stream<int> getTotalUnreadCountStream(String currentUid) {
    if (currentUid.isEmpty) return Stream.value(0);
    return _chatsCollection
        .where('participants', arrayContains: currentUid)
        .snapshots()
        .map((snapshot) {
      int total = 0;
      for (final doc in snapshot.docs) {
        final room = DirectChatRoom.fromFirestore(doc);
        total += room.getUnreadCount(currentUid);
      }
      return total;
    }).handleError((error) {
      debugPrint('DirectChatService getTotalUnreadCountStream error (suppressed): $error');
      return 0;
    });
  }

  /// チャットルームを取得または初期化
  Future<DirectChatRoom> getOrCreateRoom({
    required String currentUid,
    required String otherUid,
    required String currentUserName,
    String? currentUserPhoto,
    required String otherUserName,
    String? otherUserPhoto,
  }) async {
    final roomId = DirectChatRoom.generateRoomId(currentUid, otherUid);
    final roomDoc = await _chatsCollection.doc(roomId).get();

    if (roomDoc.exists) {
      return DirectChatRoom.fromFirestore(roomDoc);
    }

    final newRoom = DirectChatRoom(
      id: roomId,
      participants: [currentUid, otherUid],
      participantDetails: {
        currentUid: DirectChatParticipant(
          uid: currentUid,
          name: currentUserName,
          photoUrl: currentUserPhoto,
        ),
        otherUid: DirectChatParticipant(
          uid: otherUid,
          name: otherUserName,
          photoUrl: otherUserPhoto,
        ),
      },
      unreadCounts: {
        currentUid: 0,
        otherUid: 0,
      },
      lastReadAt: {
        currentUid: DateTime.now(),
        otherUid: DateTime.now(),
      },
      updatedAt: DateTime.now(),
    );

    await _chatsCollection.doc(roomId).set(newRoom.toFirestore());
    return newRoom;
  }

  /// メッセージを送信
  Future<void> sendMessage({
    required String chatId,
    required String senderId,
    required String otherUid,
    required String text,
    required DirectChatParticipant senderInfo,
    required DirectChatParticipant receiverInfo,
    String? replyPostId,
    String? replyPostImageUrl,
    String? replyPostTaskName,
    String? replyNoteText,
  }) async {
    final trimmedText = text.trim();
    if (trimmedText.isEmpty) return;
    if (trimmedText.length > 500) {
      throw ArgumentError('Message must be 500 characters or less.');
    }

    final now = DateTime.now();
    final messageRef = _chatsCollection.doc(chatId).collection('messages').doc();

    final messageData = DirectChatMessage(
      id: messageRef.id,
      senderId: senderId,
      text: trimmedText,
      createdAt: now,
      isRead: false,
      replyPostId: replyPostId,
      replyPostImageUrl: replyPostImageUrl,
      replyPostTaskName: replyPostTaskName,
      replyNoteText: replyNoteText,
    );

    final batch = _firestore.batch();

    // 1. メッセージドキュメントの作成
    batch.set(messageRef, messageData.toFirestore());

    // 2. チャットルームのメタデータ更新（最終メッセージ、未読インクリメント、更新日時）
    final roomRef = _chatsCollection.doc(chatId);
    batch.set(
      roomRef,
      {
        'participants': [senderId, otherUid],
        'participantDetails': {
          senderId: senderInfo.toMap(),
          otherUid: receiverInfo.toMap(),
        },
        'lastMessage': {
          'text': trimmedText,
          'senderId': senderId,
          'createdAt': FieldValue.serverTimestamp(),
        },
        'unreadCounts.$otherUid': FieldValue.increment(1),
        'unreadCounts.$senderId': 0,
        'lastReadAt.$senderId': FieldValue.serverTimestamp(),
        'hiddenUids': FieldValue.arrayRemove([senderId, otherUid]), // 新着メッセージで非表示を解除
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );

    await batch.commit();
  }

  /// 未読メッセージを既読にする（タイムスタンプ・カーソル方式により1回のWriteで完了）
  Future<void> markAsRead({
    required String chatId,
    required String currentUid,
  }) async {
    if (chatId.isEmpty || currentUid.isEmpty) return;
    try {
      final roomRef = _chatsCollection.doc(chatId);
      final roomSnap = await roomRef.get();
      if (!roomSnap.exists) {
        // まだメッセージが送信されていない新規チャットの場合は何もしない
        return;
      }

      // 未読数を0にリセットし、自分の最終閲覧タイムスタンプを現在時刻に更新
      await roomRef.update({
        'unreadCounts.$currentUid': 0,
        'lastReadAt.$currentUid': FieldValue.serverTimestamp(),
      });

      // アプリ内通知欄の該当DM通知ドキュメント（dm_{currentUid}_{chatId}）も削除して通知欄をクリーンアップ
      final notifDocId = 'dm_${currentUid}_$chatId';
      await _firestore.collection('notifications').doc(notifDocId).delete().catchError((e) {
        debugPrint('DirectChatService delete notification error (suppressed): $e');
      });

      // OS通知センターに残っている該当チャットのプッシュ通知をピンポイントで消去
      await PushNotificationService.instance.clearChatNotifications(chatId);

      // 未読件数が減少したため、アプリアイコンバッジを最新状態に再同期
      await PushNotificationService.instance.syncBadgeCount();
    } catch (e) {
      debugPrint('DirectChatService markAsRead error (suppressed): $e');
    }
  }

  /// チャット履歴の削除（ルームとメッセージの削除）
  Future<void> deleteRoom(String chatId) async {
    final roomRef = _chatsCollection.doc(chatId);
    final messages = await roomRef.collection('messages').limit(100).get();
    final batch = _firestore.batch();
    for (final doc in messages.docs) {
      batch.delete(doc.reference);
    }
    batch.delete(roomRef);
    await batch.commit();
  }

  /// メッセージへのリアクションをトグル（追加・更新・削除）
  Future<void> toggleReaction({
    required String chatId,
    required String messageId,
    required String uid,
    required String emoji,
  }) async {
    if (chatId.isEmpty || messageId.isEmpty || uid.isEmpty) return;
    try {
      final messageRef = _chatsCollection.doc(chatId).collection('messages').doc(messageId);
      final docSnap = await messageRef.get();
      if (!docSnap.exists) return;

      final reactions = (docSnap.data()?['reactions'] as Map<String, dynamic>?) ?? {};
      if (reactions[uid] == emoji) {
        // 同じ絵文字が既に付いている場合は解除（削除）
        await messageRef.update({
          'reactions.$uid': FieldValue.delete(),
        });
      } else {
        // 新規付与または別絵文字へ更新
        await messageRef.update({
          'reactions.$uid': emoji,
        });
      }
    } catch (e) {
      debugPrint('DirectChatService toggleReaction error: $e');
    }
  }

  /// チャットルームのピン留め状態を切り替え
  Future<void> togglePin({
    required String chatId,
    required String uid,
    required bool isPinned,
  }) async {
    if (chatId.isEmpty || uid.isEmpty) return;
    try {
      await _chatsCollection.doc(chatId).update({
        'pinnedUids': isPinned
            ? FieldValue.arrayUnion([uid])
            : FieldValue.arrayRemove([uid]),
      });
    } catch (e) {
      debugPrint('DirectChatService togglePin error: $e');
    }
  }

  /// チャットルームの非通知（ミュート）状態を切り替え
  Future<void> toggleMute({
    required String chatId,
    required String uid,
    required bool isMuted,
  }) async {
    if (chatId.isEmpty || uid.isEmpty) return;
    try {
      await _chatsCollection.doc(chatId).update({
        'mutedUids': isMuted
            ? FieldValue.arrayUnion([uid])
            : FieldValue.arrayRemove([uid]),
      });
    } catch (e) {
      debugPrint('DirectChatService toggleMute error: $e');
    }
  }

  /// トークを自分の一覧から削除（非表示）にする
  Future<void> hideRoom({
    required String chatId,
    required String uid,
  }) async {
    if (chatId.isEmpty || uid.isEmpty) return;
    try {
      await _chatsCollection.doc(chatId).update({
        'hiddenUids': FieldValue.arrayUnion([uid]),
      });
    } catch (e) {
      debugPrint('DirectChatService hideRoom error: $e');
    }
  }
}
