import 'dart:async';
import 'package:home_widget/home_widget.dart';
import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../main.dart';
import '../config/routes.dart';
import 'friend_service.dart';
import '../screens/main_shell.dart';
import '../screens/camera_screen.dart';
import '../widgets/entropic_conversion_overlay.dart';
import '../widgets/post_success_dialog.dart';

class DeepLinkService {
  static final DeepLinkService _instance = DeepLinkService._internal();
  factory DeepLinkService() => _instance;
  DeepLinkService._internal();

  late AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  StreamSubscription<Uri?>? _widgetSubscription;
  
  // Navigatorの準備ができるまでリンクを保持するキュー
  final List<Uri> _pendingLinks = [];
  bool _isNavigatorReady = false;
  bool _initialLinkHandled = false;
  bool _isNavigatingToCamera = false;
  DateTime? _lastHandledTime;
  String? _lastHandledUri;

  /// main()側で Fast Boot により初期リンクが処理された場合に重複処理を防ぐフラグ
  void markInitialLinkHandled() {
    _initialLinkHandled = true;
  }

  Future<void> initialize() async {
    _appLinks = AppLinks();

    // イベント購読は可能な限り早く行う
    _linkSubscription = _appLinks.uriLinkStream.listen((uri) {
      _queueOrHandleLink(uri);
    });

    // home_widget は Web 非対応。ストリームの listen は非同期エラーになり
    // zone ハンドラーがアプリ全体をエラー画面にしてしまうため、必ずガードする
    if (!kIsWeb) {
      _widgetSubscription = HomeWidget.widgetClicked.listen((Uri? uri) {
        if (uri != null) {
          _queueOrHandleLink(uri);
        }
      });
    }

    // Fast Bootで既に初期リンクが処理された場合は重複取得をスキップ
    if (!_initialLinkHandled) {
      final initialUri = await _appLinks.getInitialLink();
      if (initialUri != null) {
        _queueOrHandleLink(initialUri);
      }

      if (!kIsWeb) {
        final initialWidgetUri = await HomeWidget.initiallyLaunchedFromHomeWidget();
        if (initialWidgetUri != null) {
          _queueOrHandleLink(initialWidgetUri);
        }
      }
    }
  }

  /// Navigatorが準備できたことを通知し、保留中のリンクを処理する
  void onNavigatorReady() {
    _isNavigatorReady = true;
    for (final uri in _pendingLinks) {
      _handleLink(uri);
    }
    _pendingLinks.clear();
  }

  void _queueOrHandleLink(Uri uri) {
    final now = DateTime.now();
    final uriString = uri.toString();

    // 1500ミリ秒以内の全く同じ瞬間的重複のみ防止（iOSのAppLinksとHomeWidgetによる同一リンク重複発火対策）
    if (_lastHandledUri == uriString &&
        _lastHandledTime != null &&
        now.difference(_lastHandledTime!) < const Duration(milliseconds: 1500)) {
      debugPrint('DeepLinkService: Duplicate link skipped ($uriString)');
      return;
    }
    _lastHandledUri = uriString;
    _lastHandledTime = now;

    if (!_isNavigatorReady) {
      _pendingLinks.add(uri);
    } else {
      _handleLink(uri);
    }
  }

  void dispose() {
    _linkSubscription?.cancel();
    _widgetSubscription?.cancel();
  }

