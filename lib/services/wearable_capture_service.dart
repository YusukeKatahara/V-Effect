import 'dart:convert';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/post.dart';
import 'widget_service.dart';

/// Metaグラス等で撮影された未投稿写真と、Gemini AI による判定結果をまとめたモデル
class DetectedWearablePhoto {
  final String assetId;
  final Uint8List thumbnailBytes;
  final Uint8List uploadImageBytes;
  final DateTime createdAt;
  final String? cameraMake;
  final String? cameraModel;
  final String captureSource;
  final String? matchedTaskName;
  final double confidence;
  final String suggestedCaption;
  final bool privacyRisk;
  final String privacyReason;
  final bool canAutoPost;
  final List<String> candidateTasks;

  const DetectedWearablePhoto({
    required this.assetId,
    required this.thumbnailBytes,
    required this.uploadImageBytes,
    required this.createdAt,
    this.cameraMake,
    this.cameraModel,
    this.captureSource = Post.sourceMetaGlasses,
    this.matchedTaskName,
    this.confidence = 0.0,
    this.suggestedCaption = '',
    this.privacyRisk = false,
    this.privacyReason = '',
    this.canAutoPost = false,
    this.candidateTasks = const [],
  });

  DetectedWearablePhoto copyWith({
    String? matchedTaskName,
    String? suggestedCaption,
  }) {
    return DetectedWearablePhoto(
      assetId: assetId,
      thumbnailBytes: thumbnailBytes,
      uploadImageBytes: uploadImageBytes,
      createdAt: createdAt,
      cameraMake: cameraMake,
      cameraModel: cameraModel,
      captureSource: captureSource,
      matchedTaskName: matchedTaskName ?? this.matchedTaskName,
      confidence: confidence,
      suggestedCaption: suggestedCaption ?? this.suggestedCaption,
      privacyRisk: privacyRisk,
      privacyReason: privacyReason,
      canAutoPost: canAutoPost,
      candidateTasks: candidateTasks,
    );
  }
}

/// ウェアラブル一発投稿の設定値モデル
class WearableSettings {
  final bool metaGlassDetectionEnabled;
  final bool smartAutoPostEnabled;
  final bool autoCaptionEnabled;

  const WearableSettings({
    this.metaGlassDetectionEnabled = true,
    this.smartAutoPostEnabled = true,
    this.autoCaptionEnabled = false,
  });

  WearableSettings copyWith({
    bool? metaGlassDetectionEnabled,
    bool? smartAutoPostEnabled,
    bool? autoCaptionEnabled,
  }) {
    return WearableSettings(
      metaGlassDetectionEnabled:
          metaGlassDetectionEnabled ?? this.metaGlassDetectionEnabled,
      smartAutoPostEnabled: smartAutoPostEnabled ?? this.smartAutoPostEnabled,
      autoCaptionEnabled: autoCaptionEnabled ?? this.autoCaptionEnabled,
    );
  }
}

/// Metaグラス等のウェアラブル撮影写真検知・Gemini AIタスク判定・30秒Undoを統括するサービス
class WearableCaptureService {
  WearableCaptureService._();
  static final WearableCaptureService instance = WearableCaptureService._();

  static const MethodChannel _channel =
      MethodChannel('com.veffect.app/wearable_capture');

  // SharedPreferences 保存キー
  static const String _keyDetectionEnabled = 'wearable_meta_detection_enabled';
  static const String _keySmartAutoPost = 'wearable_smart_auto_post_enabled';
  static const String _keyAutoCaption = 'wearable_auto_caption_enabled';
  static const String _keyHandledAssets = 'wearable_handled_asset_ids';
  static const int _maxStoredHandledAssets = 100;

  bool _isChecking = false;
  DateTime? _lastCheckedAt;

