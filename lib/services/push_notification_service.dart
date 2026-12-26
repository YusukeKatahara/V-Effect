import 'dart:math' as math;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app_badger/flutter_app_badger.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'analytics_service.dart';
import '../config/routes.dart';
import '../models/app_notification.dart';
import '../main.dart';
import '../screens/chat/direct_chat_screen.dart';
import '../widgets/premium_notification_toast.dart';
import 'friend_service.dart';
import 'notification_service.dart';

/// バックグラウンドメッセージハンドラー（トップレベル関数である必要がある）
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // バックグラウンドではシステムが自動的に通知を表示するため、
  // 追加のUI処理は不要
  debugPrint('バックグラウンド通知受信: ${message.messageId}');
}

/// Firebase Cloud Messaging によるプッシュ通知を管理するサービス
///
/// - FCM トークンの取得・Firestore への保存
/// - フォアグラウンド通知の表示（flutter_local_notifications）
/// - バックグラウンド/終了状態の通知はシステムが自動処理
/// - ストリーク保護アラート: ストリーク切れを防ぐローカル通知をスケジュール
class PushNotificationService {
  static PushNotificationService get instance => _instance;
  static final PushNotificationService _instance =
      PushNotificationService._internal();
  factory PushNotificationService() => _instance;
  PushNotificationService._internal();

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;
  FirebaseFirestore get _db => FirebaseFirestore.instance;
  FirebaseAuth get _auth => FirebaseAuth.instance;
  FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  /// ネイティブOS通知制御用チャネル（チャット既読時の特定通知消去等）
  static const MethodChannel _notificationNativeChannel =
      MethodChannel('com.veffect.app/notifications');

  @visibleForTesting
  void setLocalNotificationsPluginForTesting(FlutterLocalNotificationsPlugin plugin) {
    _localNotifications = plugin;
  }

  bool _initialized = false;

  static const int _protectionAlertNotificationId1 = 1002;
  static const int _protectionAlertNotificationId2 = 1003;