  void _handleLink(Uri uri) async {
    final uriString = uri.toString();
    debugPrint('Incoming deep link: $uriString');

    // プロフィールURL（/u/{userId} や /@userId）のハンドリング
    if (uri.host == 'veffect.web.app' || uri.host == 'v-effect.com' || uri.host == 'veffect-app.web.app') {
      final segments = uri.pathSegments;
      if (segments.isNotEmpty) {
        if (segments.length >= 2 && segments[0] == 'u') {
          await _handleUserProfileLink(Uri.decodeComponent(segments[1]));
          return;
        } else if (segments[0].startsWith('@')) {
          final userId = segments[0].substring(1);
          await _handleUserProfileLink(Uri.decodeComponent(userId));
          return;
        }
      }
    }

    // カスタムスキーム（カメラダイレクト起動）
    if (uriString.contains('veffect://camera') || uriString.contains('veffect:camera')) {
      final taskId = uri.queryParameters['taskId'];
      final taskName = uri.queryParameters['taskName'];
      _navigateToCameraScreen(taskId: taskId, taskName: taskName);
      return;
    }

    // カスタムスキーム（ウェアラブル一発投稿の確認プレビュー起動）
    if (uriString.contains('veffect://instant-preview') ||
        uriString.contains('veffect:instant-preview')) {
      final imagePath = uri.queryParameters['imagePath'];
      final taskName = uri.queryParameters['taskName'];
      final caption = uri.queryParameters['caption'];
      final source = uri.queryParameters['source'];
      _navigateToCameraScreen(
        taskName: taskName,
        initialImagePath: imagePath,
        initialCaption: caption,
        captureSource: source,
      );
      return;
    }

    // カスタムスキーム（ウィジェットからの遷移など）
    if (uriString.contains('veffect://task') || uriString.contains('veffect:task')) {
      _navigateToTaskScreen();
      return;
    }

    // Firebase Auth のアクションリンク（メール認証など）を判定
    final oobCode = uri.queryParameters['oobCode'];
    final mode = uri.queryParameters['mode'];

    if (oobCode != null && mode != null) {
      switch (mode) {
        case 'verifyEmail':
          _handleVerifyEmail(oobCode);
          break;
        case 'resetPassword':
          // パスワードリセット画面へ遷移など
          break;
      }
    }
  }