  /// EXIF の撮影メーカー（Make）・機種名（Model）から Meta グラス撮影かどうかを判定する純粋関数
  static bool isMetaGlassesExif(String? make, String? model) {
    final normalizedMake = (make ?? '').trim().toLowerCase();
    final normalizedModel = (model ?? '').trim().toLowerCase();
    final combined = '$normalizedMake $normalizedModel';

    if (combined.trim().isEmpty) return false;
    if (combined.contains('ray-ban') || combined.contains('rayban')) {
      return true;
    }
    if (combined.contains('oakley meta') || combined.contains('meta ai')) {
      return true;
    }
    if (normalizedMake == 'meta' || normalizedMake.startsWith('meta ')) {
      return true;
    }
    return false;
  }

  /// 指定された Asset ID をバナー表示すべきか（未処理かつ有効IDか）判定する純粋関数
  static bool shouldSurfaceAsset(String? assetId, Set<String> handledIds) {
    if (assetId == null || assetId.trim().isEmpty) return false;
    return !handledIds.contains(assetId.trim());
  }

  /// 設定を読み込む
  Future<WearableSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    return WearableSettings(
      metaGlassDetectionEnabled: prefs.getBool(_keyDetectionEnabled) ?? true,
      smartAutoPostEnabled: prefs.getBool(_keySmartAutoPost) ?? true,
      autoCaptionEnabled: prefs.getBool(_keyAutoCaption) ?? false,
    );
  }

  /// 設定を保存し、iOS App Group にも同期する（Siri / App Intents から参照するため）
  Future<void> saveSettings(WearableSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyDetectionEnabled, settings.metaGlassDetectionEnabled);
    await prefs.setBool(_keySmartAutoPost, settings.smartAutoPostEnabled);
    await prefs.setBool(_keyAutoCaption, settings.autoCaptionEnabled);
    await _syncSettingsToAppGroup(settings);
  }

  Future<void> _syncSettingsToAppGroup(WearableSettings settings) async {
    if (kIsWeb) return;
    try {
      await WidgetService.instance.initialize();
      await HomeWidget.saveWidgetData<bool>(
        'wearable_smart_auto_post',
        settings.smartAutoPostEnabled,
      );
      await HomeWidget.saveWidgetData<bool>(
        'wearable_auto_caption',
        settings.autoCaptionEnabled,
      );
    } catch (e) {
      debugPrint('WearableCaptureService: AppGroup sync skipped: $e');
    }
  }

  /// すでに投稿またはスキップ済みの写真 Asset ID 一覧を取得する
  Future<List<String>> getHandledAssetIds() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_keyHandledAssets) ?? const [];
  }

  /// 写真 Asset ID を処理済みとして記録し、二度とバナーに出ないようにする
  Future<void> markAssetHandled(String assetId) async {
    if (assetId.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final existing = List<String>.from(prefs.getStringList(_keyHandledAssets) ?? []);
    if (!existing.contains(assetId)) {
      existing.add(assetId);
      while (existing.length > _maxStoredHandledAssets) {
        existing.removeAt(0);
      }
      await prefs.setStringList(_keyHandledAssets, existing);
    }
    if (!kIsWeb) {
      try {
        await WidgetService.instance.initialize();
        await HomeWidget.saveWidgetData<String>(
          'wearable_last_handled_asset',
          assetId,
        );
      } catch (_) {}
    }
  }

  /// 写真ライブラリ権限の現在ステータスを取得（iOS のみ: 'authorized' / 'limited' / 'denied' / 'notDetermined'）
  Future<String> getPhotoPermissionStatus() async {
    if (kIsWeb || !Platform.isIOS) return 'unsupported';
    try {
      final status = await _channel.invokeMethod<String>('getPhotoPermissionStatus');
      return status ?? 'notDetermined';
    } catch (e) {
      debugPrint('WearableCaptureService.getPhotoPermissionStatus error: $e');
      return 'notDetermined';
    }
  }

  /// 写真ライブラリ権限をユーザーへ明示的にリクエストする（設定画面から利用）
  Future<String> requestPhotoPermission() async {
    if (kIsWeb || !Platform.isIOS) return 'unsupported';
    try {
      final status = await _channel.invokeMethod<String>('requestPhotoPermission');
      return status ?? 'denied';
    } catch (e) {
      debugPrint('WearableCaptureService.requestPhotoPermission error: $e');
      return 'denied';
    }
  }

  /// 当日撮影された最新の Metaグラス写真を検知し、Gemini AI でタスク推定を行う
  ///
  /// [requestPermission] が false（デフォルト）の場合、写真権限が未許可でも
  /// 勝手にOSダイアログを出さずサイレントに null を返す。
  Future<DetectedWearablePhoto?> detectLatestMetaGlassPhoto({
    bool force = false,
    bool requestPermission = false,
  }) async {
    if (kIsWeb || !Platform.isIOS) return null;
    if (FirebaseAuth.instance.currentUser == null) return null;
    if (_isChecking) return null;

    // 連続復帰時の過剰呼び出しを防止（10秒間クールダウン）
    final now = DateTime.now();
    if (!force &&
        _lastCheckedAt != null &&
        now.difference(_lastCheckedAt!).inSeconds < 10) {
      return null;
    }

    final settings = await loadSettings();
    if (!settings.metaGlassDetectionEnabled && !force) return null;

    _isChecking = true;
    _lastCheckedAt = now;

    try {
      final handledIds = await getHandledAssetIds();

      final rawResult = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'detectLatestMetaGlassPhoto',
        <String, dynamic>{
          'handledAssetIds': handledIds,
          'requestPermission': requestPermission,
          'onlyToday': true,
        },
      );

      if (rawResult == null) return null;

      final assetId = rawResult['assetId']?.toString();
      final handledSet = handledIds.toSet();
      if (!shouldSurfaceAsset(assetId, handledSet)) return null;

      final make = rawResult['make']?.toString();
      final model = rawResult['model']?.toString();
      // ネイティブ側の絞り込みに加え、Dart側でも二重ガードで検証
      if (!isMetaGlassesExif(make, model)) return null;

      final thumbBytes = rawResult['thumbnailBytes'] as Uint8List?;
      final uploadBytes = rawResult['uploadImageBytes'] as Uint8List?;
      final aiPreviewBytes = rawResult['aiPreviewBytes'] as Uint8List?;
      if (thumbBytes == null || uploadBytes == null) return null;

      final createdAtMs = (rawResult['createdAtMs'] as num?)?.toInt();
      final createdAt = createdAtMs != null
          ? DateTime.fromMillisecondsSinceEpoch(createdAtMs)
          : DateTime.now();

      // Gemini 2.5 Flash に軽量画像（512px前後）を送信してタスク自動判定＋誤爆チェック
      String? matchedTaskName;
      double confidence = 0.0;
      String suggestedCaption = '';
      bool privacyRisk = false;
      String privacyReason = '';
      bool canAutoPost = false;
      List<String> candidateTasks = const [];

      try {
        final previewForAi = aiPreviewBytes ?? thumbBytes;
        final callable = FirebaseFunctions.instance.httpsCallable(
          'matchHeroTaskFromImage',
          options: HttpsCallableOptions(timeout: const Duration(seconds: 25)),
        );
        final response = await callable.call<Map<String, dynamic>>({
          'imageBase64': base64Encode(previewForAi),
          'localHour': createdAt.hour,
          'tzOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
          'captureSource': Post.sourceMetaGlasses,
        });
        final data = Map<String, dynamic>.from(response.data);
        matchedTaskName = (data['matchedTaskName'] as String?) ??
            (data['fallbackTaskName'] as String?);
        confidence = (data['confidence'] as num?)?.toDouble() ?? 0.0;
        suggestedCaption = (data['suggestedCaption'] as String?) ?? '';
        privacyRisk = data['privacyRisk'] == true;
        privacyReason = (data['privacyReason'] as String?) ?? '';
        canAutoPost = data['canAutoPost'] == true;
        final rawCandidates = data['candidateTasks'] as List<dynamic>? ?? const [];
        candidateTasks = rawCandidates
            .map((e) => e is Map ? (e['title']?.toString() ?? '') : e.toString())
            .where((t) => t.trim().isNotEmpty)
            .toList();
      } catch (aiErr) {
        // AI判定が一時失敗してもバナー表示自体は落とさず、ユーザーにタスク選択を委ねる
        debugPrint('WearableCaptureService: AI task match skipped (fallback): $aiErr');
      }

      return DetectedWearablePhoto(
        assetId: assetId!,
        thumbnailBytes: thumbBytes,
        uploadImageBytes: uploadBytes,
        createdAt: createdAt,
        cameraMake: make,
        cameraModel: model,
        captureSource: Post.sourceMetaGlasses,
        matchedTaskName: matchedTaskName,
        confidence: confidence,
        suggestedCaption: suggestedCaption,
        privacyRisk: privacyRisk,
        privacyReason: privacyReason,
        canAutoPost: canAutoPost,
        candidateTasks: candidateTasks,
      );
    } on PlatformException catch (e) {
      debugPrint('WearableCaptureService PlatformException: ${e.code} ${e.message}');
      return null;
    } catch (e) {
      debugPrint('WearableCaptureService unexpected error: $e');
      return null;
    } finally {
      _isChecking = false;
    }
  }

  /// 一時JPEGファイルに書き出し、CameraScreen のプレビュー編集画面へ引き渡せるパスを返す
  Future<String> writeTempImageFile(Uint8List bytes) async {
    final tempDir = await getTemporaryDirectory();
    final path =
        '${tempDir.path}/v_instant_glass_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    return path;
  }

  /// 一発投稿から30秒以内の誤爆取り消し（Undo）をサーバーへ依頼する
  Future<bool> undoInstantPost(String postId) async {
    if (postId.trim().isEmpty) return false;
    try {
      final callable = FirebaseFunctions.instance.httpsCallable('undoInstantPost');
      final res = await callable.call<Map<String, dynamic>>({'postId': postId});
      final status = res.data['status']?.toString();
      return status == 'undone' || status == 'already_deleted';
    } catch (e) {
      debugPrint('WearableCaptureService.undoInstantPost error: $e');
      return false;
    }
  }

  /// 設定を最新状態に同期（ログイン直後や起動時に1回呼ぶと App Intent 側と同期される）
  Future<void> syncInitialConfig() async {
    final settings = await loadSettings();
    await _syncSettingsToAppGroup(settings);
  }
}

