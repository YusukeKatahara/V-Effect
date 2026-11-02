import 'package:cloud_firestore/cloud_firestore.dart';

/// チャット参加者の簡易プロフィール情報（非正規化データ）
class DirectChatParticipant {
  final String uid;
  final String name;
  final String? photoUrl;

  const DirectChatParticipant({
    required this.uid,
    required this.name,
    this.photoUrl,
  });

  factory DirectChatParticipant.fromMap(String uid, Map<String, dynamic>? data) {
    if (data == null) {
      return DirectChatParticipant(uid: uid, name: 'Unknown');
    }
    return DirectChatParticipant(
      uid: uid,
      name: (data['name'] as String?)?.isNotEmpty == true
          ? data['name'] as String
          : 'Unknown',
      photoUrl: data['photoUrl'] as String?,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'name': name,
      'photoUrl': photoUrl,
    };
  }
}

/// 最後のメッセージ情報
class DirectChatLastMessage {
  final String text;
  final String senderId;
  final DateTime createdAt;

  const DirectChatLastMessage({
    required this.text,
    required this.senderId,
    required this.createdAt,
  });

  factory DirectChatLastMessage.fromMap(Map<String, dynamic>? data) {
    if (data == null) {
      return DirectChatLastMessage(
        text: '',
        senderId: '',
        createdAt: DateTime.now(),
      );
    }
    DateTime parsedDate = DateTime.now();
    final rawDate = data['createdAt'];
    if (rawDate is Timestamp) {
      parsedDate = rawDate.toDate();
    } else if (rawDate is String) {
      parsedDate = DateTime.tryParse(rawDate) ?? DateTime.now();
    }

    return DirectChatLastMessage(
      text: (data['text'] as String?) ?? '',
      senderId: (data['senderId'] as String?) ?? '',
      createdAt: parsedDate,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'text': text,
      'senderId': senderId,
      'createdAt': Timestamp.fromDate(createdAt),
    };
  }
}

/// 1対1のダイレクトチャットルーム
class DirectChatRoom {
  final String id;
  final List<String> participants;
  final Map<String, DirectChatParticipant> participantDetails;
  final DirectChatLastMessage? lastMessage;
  final Map<String, int> unreadCounts;
  /// 各参加者が最後にチャットを開いた/読んだ日時（タイムスタンプカーソル方式）
  final Map<String, DateTime> lastReadAt;
  /// ピン留めしているユーザーのUID一覧
  final List<String> pinnedUids;
  /// 通知をオフ（非通知）にしているユーザーのUID一覧
  final List<String> mutedUids;
  /// トークを削除（自分の一覧から非表示）にしているユーザーのUID一覧
  final List<String> hiddenUids;
  final DateTime updatedAt;

  const DirectChatRoom({
    required this.id,
    required this.participants,
    required this.participantDetails,
    this.lastMessage,
    this.unreadCounts = const {},
    this.lastReadAt = const {},
    this.pinnedUids = const [],
    this.mutedUids = const [],
    this.hiddenUids = const [],
    required this.updatedAt,
  });

  /// ルームIDの生成ヘルパー（2人のUIDをソートして結合し重複を防ぐ）
  static String generateRoomId(String uidA, String uidB) {
    final sorted = [uidA, uidB]..sort();
    return '${sorted[0]}_${sorted[1]}';
  }

  /// 相手のユーザー情報を取得するヘルパー
  DirectChatParticipant? getOtherParticipant(String currentUid) {
    for (final p in participants) {
      if (p != currentUid) {
        return participantDetails[p] ?? DirectChatParticipant(uid: p, name: 'Unknown');
      }
    }
    return null;
  }

  /// 自分の未読件数を取得するヘルパー
  int getUnreadCount(String currentUid) {
    return unreadCounts[currentUid] ?? 0;
  }

  /// 指定したユーザーが最後にチャットを読んだ日時を取得
  DateTime? getLastReadAt(String uid) {
    return lastReadAt[uid];
  }

  /// 指定したユーザーがこのチャットをピン留めしているか
  bool isPinned(String uid) => pinnedUids.contains(uid);

  /// 指定したユーザーがこのチャットを非通知にしているか
  bool isMuted(String uid) => mutedUids.contains(uid);

  /// 指定したユーザーがこのチャットを非表示（削除）にしているか
  bool isHidden(String uid) => hiddenUids.contains(uid);

