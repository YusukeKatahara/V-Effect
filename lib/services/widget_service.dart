import 'package:home_widget/home_widget.dart';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../utils/date_helper.dart';
import 'streak_service.dart';

class WidgetService {
  WidgetService._();
  static final WidgetService instance = WidgetService._();

  static const String appGroupId = 'group.com.veffect.app.vEffect';
  static const String iOSWidgetName = 'VEffectWidget';

  bool _initialized = false;

  Future<void> initialize() async {
    if (kIsWeb) return; // home_widget は Web 非対応
    if (_initialized) return;
    try {
      await HomeWidget.setAppGroupId(appGroupId);
      _initialized = true;
    } catch (e) {
      debugPrint('WidgetService initialization error: $e');
    }
  }

  /// ウィジェットのデータを更新する
  Future<void> updateWidgetData() async {
    if (kIsWeb) return; // home_widget は Web 非対応
    try {
      if (!_initialized) await initialize();

      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;

      final userSnap = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      if (!userSnap.exists) return;

      final userData = userSnap.data()!;
      final today = DateHelper.toDateString(DateTime.now());
      final lastPostedDate = userData['lastPostedDate']?.toString();
      final isCompleted = lastPostedDate == today;

      final streakData = StreakService.calculateEffectiveStreak(
        streak: (userData['streak'] as num?)?.toInt() ?? 0,
        protections: (userData['streakProtections'] as num?)?.toInt() ?? 0,
        lastPostedDate: lastPostedDate,
      );
      final streakCount = streakData['streak'] ?? 0;

      final recentDatesRaw = userData['recentPostDates'] as List? ?? [];
      final historyDates = recentDatesRaw.map((e) => e.toString()).join(',');

      await HomeWidget.saveWidgetData<bool>('isCompleted', isCompleted);
      await HomeWidget.saveWidgetData<int>('streakCount', streakCount);
      await HomeWidget.saveWidgetData<String>('historyDates', historyDates);

      // ウェアラブル連携・App Intents 向けに、ユーザーのタスクタイトル一覧も App Group に同期
      final rawTasks = userData['tasks'] as List? ?? [];
      final taskTitles = rawTasks
          .map((item) => item is Map ? (item['title']?.toString() ?? '') : item.toString())
          .where((title) => title.trim().isNotEmpty)
          .toList();
      await HomeWidget.saveWidgetData<String>('taskTitlesCsv', taskTitles.join('||'));

      await HomeWidget.updateWidget(
        iOSName: iOSWidgetName,
      );
      
      debugPrint('Widget updated: isCompleted=$isCompleted, streak=$streakCount, historyDatesLength=${historyDates.length}');
    } catch (e) {
      debugPrint('Widget update error: $e');
    }
  }
}