  /// Android のフォアグラウンド通知チャンネル
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'veffect_notifications',
    'V EFFECT 通知',
    description: 'V EFFECT アプリからの通知',
    importance: Importance.high,
  );

  /// Android のダイレクトメッセージ通知チャンネル（最優先・専用サウンド）
  static const AndroidNotificationChannel _dmChannel = AndroidNotificationChannel(
    'veffect_dm_channel_v2',
    'ダイレクトメッセージ',
    description: 'フレンドからのダイレクトメッセージ通知',
    importance: Importance.max,
    enableVibration: true,
    playSound: true,
    sound: RawResourceAndroidNotificationSound('dm_notification'),
  );

  /// 初期化（アプリ起動時に1回呼び出す）
  Future<void> initialize() async {
    if (_initialized) return;

    // Web ではプッシュ通知をスキップ
    if (kIsWeb) {
      _initialized = true;
      return;
    }

    // タイムゾーンデータを初期化（zonedSchedule に必須）
    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Tokyo'));

    // バックグラウンドハンドラーの登録
    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

    // 以前はここで通知権限をリクエストしていましたが、
    // プッシュ通知推奨UI（プレ・モーダル）のタイミングに合わせるため
    // 初期化時の自動リクエストはスキップします。
    // await requestPermission();

    // ローカル通知の初期化（フォアグラウンド表示用）
    await _initializeLocalNotifications();

    // フォアグラウンドでの通知受信リスナー
    FirebaseMessaging.onMessage.listen(_handleForegroundMessage);

    // 通知タップによるアプリ起動を計測
    FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationOpen);
    // アプリ終了状態から通知タップで起動した場合
    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      _handleNotificationOpen(initialMessage);
    }

    // FCM トークンを保存
    await saveFcmToken();

    // トークン更新時にも即座に保存・同期
    _messaging.onTokenRefresh.listen((newToken) {
      debugPrint('FCM Token refreshed: $newToken');
      saveFcmToken(newToken);
    });

    // 起動時にバッジを未読件数に正しく同期（未読DMなどの通知を消去せずに保持）
    await syncBadgeCount();

    // 保護アラートのスケジュールを復元（既ログインユーザー向け）
    await restoreProtectionAlertSchedule();

    // タスク別の毎日リマインダー通知を復元
    await restoreDailyTaskReminders();

    _initialized = true;
  }

  /// 特定のチャット（chatId）に関するOS通知センターの通知をピンポイントで消去する
  ///
  /// チャット画面を開いて既読にした際に呼び出すことで、
  /// iOS（UNUserNotificationCenter）およびAndroid（NotificationManager）から
  /// 該当チャットの未読通知のみをトレイから消去します。
  Future<void> clearChatNotifications(String chatId) async {
    if (kIsWeb || chatId.isEmpty) return;
    try {
      await _notificationNativeChannel.invokeMethod('clearChatNotifications', {
        'chatId': chatId,
      });
      debugPrint('OS通知センターからチャット通知を消去完了: chatId=$chatId');
    } catch (e) {
      debugPrint('チャット通知消去エラー（非致命的）: $e');
    }
  }

  /// 通知センターから全通知・バッジを強制消去する（ログアウト時等に使用）
  /// ※通常のフォアグラウンド復帰時は、未読DM通知を消さないために [syncBadgeCount] を使用すること
  Future<void> resetBadge() async {
    if (kIsWeb) return;
    try {
      // cancelAll() は未来のスケジュールも消してしまうため、
      // バッジのみをリセットするように変更。
      // iOS の場合、バッジリセットで通知センターの通知も一部消えるが、
      // スケジュールを維持するために cancelAll は避ける。

      // iOS では、通知許可が得られていない状態でバッジを操作しようとすると
      // OS の通知許可ダイアログが自動的に表示されてしまう可能性があるため、ガードする。
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final settings = await FirebaseMessaging.instance.getNotificationSettings();
        if (settings.authorizationStatus != AuthorizationStatus.authorized &&
            settings.authorizationStatus != AuthorizationStatus.provisional) {
          debugPrint('Badgeリセットスキップ: iOSで通知許可が得られていません');
          return;
        }
      }
      
      // アプリバッジをリセット
      final bool isSupported = await FlutterAppBadger.isAppBadgeSupported();
      if (isSupported) {
        await FlutterAppBadger.removeBadge();
        debugPrint('App Badge & Notification Center リセット完了');
      } else {
        debugPrint('App Badge はこのデバイスでサポートされていません');
      }
    } catch (e) {
      debugPrint('Notification Center リセットエラー: $e');
    }
  }

  /// 最新の未読通知数をカウントし、アプリアイコンバッジに同期する
  Future<void> syncBadgeCount() async {
    if (kIsWeb) return;
    final currentUser = _auth.currentUser;
    if (currentUser == null) return;

    try {
      // iOS で通知許可が得られていない場合はバッジ操作をガードする
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final settings = await FirebaseMessaging.instance.getNotificationSettings();
        if (settings.authorizationStatus != AuthorizationStatus.authorized &&
            settings.authorizationStatus != AuthorizationStatus.provisional) {
          debugPrint('Badge同期スキップ: iOSで通知許可が得られていません');
          return;
        }
      }

      final myUid = currentUser.uid;
      final threeDaysAgo = DateTime.now().subtract(const Duration(days: 3));

      // count() Aggregation クエリで高速・低通信量に未読数を取得
      int unreadCount = 0;
      try {
        final countSnap = await _db
            .collection('notifications')
            .where('toUid', isEqualTo: myUid)
            .where('isRead', isEqualTo: false)
            .where('createdAt', isGreaterThanOrEqualTo: threeDaysAgo)
            .count()
            .get();
        unreadCount = countSnap.count ?? 0;
      } catch (_) {
        try {
          final fallbackSnap = await _db
              .collection('notifications')
              .where('toUid', isEqualTo: myUid)
              .where('isRead', isEqualTo: false)
              .count()
              .get();
          unreadCount = fallbackSnap.count ?? 0;
        } catch (e) {
          debugPrint('count query error: $e');
        }
      }

      final bool isSupported = await FlutterAppBadger.isAppBadgeSupported();
      if (isSupported) {
        if (unreadCount > 0) {
          await FlutterAppBadger.updateBadgeCount(unreadCount);
          debugPrint('App Badge 同期完了: 未読 $unreadCount 件');
        } else {
          await FlutterAppBadger.removeBadge();
          debugPrint('App Badge 同期完了: 未読 0 件 (バッジ消去)');
        }
      } else {
        debugPrint('App Badge はこのデバイスでサポートされていません');
      }
    } catch (e) {
      debugPrint('Badge同期エラー: $e');
    }
  }

  /// 通知権限をリクエスト
  Future<NotificationSettings> requestPermission() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    debugPrint('通知権限の状態: ${settings.authorizationStatus}');

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      // iOS でフォアグラウンド通知を表示するための設定
      // alert: false にすることで OS 標準の自動表示を抑制し、
      // _handleForegroundMessage での手動表示（LocalNotifications）と重複するのを防ぐ
      await _messaging.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: true,
        sound: true,
      );
    }

    // 権限が許可された場合、または暫定許可された場合は、
    // 即座に FCM トークンを保存（または更新）し、ローカル通知のスケジュールを復元します。
    if (settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional) {
      await saveFcmToken();
      await restoreProtectionAlertSchedule();
      await restoreDailyTaskReminders();
    }
    return settings;
  }

  /// ローカル通知プラグインの初期化
  Future<void> _initializeLocalNotifications() async {
    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    final iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    final settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _localNotifications.initialize(settings);

    // Android の通知チャンネルを作成（一般通知とDM専用チャンネル）
    final androidPlugin =
        _localNotifications
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
    // 旧チャンネル設定を削除してサウンド設定を最新化
    await androidPlugin?.deleteNotificationChannel('veffect_dm_channel');
    await androidPlugin?.createNotificationChannel(_channel);
    await androidPlugin?.createNotificationChannel(_dmChannel);
  }

  /// フォアグラウンドで通知を受信した場合の処理
  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    try {
      final notification = message.notification;
      if (notification == null) return;

      final context = VEffectApp.navigatorKey.currentContext;
      if (context == null || !context.mounted) return;

      final typeStr = message.data['type'] as String?;
      final relatedId = message.data['relatedId'] as String?;
      final fromUid = message.data['fromUid'] as String?;

      List<ToastAction>? actions;
      String? avatarUrl;

      // ダイレクトメッセージの場合はアバター画像と返信アクションを設定
      if (typeStr == 'directMessage') {
        final chatId = message.data['chatId'] as String?;
        final senderId = message.data['senderId'] as String?;
        final senderName = message.data['senderName'] as String? ?? notification.title ?? 'フレンド';
        final senderAvatarUrl = message.data['senderAvatarUrl'] as String?;
        avatarUrl = senderAvatarUrl;

        actions = [
          ToastAction(
            label: '返信する',
            isPrimary: true,
            onPressed: () {
              if (senderId != null) {
                VEffectApp.navigatorKey.currentState?.pushNamed(
                  AppRoutes.directChat,
                  arguments: DirectChatScreenArgs(
                    chatId: chatId,
                    otherUid: senderId,
                    otherName: senderName,
                    otherPhotoUrl: senderAvatarUrl,
                  ),
                );
              }
            },
          ),
        ];
      }

      // フォローリクエストの場合は承認ボタンを出す
      if (typeStr == NotificationType.friendRequestReceived.name &&
          relatedId != null) {
        actions = [
          ToastAction(
            label: '承認',
            isPrimary: true,
            onPressed: () async {
              try {
                final friendService = FriendService.instance;
                final request = await friendService.getRequestById(relatedId);
                if (request != null) {
                  await friendService.acceptRequest(request);
                  // 通知を既読にする
                  final notifSnap = await FirebaseFirestore.instance
                      .collection('notifications')
                      .where('relatedId', isEqualTo: relatedId)
                      .where('type', isEqualTo: typeStr)
                      .limit(1)
                      .get();
                  if (notifSnap.docs.isNotEmpty) {
                    await NotificationService.instance
                        .deleteNotification(notifSnap.docs.first.id);
                  }
                }
              } catch (e) {
                debugPrint('Toast accept error: $e');
              }
            },
          ),
          ToastAction(
            label: 'あとで',
            onPressed: () {},
          ),
        ];
      }

      PremiumNotificationToast.show(
        context,
        title: notification.title ?? '',
        body: notification.body ?? '',
        icon: _iconForType(typeStr),
        avatarUrl: avatarUrl,
        actions: actions,
        onTap: () {
          if (typeStr == 'directMessage') {
            final chatId = message.data['chatId'] as String?;
            final senderId = message.data['senderId'] as String?;
            final senderName = message.data['senderName'] as String? ?? notification.title ?? 'フレンド';
            final senderAvatarUrl = message.data['senderAvatarUrl'] as String?;
            if (senderId != null) {
              VEffectApp.navigatorKey.currentState?.pushNamed(
                AppRoutes.directChat,
                arguments: DirectChatScreenArgs(
                  chatId: chatId,
                  otherUid: senderId,
                  otherName: senderName,
                  otherPhotoUrl: senderAvatarUrl,
                ),
              );
            }
          } else if (fromUid != null) {
            VEffectApp.navigatorKey.currentState?.pushNamed(
              '/user-profile',
              arguments: fromUid,
            );
          }
        },
      );
    } catch (e, stack) {
      debugPrint('通知処理エラー（非致命的）: $e');
      debugPrint(stack.toString());
    }
  }

  IconData _iconForType(String? typeStr) {
    if (typeStr == 'directMessage') {
      return Icons.chat_bubble_rounded;
    } else if (typeStr == NotificationType.friendRequestReceived.name) {
      return Icons.person_add;
    } else if (typeStr == NotificationType.friendRequestAccepted.name) {
      return Icons.how_to_reg;
    } else if (typeStr == NotificationType.reactionReceived.name) {
      return Icons.whatshot;
    } else if (typeStr == NotificationType.friendTaskCompleted.name) {
      return Icons.emoji_events;
    } else if (typeStr == NotificationType.streakCelebration.name) {
      return Icons.workspace_premium;
    } else if (typeStr == NotificationType.streakWarning.name) {
      return Icons.warning_amber_rounded;
    } else if (typeStr == NotificationType.rescueRequested.name) {
      return Icons.volunteer_activism;
    } else if (typeStr == NotificationType.rescueRevived.name) {
      return Icons.local_fire_department;
    }
    return Icons.notifications;
  }

  /// 今週の振り返り通知タップ時のコールバック
  static void Function()? onWeeklyReviewNotificationTap;
  static void Function(int year)? onYearlyReviewNotificationTap;

  /// 通知タップによるアプリ起動を Analytics に記録
  void _handleNotificationOpen(RemoteMessage message) {
    final type = message.data['type'] as String? ?? 'unknown';
    AnalyticsService.instance.logOpenFromNotification(type: type);

    if (type == 'weekly_review' || type == 'weeklyReviewAvailable') {
      onWeeklyReviewNotificationTap?.call();
    } else if (type == 'yearly_review' || type == 'v_rewind') {
      final year = int.tryParse(message.data['year']?.toString() ?? '') ?? 2026;
      onYearlyReviewNotificationTap?.call(year);
    } else if (type == 'directMessage') {
      final chatId = message.data['chatId'] as String?;
      final senderId = message.data['senderId'] as String?;
      final senderName = message.data['senderName'] as String? ?? message.notification?.title ?? 'フレンド';
      final senderAvatarUrl = message.data['senderAvatarUrl'] as String?;
      if (senderId != null) {
        VEffectApp.navigatorKey.currentState?.pushNamed(
          AppRoutes.directChat,
          arguments: DirectChatScreenArgs(
            chatId: chatId,
            otherUid: senderId,
            otherName: senderName,
            otherPhotoUrl: senderAvatarUrl,
          ),
        );
      }
    }
  }

  /// FCM トークンを Firestore に保存
  Future<void> saveFcmToken([String? newToken]) async {
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      // iOS では、通知許可が得られていない状態で getToken / getAPNSToken を呼ぶと
      // OS の通知許可ダイアログが自動的に表示されてしまうフリクションを防ぐため、
      // 許可ステータスを確認し、許可されていない場合は処理をスキップします。
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final settings = await _messaging.getNotificationSettings();
        if (settings.authorizationStatus != AuthorizationStatus.authorized &&
            settings.authorizationStatus != AuthorizationStatus.provisional) {
          debugPrint('FCMトークン保存スキップ: iOSで通知許可が得られていません');
          return;
        }
      }

      final String? token = newToken ?? await _messaging.getToken();
      if (token == null) {
        debugPrint('FCMトークンが取得できませんでした');
        return;
      }

      debugPrint('FCM Token (saving): $token');

      // fcmToken は private subcollection に保存（全認証ユーザーからの読み取りを防ぐ）
      await _db
          .collection('users')
          .doc(user.uid)
          .collection('private')
          .doc('data')
          .set({'fcmToken': token}, SetOptions(merge: true));

      // 旧バージョンが残した public 側の fcmToken を掃除する（移行期間用）
      await _db.collection('users').doc(user.uid).set(
        {'fcmToken': FieldValue.delete()},
        SetOptions(merge: true),
      );
    } catch (e) {
      debugPrint('FCMトークン保存エラー: $e');
    }
  }

  /// FCM トークンを削除（ログアウト時に呼び出す）
  Future<void> removeFcmToken() async {
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      await _db
          .collection('users')
          .doc(user.uid)
          .collection('private')
          .doc('data')
          .set({'fcmToken': FieldValue.delete()}, SetOptions(merge: true));
      // 旧 public 側も念のため削除（移行期間用）
      await _db.collection('users').doc(user.uid).set(
        {'fcmToken': FieldValue.delete()},
        SetOptions(merge: true),
      );
    } catch (e) {
      debugPrint('FCMトークン削除エラー: $e');
    }
  }

  // ─────────────────────────────────────────────────────────────────
  // V Alert: 毎日スケジュール通知
  // ─────────────────────────────────────────────────────────────────

  /// V Alert（Focus Time リマインダー）を毎日指定時刻にスケジュールする
  /// ストリーク保護プロトコルの作動通知をスケジュールする
  Future<void> scheduleProtectionAlert(int streakProtections, String? lastPostedDateStr) async {
    if (kIsWeb) return;

    // 既存のスケジュールをキャンセル
    await _localNotifications.cancel(_protectionAlertNotificationId1);
    await _localNotifications.cancel(_protectionAlertNotificationId2);

    if (streakProtections <= 0 || lastPostedDateStr == null) {
      return;
    }

    final partsDate = lastPostedDateStr.split('-');
    if (partsDate.length != 3) return;
    final year = int.tryParse(partsDate[0]);
    final month = int.tryParse(partsDate[1]);
    final day = int.tryParse(partsDate[2]);
    if (year == null || month == null || day == null) return;

    final now = tz.TZDateTime.now(tz.local);
    // 日付を超えた瞬間（00:00）に通知を送るように設定
    final baseDate = tz.TZDateTime(tz.local, year, month, day, 0, 0);

    const bodyText = 'ストリーク保護プロトコル、作動中！';

    // 1回目の保護発動 (2日後)
    final targetDate1 = baseDate.add(const Duration(days: 2));
    if (targetDate1.isAfter(now)) {
      final title1 = streakProtections == 2 ? '🛡️ 報告' : '🛡️ 警告';
      await _scheduleOneOffLocalNotification(
        _protectionAlertNotificationId1,
        title1,
        bodyText,
        targetDate1,
      );
      debugPrint('Protection Alert 1 スケジュール登録: $targetDate1');
    }

    // 2回目の保護発動 (3日後)
    if (streakProtections >= 2) {
      final targetDate2 = baseDate.add(const Duration(days: 3));
      if (targetDate2.isAfter(now)) {
        const title2 = '🛡️ 警告'; // 最後の1つ
        await _scheduleOneOffLocalNotification(
          _protectionAlertNotificationId2,
          title2,
          bodyText,
          targetDate2,
        );
        debugPrint('Protection Alert 2 スケジュール登録: $targetDate2');
      }
    }
  }

  Future<void> _scheduleOneOffLocalNotification(int id, String title, String body, tz.TZDateTime scheduledDate) async {
    await _localNotifications.zonedSchedule(
      id,
      title,
      body,
      scheduledDate,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          styleInformation: const BigTextStyleInformation(''),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentSound: true,
          presentBadge: true,
          sound: 'default',
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
    );
  }



  /// Firestore から必要なデータを取得して保護アラートをスケジュールする
  /// アプリ起動時やログイン後に呼び出す
  Future<void> restoreProtectionAlertSchedule() async {
    if (kIsWeb) return;
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      // iOS では、通知許可が得られていない状態でローカル通知をスケジュールすると
      // OS の通知許可ダイアログが自動的に表示されてしまうフリクションを防ぐため、
      // 許可ステータスを確認し、許可されていない場合は処理をスキップします。
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final settings = await FirebaseMessaging.instance.getNotificationSettings();
        if (settings.authorizationStatus != AuthorizationStatus.authorized &&
            settings.authorizationStatus != AuthorizationStatus.provisional) {
          debugPrint('保護アラートスケジュールスキップ: iOSで通知許可が得られていません');
          return;
        }
      }

      final publicSnap = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      if (publicSnap.exists) {
        final data = publicSnap.data()!;

        final protections = (data['streakProtections'] as num?)?.toInt() ?? 0;
        final lastPostedDate = data['lastPostedDate'] as String?;
        final allowProtection = data['protectionNotifications'] ?? false;

        if (allowProtection) {
          await scheduleProtectionAlert(protections, lastPostedDate);
        } else {
          // キャンセル
          await scheduleProtectionAlert(0, null);
        }
      }
    } catch (e) {
      debugPrint('保護アラートスケジュール復元エラー: $e');
    }
  }

  /// すべてのタスクの毎日リマインダー通知を復元（再スケジュール）します。
  /// アプリ起動時や通知権限が変更された際に呼び出します。
  Future<void> restoreDailyTaskReminders() async {
    if (kIsWeb) return;
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      // iOS では、通知許可が得られていない状態でローカル通知をスケジュールすると
      // OS の通知許可ダイアログが自動的に表示されてしまうフリクションを防ぐため、
      // 許可ステータスを確認し、許可されていない場合は処理をスキップします。
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final settings = await FirebaseMessaging.instance.getNotificationSettings();
        if (settings.authorizationStatus != AuthorizationStatus.authorized &&
            settings.authorizationStatus != AuthorizationStatus.provisional) {
          debugPrint('タスクリマインダースケジュール復元スキップ: iOSで通知許可が得られていません');
          return;
        }
      }

      final publicSnap = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      if (publicSnap.exists) {
        final data = publicSnap.data();
        if (data != null) {
          final tasksData = data['tasks'] as List<dynamic>?;
          if (tasksData != null) {
            for (final taskMap in tasksData) {
              if (taskMap is Map<String, dynamic>) {
                final taskId = taskMap['id'] as String? ?? '';
                final taskTitle = taskMap['title'] as String? ?? '';
                final reminderTime = taskMap['reminderTime'] as String?;
                
                if (taskId.isNotEmpty && reminderTime != null) {
                  await scheduleDailyTaskReminder(
                    taskId: taskId,
                    taskTitle: taskTitle,
                    reminderTime: reminderTime,
                  );
                }
              }
            }
            debugPrint('タスクリマインダースケジュール復元完了: ${tasksData.length}件のタスクを走査');
          }

          // 習慣プランナーのコミットメント予定通知を復元
          final taskSchedules = data['taskSchedules'] as Map<String, dynamic>?;
          if (taskSchedules != null) {
            final taskTitleMap = <String, String>{};
            final taskReminderMap = <String, String>{};
            if (tasksData != null) {
              for (final t in tasksData) {
                if (t is Map<String, dynamic>) {
                  final id = t['id']?.toString() ?? '';
                  final title = t['title']?.toString() ?? '';
                  final rTime = t['reminderTime']?.toString();
                  if (id.isNotEmpty && title.isNotEmpty) {
                    taskTitleMap[id] = title;
                  }
                  if (id.isNotEmpty && rTime != null) {
                    taskReminderMap[id] = rTime;
                  }
                  if (title.isNotEmpty && rTime != null) {
                    taskReminderMap[title] = rTime;
                  }
                }
              }
            }

            for (final entry in taskSchedules.entries) {
              final dateStr = entry.key;
              final rawList = entry.value;
              if (rawList is List && rawList.isNotEmpty) {
                final titles = rawList.map((e) {
                  final str = e.toString();
                  return taskTitleMap[str] ?? str;
                }).toList();

                String? reminderTime;
                for (final e in rawList) {
                  final str = e.toString();
                  if (taskReminderMap.containsKey(str)) {
                    reminderTime = taskReminderMap[str];
                    break;
                  }
                }

                await syncCommittedDailyReminder(
                  dateStr: dateStr,
                  taskTitles: titles,
                  reminderTime: reminderTime,
                );
              }
            }
            debugPrint('コミットメント通知スケジュール復元完了: ${taskSchedules.length}日分を走査');
          }
        }
      }
    } catch (e) {
      debugPrint('タスクリマインダースケジュール復元エラー: $e');
    }
  }

  /// タスクの毎日リマインダー通知をスケジュールします。
  /// [taskIdHashCode] を ID として使用し、指定された時刻（例: "08:00"）に毎日繰り返し通知します。
  Future<void> scheduleDailyTaskReminder({
    required String taskId,
    required String taskTitle,
    required String reminderTime, // "HH:mm" フォーマット
  }) async {
    if (kIsWeb) return;

    try {
      final parts = reminderTime.split(':');
      if (parts.length != 2) return;
      final hour = int.parse(parts[0]);
      final minute = int.parse(parts[1]);

      final now = tz.TZDateTime.now(tz.local);
      var scheduledDate = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day,
        hour,
        minute,
      );

      // 設定時刻が過去の場合、翌日の設定とする
      if (scheduledDate.isBefore(now)) {
        scheduledDate = scheduledDate.add(const Duration(days: 1));
      }

      // タスクIDのハッシュコードを通知IDとする（一意でかつ整数）
      final notificationId = taskId.hashCode.abs() % 1000000;

      // 行動心理学に基づいた通知メッセージをランダム（1:1）で決定
      final random = math.Random();
      final isSmallStep = random.nextBool();

      // 端末のシステム言語を取得
      final isJapanese = PlatformDispatcher.instance.locale.languageCode == 'ja';

      final String title;
      final String body;

      if (isJapanese) {
        if (isSmallStep) {
          title = 'まずは1分だけ！';
          body = '「$taskTitle」を少しだけ始めてみよう。最初の一歩が一番大切です！';
        } else {
          title = '約束の時間です ⏱️';
          body = '時間になりました！「$taskTitle」を開始して、今日のクエストを達成しよう！';
        }
      } else {
        if (isSmallStep) {
          title = 'Just 1 minute!';
          body = 'Let\'s start "$taskTitle" for a bit. The first step is the most important!';
        } else {
          title = 'It\'s time! ⏱️';
          body = 'Time is up! Start "$taskTitle" to complete today\'s quest!';
        }
      }

      await _localNotifications.zonedSchedule(
        notificationId,
        title,
        body,
        scheduledDate,
        NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time, // 毎日この時刻にマッチさせてリピート
      );
      debugPrint('Daily task reminder scheduled: id=$notificationId at $reminderTime, title="$title"');
    } catch (e) {
      debugPrint('Error scheduling daily task reminder: $e');
    }
  }

  /// 指定したタスクの毎日リマインダー通知をキャンセルします。
  Future<void> cancelDailyTaskReminder(String taskId) async {
    if (kIsWeb) return;
    try {
      final notificationId = taskId.hashCode.abs() % 1000000;
      await _localNotifications.cancel(notificationId);
      debugPrint('Daily task reminder cancelled: id=$notificationId');
    } catch (e) {
      debugPrint('Error cancelling daily task reminder: $e');
    }
  }

  /// 習慣プランナーで予約された特定日付のコミットメント通知IDを計算
  /// 他の通知ID（保護アラート: 1002, 1003、毎日リマインダー: 0〜999999）と衝突しないよう 2000000 以上のオフセットを使用
  static int getCommittedNotificationId(String dateStr) {
    return ("committed_date_$dateStr").hashCode.abs() % 1000000 + 2000000;
  }

  /// コミットメント通知のタイトル文言を生成
  static String getCommittedNotificationTitle(List<String> taskTitles, {bool isJapanese = true}) {
    if (taskTitles.isEmpty) {
      return isJapanese ? '本日は約束した習慣の予定日です！🔥' : 'Today is your promised habit day! 🔥';
    }
    if (isJapanese) {
      if (taskTitles.length == 1) {
        return '今日は【${taskTitles.first}】の日です！🔥';
      } else {
        return '本日は【${taskTitles.join('】【')}】の予定日です！🔥';
      }
    } else {
      if (taskTitles.length == 1) {
        return 'Today is 【${taskTitles.first}】 day! 🔥';
      } else {
        return 'Today is 【${taskTitles.join('】【')}】 scheduled day! 🔥';
      }
    }
  }

  /// コミットメント通知の本文文言を生成
  static String getCommittedNotificationBody(List<String> taskTitles, {bool isJapanese = true}) {
    if (taskTitles.isEmpty) {
      return isJapanese
          ? 'カレンダーで約束した習慣です。今日の勝利を証明しよう！'
          : 'These are the habits promised on your calendar. Prove your victory today!';
    }
    if (isJapanese) {
      if (taskTitles.length == 1) {
        return 'カレンダーで約束した日です。小さな一歩を踏み出して勝利を証明しよう！';
      } else {
        return 'カレンダーで約束した習慣です。今日の勝利を証明しよう！';
      }
    } else {
      if (taskTitles.length == 1) {
        return 'This is the day you promised on your calendar. Take a small step and prove your victory!';
      } else {
        return 'These are the habits promised on your calendar. Prove your victory today!';
      }
    }
  }

  /// 習慣プランナーで予約した特定日付のコミットメントリマインダー通知を同期します。
  /// 1日に複数のタスクが予約されている場合、まとめて1つの通知に集約します。
  /// [taskTitles] が空の場合は該当日の通知をキャンセルします。
  Future<void> syncCommittedDailyReminder({
    required String dateStr,
    required List<String> taskTitles,
    String? reminderTime, // "HH:mm" 形式（省略時は "08:00"）
    bool? isJapanese,
  }) async {
    if (kIsWeb) return;

    final notificationId = getCommittedNotificationId(dateStr);

    try {
      // タスクリストが空の場合は登録されているリマインダーをキャンセル
      if (taskTitles.isEmpty) {
        await _localNotifications.cancel(notificationId);
        debugPrint('Committed daily reminder cancelled: id=$notificationId ($dateStr)');
        return;
      }

      // タイムゾーンの初期化安全ネット
      try {
        tz.getLocation('Asia/Tokyo');
      } catch (_) {
        tz.initializeTimeZones();
        tz.setLocalLocation(tz.getLocation('Asia/Tokyo'));
      }

      final parts = (reminderTime ?? '08:00').split(':');
      if (parts.length != 2) return;
      final hour = int.tryParse(parts[0]) ?? 8;
      final minute = int.tryParse(parts[1]) ?? 0;

      final dateParts = dateStr.split('-');
      if (dateParts.length != 3) return;
      final year = int.tryParse(dateParts[0]);
      final month = int.tryParse(dateParts[1]);
      final day = int.tryParse(dateParts[2]);
      if (year == null || month == null || day == null) return;

      final now = tz.TZDateTime.now(tz.local);
      final scheduledDate = tz.TZDateTime(
        tz.local,
        year,
        month,
        day,
        hour,
        minute,
      );

      // すでに過去の日時の場合はスケジュールせずキャンセルして終了
      if (scheduledDate.isBefore(now)) {
        await _localNotifications.cancel(notificationId);
        debugPrint('Committed date $dateStr $reminderTime is past; cancelled: id=$notificationId');
        return;
      }

      final effectiveIsJapanese = isJapanese ?? (PlatformDispatcher.instance.locale.languageCode == 'ja');
      final title = getCommittedNotificationTitle(taskTitles, isJapanese: effectiveIsJapanese);
      final body = getCommittedNotificationBody(taskTitles, isJapanese: effectiveIsJapanese);

      // 重複登録を防ぐため既存の同ID通知をキャンセル
      await _localNotifications.cancel(notificationId);

      await _scheduleOneOffLocalNotification(
        notificationId,
        title,
        body,
        scheduledDate,
      );
      debugPrint('Committed daily reminder scheduled for $dateStr at $scheduledDate: id=$notificationId, title="$title"');
    } catch (e) {
      debugPrint('Error syncing committed daily reminder: $e');
    }
  }

  /// 特定日付のコミットメント通知をキャンセルします。
  Future<void> cancelCommittedDailyReminder(String dateStr) async {
    if (kIsWeb) return;
    try {
      final notificationId = getCommittedNotificationId(dateStr);
      await _localNotifications.cancel(notificationId);
      debugPrint('Committed daily reminder cancelled: id=$notificationId');
    } catch (e) {
      debugPrint('Error cancelling committed daily reminder: $e');
    }
  }

  /// オンボーディング完了時に呼び出し、生活リズム連動型（朝/昼/夜）の
  /// 習慣化ストーリー通知（Day 1, Day 3, Day 7）を個別スケジュール登録します。
  Future<void> scheduleOnboardingRetentionStoryNotifications({
    required int timeframeIndex, // 0: 朝, 1: 昼, 2: 夜
  }) async {
    if (kIsWeb) return;
    try {
      final now = DateTime.now();

      // タイムフレームに応じた送信時刻（時間・分）の決定
      // 朝(0): 07:30 / 昼(1): 12:15 / 夜(2): 20:30
      int targetHour;
      int targetMinute;

      switch (timeframeIndex) {
        case 0:
          targetHour = 7;
          targetMinute = 30;
          break;
        case 1:
          targetHour = 12;
          targetMinute = 15;
          break;
        case 2:
          targetHour = 20;
          targetMinute = 30;
          break;
        default:
          targetHour = 7;
          targetMinute = 30;
      }

      // 言語判定
      final isJapanese = PlatformDispatcher.instance.locale.languageCode == 'ja';

      // --- Day 1 (翌日) ---
      final day1Date = tz.TZDateTime.from(
        DateTime(now.year, now.month, now.day + 1, targetHour, targetMinute),
        tz.local,
      );
      if (day1Date.isAfter(now)) {
        final String title1;
        final String body1;
        if (isJapanese) {
          final greeting = timeframeIndex == 0
              ? 'おはようございます！☀️'
              : (timeframeIndex == 1 ? 'こんにちは！☀️' : 'こんばんは！🌙');
          title1 = greeting;
          body1 = '昨日の一歩、覚えていますか？今日も1分だけアプリを開いてみよう 🚀';
        } else {
          final greeting = timeframeIndex == 0
              ? 'Good morning! ☀️'
              : (timeframeIndex == 1 ? 'Good afternoon! ☀️' : 'Good evening! 🌙');
          title1 = greeting;
          body1 = "Remember your first step yesterday? Let's open the app for just 1 minute today 🚀";
        }

        await _scheduleOneOffLocalNotification(9001, title1, body1, day1Date);
        debugPrint('Retention Story Notification (Day 1) scheduled: $day1Date');
      }

      // --- Day 3 (3日後) ---
      final day3Date = tz.TZDateTime.from(
        DateTime(now.year, now.month, now.day + 3, targetHour, targetMinute),
        tz.local,
      );
      if (day3Date.isAfter(now)) {
        final title3 = isJapanese ? '3日目の壁を突破しよう！🔥' : 'Break through the 3-day wall! 🔥';
        final body3 = isJapanese
            ? '今日をクリアすると習慣化にぐっと近づきます！今日の成果を写真で残してみませんか？'
            : 'Clearing today brings you closer to making it a habit! Share your progress with a photo today!';

        await _scheduleOneOffLocalNotification(9003, title3, body3, day3Date);
        debugPrint('Retention Story Notification (Day 3) scheduled: $day3Date');
      }

      // --- Day 7 (7日後) ---
      final day7Date = tz.TZDateTime.from(
        DateTime(now.year, now.month, now.day + 7, targetHour, targetMinute),
        tz.local,
      );
      if (day7Date.isAfter(now)) {
        final title7 = isJapanese ? '祝・1週間達成！🏆' : 'Congrats on 1 week! 🏆';
        final body7 = isJapanese
            ? 'すごいです！1週間達成！あなたの新しい習慣が定着し始めました 👑'
            : 'Amazing! 1 week completed! Your new habit is starting to take root 👑';

        await _scheduleOneOffLocalNotification(9007, title7, body7, day7Date);
        debugPrint('Retention Story Notification (Day 7) scheduled: $day7Date');
      }
    } catch (e) {
      debugPrint('Error scheduling retention story notifications: $e');
    }
  }


  /// 150 VFIRE到達でストリーク復活時、VFIREを贈ってくれたフレンド全員および本人に通知を送信
  Future<void> sendRescueRevivedNotification({
    required String targetUid,
    required String username,
    required List<String> helperUids,
  }) async {
    try {
      final isJa = PlatformDispatcher.instance.locale.languageCode == 'ja';
      final title = isJa ? '🎉 $usernameさんのストリークが復活しました！' : "🎉 $username's streak has been revived!";
      final body = isJa
          ? 'あなたの熱いVFIREのおかげで、$usernameさんの連続記録が息を吹き返しました！「応援ありがとう！🔥」'
          : 'Thanks to your passionate VFIREs, $username\'s streak is back from the ashes! "Thank you for your support!🔥"';

      // 応援してくれたフレンド全員へ感謝通知
      final uniqueHelpers = helperUids.toSet().toList();
      for (final helperUid in uniqueHelpers) {
        if (helperUid == targetUid) continue;
        final notificationId = 'revived_${targetUid}_to_${helperUid}_${DateTime.now().millisecondsSinceEpoch}';
        final notification = AppNotification(
          id: notificationId,
          toUid: helperUid,
          fromUid: targetUid,
          type: NotificationType.rescueRevived,
          title: title,
          body: body,
          createdAt: DateTime.now(),
          sendPush: true,
          isRead: false,
          relatedId: targetUid,
        );

        await _db
            .collection('notifications')
            .doc(notificationId)
            .set(notification.toFirestore());
      }

      // 救済された本人宛てのお祝い通知
      final selfNotificationId = 'revived_self_${targetUid}_${DateTime.now().millisecondsSinceEpoch}';
      final selfTitle = isJa ? '🔥 救済達成！ストリークが完全復活！' : '🔥 Rescue Complete! Streak Revived!';
      final selfBody = isJa
          ? 'フレンドたちの熱いVFIREが集まり、あなたのストリークが息を吹き返しました！🔥'
          : "With your friends' fiery support, your streak has risen from the ashes!🔥";
      final selfNotification = AppNotification(
        id: selfNotificationId,
        toUid: targetUid,
        fromUid: targetUid,
        type: NotificationType.rescueRevived,
        title: selfTitle,
        body: selfBody,
        createdAt: DateTime.now(),
        sendPush: true,
        isRead: false,
        relatedId: targetUid,
      );

      await _db
          .collection('notifications')
          .doc(selfNotificationId)
          .set(selfNotification.toFirestore());
    } catch (e) {
      debugPrint('Error sending rescue revived notifications: $e');
    }
  }

  /// Weekly Review から相手に「今週の感謝」通知を送信する
  Future<void> sendWeeklyThanksNotification({
    required String toUid,
    required String fromUsername,
    required bool isMostSentTo,
    required int count,
  }) async {
    try {
      final myUid = _auth.currentUser?.uid;
      if (myUid == null || toUid.isEmpty) return;

      final isJa = PlatformDispatcher.instance.locale.languageCode == 'ja';
      final String title;
      final String body;

      if (isMostSentTo) {
        title = isJa ? '💌 来週もよろしく！' : '💌 Let\'s crush next week too!';
        body = isJa
            ? '$fromUsernameさんから「今週一番多くV FIRE（$count回）を送ったよ！来週も共に高みを目指そう！」の熱いエールが届きました🔥'
            : '$fromUsername sent you a message: "Sent the most V FIREs ($count) to you this week! Let\'s reach new heights next week!🔥"';
      } else {
        title = isJa ? '👑 あなたが今週のMVPです！' : '👑 You are this week\'s MVP!';
        body = isJa
            ? '$fromUsernameさんから「今週あなたからの$count回のV FIREが一番力になった！来週もよろしくね✨」と感謝が届きました！'
            : '$fromUsername sent you a thank-you: "Your $count V FIREs gave me the most strength this week! Let\'s keep it up next week!✨"';
      }

      final notificationId = 'weekly_thanks_${myUid}_${DateTime.now().millisecondsSinceEpoch}';
      final notification = AppNotification(
        id: notificationId,
        toUid: toUid,
        fromUid: myUid,
        type: NotificationType.reactionReceived,
        title: title,
        body: body,
        createdAt: DateTime.now(),
        sendPush: true,
        isRead: false,
        relatedId: myUid,
      );

      await _db
          .collection('notifications')
          .doc(notificationId)
          .set(notification.toFirestore());
    } catch (e) {
      debugPrint('Error sending weekly thanks notification: $e');
    }
  }

  /// V-REWIND（年間振り返り）から相手に「今年の感謝」通知を送信する
  Future<void> sendYearlyThanksNotification({
    required String toUid,
    required String fromUsername,
    required bool isMostSentTo,
    required int count,
    required int year,
  }) async {
    try {
      final myUid = _auth.currentUser?.uid;
      if (myUid == null || toUid.isEmpty) return;

      final isJa = PlatformDispatcher.instance.locale.languageCode == 'ja';
      final String title;
      final String body;

      if (isMostSentTo) {
        title = isJa
            ? '🔥 $year年ありがとう！${year + 1}年もよろしく！'
            : '🔥 Thanks for $year! Let\'s crush ${year + 1}!';
        body = isJa
            ? '$fromUsernameさんから「$year年、一番多くV FIRE（$count回）を送ったのはあなた！${year + 1}年も一緒に高め合おう🔥」と感謝が届きました！'
            : '$fromUsername sent a MY V EFFECT $year note: "You received the most V FIREs ($count) from me in $year! Let\'s rise together in ${year + 1} 🔥"';
      } else {
        title = isJa
            ? '👑 あなたが$year年のベストサポーター！'
            : '👑 You were my #1 Supporter of $year!';
        body = isJa
            ? '$fromUsernameさんから「$year年、あなたの$count回のV FIREに一番支えられたよ！本当にありがとう✨」と感謝が届きました！'
            : '$fromUsername sent a MY V EFFECT $year thank-you: "Your $count V FIREs fueled my year more than anyone else. Thank you! ✨"';
      }

      final notificationId =
          'yearly_thanks_${year}_${myUid}_${DateTime.now().millisecondsSinceEpoch}';
      final notification = AppNotification(
        id: notificationId,
        toUid: toUid,
        fromUid: myUid,
        type: NotificationType.reactionReceived,
        title: title,
        body: body,
        createdAt: DateTime.now(),
        sendPush: true,
        isRead: false,
        relatedId: myUid,
      );

      await _db
          .collection('notifications')
          .doc(notificationId)
          .set(notification.toFirestore());
    } catch (e) {
      debugPrint('Error sending yearly thanks notification: $e');
    }
  }
}