  factory DirectChatRoom.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};

    final participantsList = (data['participants'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];

    final detailsMap = <String, DirectChatParticipant>{};
    final rawDetails = data['participantDetails'] as Map<String, dynamic>?;
    if (rawDetails != null) {
      rawDetails.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          detailsMap[key] = DirectChatParticipant.fromMap(key, value);
        }
      });
    }

    final rawUnread = data['unreadCounts'] as Map<String, dynamic>?;
    final unreadMap = <String, int>{};
    if (rawUnread != null) {
      rawUnread.forEach((key, value) {
        if (value is num) {
          unreadMap[key] = value.toInt();
        }
      });
    }

    final rawLastRead = data['lastReadAt'] as Map<String, dynamic>?;
    final lastReadMap = <String, DateTime>{};
    if (rawLastRead != null) {
      rawLastRead.forEach((key, value) {
        if (value is Timestamp) {
          lastReadMap[key] = value.toDate();
        } else if (value is String) {
          final parsed = DateTime.tryParse(value);
          if (parsed != null) {
            lastReadMap[key] = parsed;
          }
        }
      });
    }

    DateTime parsedUpdated = DateTime.now();
    final rawUpdated = data['updatedAt'];
    if (rawUpdated is Timestamp) {
      parsedUpdated = rawUpdated.toDate();
    } else if (rawUpdated is String) {
      parsedUpdated = DateTime.tryParse(rawUpdated) ?? DateTime.now();
    }

    final pinnedUidsList = (data['pinnedUids'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];

    final mutedUidsList = (data['mutedUids'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];

    final hiddenUidsList = (data['hiddenUids'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];

    return DirectChatRoom(
      id: doc.id,
      participants: participantsList,
      participantDetails: detailsMap,
      lastMessage: data['lastMessage'] != null
          ? DirectChatLastMessage.fromMap(data['lastMessage'] as Map<String, dynamic>?)
          : null,
      unreadCounts: unreadMap,
      lastReadAt: lastReadMap,
      pinnedUids: pinnedUidsList,
      mutedUids: mutedUidsList,
      hiddenUids: hiddenUidsList,
      updatedAt: parsedUpdated,
    );
  }

  Map<String, dynamic> toFirestore() {
    final detailsData = <String, dynamic>{};
    participantDetails.forEach((key, value) {
      detailsData[key] = value.toMap();
    });

    final lastReadData = <String, dynamic>{};
    lastReadAt.forEach((key, value) {
      lastReadData[key] = Timestamp.fromDate(value);
    });

    return {
      'participants': participants,
      'participantDetails': detailsData,
      'lastMessage': lastMessage?.toMap(),
      'unreadCounts': unreadCounts,
      'lastReadAt': lastReadData,
      'pinnedUids': pinnedUids,
      'mutedUids': mutedUids,
      'hiddenUids': hiddenUids,
      'updatedAt': Timestamp.fromDate(updatedAt),
    };
  }
}

/// チャット内の個別メッセージ
class DirectChatMessage {
  final String id;
  final String senderId;
  final String text;
  final DateTime createdAt;
  final bool isRead;
  /// 言及・引用された投稿のID（ストーリーズ返信風UI用）
  final String? replyPostId;
  /// 言及・引用された投稿の画像URL（サムネイル優先）
  final String? replyPostImageUrl;
  /// 言及・引用された投稿のタスク名（例：「感謝を伝える」）
  final String? replyPostTaskName;
  /// 言及・引用された一言（V-Note）のテキスト（インスタのノート返信風UI用）
  final String? replyNoteText;
  /// メッセージに付与されたリアクション（uid -> emoji）
  final Map<String, String> reactions;

  static const String fieldSenderId = 'senderId';
  static const String fieldText = 'text';
  static const String fieldCreatedAt = 'createdAt';
  static const String fieldIsRead = 'isRead';
  static const String fieldReplyPostId = 'replyPostId';
  static const String fieldReplyPostImageUrl = 'replyPostImageUrl';
  static const String fieldReplyPostTaskName = 'replyPostTaskName';
  static const String fieldReplyNoteText = 'replyNoteText';
  static const String fieldReactions = 'reactions';

  const DirectChatMessage({
    required this.id,
    required this.senderId,
    required this.text,
    required this.createdAt,
    this.isRead = false,
    this.replyPostId,
    this.replyPostImageUrl,
    this.replyPostTaskName,
    this.replyNoteText,
    this.reactions = const {},
  });

  factory DirectChatMessage.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};

    DateTime parsedDate = DateTime.now();
    final rawDate = data[fieldCreatedAt];
    if (rawDate is Timestamp) {
      parsedDate = rawDate.toDate();
    } else if (rawDate is String) {
      parsedDate = DateTime.tryParse(rawDate) ?? DateTime.now();
    }

    final rawReactions = data[fieldReactions] as Map<String, dynamic>?;
    final parsedReactions = <String, String>{};
    if (rawReactions != null) {
      rawReactions.forEach((key, value) {
        if (value is String) {
          parsedReactions[key] = value;
        }
      });
    }

    return DirectChatMessage(
      id: doc.id,
      senderId: (data[fieldSenderId] as String?) ?? '',
      text: (data[fieldText] as String?) ?? '',
      createdAt: parsedDate,
      isRead: (data[fieldIsRead] as bool?) ?? false,
      replyPostId: data[fieldReplyPostId] as String?,
      replyPostImageUrl: data[fieldReplyPostImageUrl] as String?,
      replyPostTaskName: data[fieldReplyPostTaskName] as String?,
      replyNoteText: data[fieldReplyNoteText] as String?,
      reactions: parsedReactions,
    );
  }

  Map<String, dynamic> toFirestore() {
    final map = <String, dynamic>{
      fieldSenderId: senderId,
      fieldText: text,
      fieldCreatedAt: Timestamp.fromDate(createdAt),
      fieldIsRead: isRead,
    };
    if (replyPostId != null) map[fieldReplyPostId] = replyPostId;
    if (replyPostImageUrl != null) map[fieldReplyPostImageUrl] = replyPostImageUrl;
    if (replyPostTaskName != null) map[fieldReplyPostTaskName] = replyPostTaskName;
    if (replyNoteText != null) map[fieldReplyNoteText] = replyNoteText;
    if (reactions.isNotEmpty) map[fieldReactions] = reactions;
    return map;
  }
}