  Future<void> _handleUserProfileLink(String userId) async {
    try {
      final user = await FriendService.instance.searchByUserId(userId);
      final context = VEffectApp.navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      if (user == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ユーザーが見つかりません')),
        );
        return;
      }
      if (!context.mounted) return;
      Navigator.of(context).pushNamed(
        AppRoutes.userProfile,
        arguments: {
          'uid': user.uid,
          'username': user.username,
          'photoUrl': user.photoUrl,
        },
      );
    } catch (e) {
      debugPrint('Error handling user profile link: $e');
    }
  }

  Future<void> _navigateToCameraScreen({
    String? taskId,
    String? taskName,
    String? initialImagePath,
    String? initialCaption,
    String? captureSource,
  }) async {
    if (_isNavigatingToCamera) {
      debugPrint('DeepLinkService: Already navigating to camera, skipping concurrent request');
      return;
    }
    _isNavigatingToCamera = true;
    try {
      debugPrint('DeepLinkService: Instant camera navigation request (taskName: $taskName)');

      // 1. コントロールセンターやロック画面から復帰する際、アプリのライフサイクルが resumed に復帰するまで安全に待機
      int lifecycleRetries = 0;
      while (lifecycleRetries < 40) {
        final lifecycleState = WidgetsBinding.instance.lifecycleState;
        if (lifecycleState == AppLifecycleState.resumed || lifecycleState == null) {
          break;
        }
        await Future.delayed(const Duration(milliseconds: 50));
        lifecycleRetries++;
      }

      // 2. NavigatorState が画面構築（初回フレーム）で非 null & マウント状態になり、
      // かつ AuthWrapper('/' または AppRoutes.wrapper) による初期認証およびルーティング（コンパス画面等への到達）が
      // 完了して通常の画面（AppRoutes.home 等）がマウントされるまで安全に待機（最長8秒間: 50ms×160回）
      // ※ コールドスタート直後にカメラ画面を Push した直後、AuthWrapper の pushReplacement で
      //   コンパス画面に上書き消去されてしまう問題（レースコンディション）を完全に防ぐための必須ガードです。
      int retries = 0;
      NavigatorState? navigatorState;
      String? topRouteName;
      while (retries < 160) {
        navigatorState = VEffectApp.navigatorKey.currentState;
        if (navigatorState != null && navigatorState.mounted) {
          navigatorState.popUntil((route) {
            topRouteName = route.settings.name;
            return true;
          });
          // 最前面のルート名が判明し、かつ AuthWrapper('/') 等の初期化ラッパー以外の実画面に到達していれば待機完了
          if (topRouteName != null &&
              topRouteName != AppRoutes.wrapper &&
              topRouteName != '/') {
            break;
          }
        }
        await Future.delayed(const Duration(milliseconds: 50));
        retries++;
      }

      if (navigatorState == null || !navigatorState.mounted) {
        debugPrint('DeepLinkService: NavigatorState is still null/unmounted after waiting');
        return;
      }

      // 未ログインやオンボーディング中のまま8秒経過した場合は、サイレントに既存フローを優先（エラー通知を出さないスマートな動作）
      if (topRouteName == AppRoutes.wrapper ||
          topRouteName == '/' ||
          topRouteName == AppRoutes.login ||
          topRouteName == AppRoutes.profileSetup ||
          topRouteName == AppRoutes.taskSetup ||
          (topRouteName?.startsWith('/onboarding') ?? false)) {
        debugPrint('DeepLinkService: Still in auth/onboarding or wrapper ($topRouteName), silent fallback applied');
        return;
      }

      // 既にカメラ画面が表示されている場合でなければ Push（即時ルーティング）
      if (topRouteName != AppRoutes.camera) {
        debugPrint('DeepLinkService: Pushing camera route now! (current route: $topRouteName)');
        // Navigator.pushNamed に <Map<String, dynamic>> を指定すると、MaterialApp の routes が
        // 生成する Route<dynamic> から Route<Map<String, dynamic>?> へのキャストで Dart の
        // 実行時型エラー (TypeError) が発生するため、型引数は指定せず受け取る
        final Object? routeArgs = (initialImagePath != null && initialImagePath.isNotEmpty)
            ? CameraScreenArgs(
                heroTaskName: taskName,
                initialImagePath: initialImagePath,
                initialCaption: initialCaption,
                captureSource: captureSource,
              )
            : taskName;
        final dynamic result = await navigatorState.pushNamed(
          AppRoutes.camera,
          arguments: routeArgs,
        );

        // ウィジェット・ディープリンク経由で投稿完了した場合は、ホーム画面上で投稿演出がカットされないよう確実に再生する
        if (result is Map && result['posted'] == true) {
          final context = VEffectApp.navigatorKey.currentContext;
          if (context != null && context.mounted) {
            final String? localImagePath = result['imagePath'] as String?;
            final int newStreak = (result['newStreak'] as num?)?.toInt() ?? 1;
            final bool isRecordUpdating = result['isRecordUpdating'] == true;

            await EntropicConversionOverlay.show(
              context,
              finishedImagePath: localImagePath,
              taskName: taskName ?? 'V EFFECT',
            );

            if (context.mounted) {
              await PostSuccessDialog.show(
                context,
                streakDays: newStreak,
                isRecordUpdating: isRecordUpdating,
              );
            }
          }
        }
      }
    } catch (e) {
      debugPrint('DeepLinkService: Error navigating to camera screen: $e');
    } finally {
      _isNavigatingToCamera = false;
    }
  }

  Future<void> _navigateToTaskScreen() async {
    try {
      // 1. 最も確実な方法: グローバルなタブ切り替えフラグを直接変更する
      MainShell.activeTabIndex.value = MainShell.tabHeroTasks;
      
      final context = VEffectApp.navigatorKey.currentContext;
      if (context == null || !context.mounted) return;

      // 2. 万が一、まだMainShellが表示されていない（別の画面にいる）場合のために
      // ルートをAppRoutes.homeにリセットする。
      // すでにMainShellにいる場合は同じルートへの遷移は無視されるか、didUpdateWidgetが走る。
      Navigator.of(context).pushNamedAndRemoveUntil(
        AppRoutes.home,
        (r) => false,
        arguments: MainShell.tabHeroTasks,
      );
    } catch (e) {
      debugPrint('Error navigating to task screen: $e');
    }
  }

  Future<void> _handleVerifyEmail(String oobCode) async {
    try {
      // メール認証の場合は applyActionCode を使う
      // (注意: 以前誤って呼び出されていた confirmPasswordReset は、パスワードリセット用のため invalid-action-code エラーの原因となっており削除しました)
      await FirebaseAuth.instance.applyActionCode(oobCode);
      
      debugPrint('Email verified successfully via deep link');
      
      // アプリが起動していれば、メッセージを表示して適切な画面へ
      const snackBar = SnackBar(
        content: Text('メール認証が完了しました！'),
        backgroundColor: Colors.green,
      );
      
      final context = VEffectApp.navigatorKey.currentContext;
      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(snackBar);
        // ラッパーに戻して、認証状態を再評価させる
        Navigator.of(context).pushNamedAndRemoveUntil(AppRoutes.wrapper, (r) => false);
      }
    } catch (e) {
      debugPrint('Error verifying email: $e');
      final context = VEffectApp.navigatorKey.currentContext;
      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('認証に失敗しました。リンクが無効か期限切れの可能性があります。: $e')),
        );
      }
    }
  }
}