/// 画面間で共有する「検知済み Metaグラス写真」プロバイダー
/// （ホーム画面またはヒーロータスク画面のどちらかで投稿・スキップしたら両方から即消える）
class DetectedWearablePhotoNotifier
    extends StateNotifier<DetectedWearablePhoto?> {
  DetectedWearablePhotoNotifier() : super(null);

  Future<void> refresh({bool force = false}) async {
    final detected = await WearableCaptureService.instance
        .detectLatestMetaGlassPhoto(force: force);
    if (detected != null) {
      state = detected;
    }
  }

  /// すでに取得済みの検知結果をそのまま反映する（二重APIコール防止用）
  void setDetected(DetectedWearablePhoto photo) {
    state = photo;
  }

  void updateSelectedTask(String taskName) {
    final current = state;
    if (current == null) return;
    state = current.copyWith(matchedTaskName: taskName);
  }

  Future<void> dismissAndMarkHandled() async {
    final current = state;
    state = null;
    if (current != null) {
      await WearableCaptureService.instance.markAssetHandled(current.assetId);
    }
  }

  void clearSilently() {
    state = null;
  }
}

final detectedWearablePhotoProvider = StateNotifierProvider<
    DetectedWearablePhotoNotifier, DetectedWearablePhoto?>((ref) {
  return DetectedWearablePhotoNotifier();
});
