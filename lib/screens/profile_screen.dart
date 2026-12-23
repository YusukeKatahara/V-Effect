import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'dart:async';
import 'dart:ui' as ui;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:v_effect/l10n/app_localizations.dart';
import '../config/app_colors.dart';
import '../models/app_user.dart';
import '../models/app_task.dart';
import '../models/post.dart';
import '../services/user_service.dart';
import '../services/post_service.dart';
import '../services/sound_service.dart';
import '../widgets/v_effect_header.dart';
import '../utils/date_helper.dart';

import '../widgets/season_hint_modal.dart';
import '../models/season.dart';
import 'edit_profile_screen.dart';
import 'settings_screen.dart';
import 'package:google_fonts/google_fonts.dart';
import 'qr_display_screen.dart';
import 'qr_scanner_screen.dart';
import '../widgets/responsive_container.dart';
import 'past_comparison_screen.dart';
import 'user_profile_screen.dart';
import '../widgets/shimmer_container.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/weekly_review_provider.dart';
import '../providers/yearly_review_provider.dart';
import '../widgets/v_rewind_banner.dart';
import 'weekly_review_screen.dart';
import 'v_rewind/v_rewind_screen.dart';


// ---── コンポーネントのインポート ──
import 'profile/components/profile_header_section.dart';
import 'profile/components/task_section.dart';
import 'profile/components/trending_tasks_bottom_sheet.dart';
import 'profile/components/quest_card.dart';
import 'profile/components/hero_picks_section.dart';
import 'profile/components/habit_planner_sheet.dart';



class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final UserService _userService = UserService.instance;
  final PostService _postService = PostService.instance;
  final _db = FirebaseFirestore.instance;
  late final String _uid;
  bool _loading = true;
  AppUser? _user;
  List<Post> _todayPosts = [];
  Map<String, dynamic> _privateData = {};
  Map<String, Season> _seasonsMap = {};
  Map<String, int> _seasonPostsCountMap = {};
  TaskListFilter _taskFilter = TaskListFilter.all;
  Map<String, int> _weeklyPostsCountMap = {};
  Map<String, int> _monthlyPostsCountMap = {};
  Stream<DocumentSnapshot>? _userStream;
  List<Map<String, dynamic>> _trendingTasks = [];
  StreamSubscription<void>? _postUpdateSubscription;
  StreamSubscription<void>? _userUpdateSubscription;

  /// 選択中のフィルターに応じたヒーロータスク一覧
  List<AppTask> get _filteredTasks {
    if (_user == null) return [];
    switch (_taskFilter) {
      case TaskListFilter.all:
        return _user!.tasks;
      case TaskListFilter.today:
        return _user!.tasks.where((t) => t.isDaily || t.isOneTime || t.isSeason).toList();
      case TaskListFilter.weekly:
        return _user!.tasks.where((t) => t.isWeekly).toList();
      case TaskListFilter.monthly:
        return _user!.tasks.where((t) => t.isMonthly).toList();
    }
  }

  /// 各フィルターカテゴリーごとのタスク数カウント
  Map<TaskListFilter, int> get _taskFilterCounts {
    final tasks = _user?.tasks ?? [];
    return {
      TaskListFilter.all: tasks.length,
      TaskListFilter.today: tasks.where((t) => t.isDaily || t.isOneTime || t.isSeason).length,
      TaskListFilter.weekly: tasks.where((t) => t.isWeekly).length,
      TaskListFilter.monthly: tasks.where((t) => t.isMonthly).length,
    };
  }

  /// フィルターに応じたタスク作成時の初期頻度
  TaskFrequencyType? _initialFrequencyForFilter(TaskListFilter filter) {
    switch (filter) {
      case TaskListFilter.weekly:
        return TaskFrequencyType.weeklyTarget;
      case TaskListFilter.monthly:
        return TaskFrequencyType.monthlyTarget;
      case TaskListFilter.today:
        return TaskFrequencyType.daily;
      case TaskListFilter.all:
        return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _uid = FirebaseAuth.instance.currentUser!.uid;
    _userStream = _db.collection('users').doc(_uid).snapshots();
    _loadPrivateData();
    _loadTrendingTasks();
    _loadProfile();

    // データの更新通知を監視
    _postUpdateSubscription = _postService.updateStream.listen((_) {
      if (mounted) _loadProfile();
    });
    // ヒーロータスク変更の通知を監視
    _userUpdateSubscription = _userService.updateStream.listen((_) {
      if (mounted) _loadProfile();
    });
  }

  @override
  void dispose() {
    SoundService.instance.stopBgm();
    _postUpdateSubscription?.cancel();
    _userUpdateSubscription?.cancel();
    super.dispose();
  }


  Future<void> _loadTrendingTasks() async {
    try {
      final doc = await _db.collection('global_stats').doc('trends').get();
      if (doc.exists && doc.data() != null) {
        final data = doc.data()!;
        if (data.containsKey('trends') && data['trends'] is List) {
          if (mounted) {
            setState(() {
              _trendingTasks = (data['trends'] as List)
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
            });
          }
        }
      }
    } catch (e) {
      debugPrint('Error loading trending tasks: $e');
    }
  }

  Future<void> _loadPrivateData() async {
    final privateSnap =
        await _db
            .collection('users')
            .doc(_uid)
            .collection('private')
            .doc('data')
            .get();
    if (!mounted) return;
    setState(() {
      _privateData =
          privateSnap.exists ? privateSnap.data() as Map<String, dynamic> : {};
      _loading = false;
    });
  }

  Future<void> _loadProfile() async {
    final uid = _userService.currentUid;
    if (uid == null) return;
    try {
      // 非公開情報の再ロード
      await _loadPrivateData();

      // 過去の投稿数のマイグレーションチェック（非同期）
      final userDoc = await _db.collection('users').doc(uid).get();
      AppUser? loadedUser;
      if (userDoc.exists) {
        loadedUser = AppUser.fromFirestore(userDoc);
        if (!loadedUser.totalPostsMigrated || loadedUser.totalPosts == -1) {
          _userService.migrateTotalPosts(uid);
        }
      }

      final processedIds = loadedUser?.processedSeasonTaskIds ?? [];

      // 🚀 現在開催中のシーズンタスクを Firestore から取得
      final now = DateTime.now();
      var seasonsSnap = await _db.collection('seasons')
          .where('startDate', isLessThanOrEqualTo: now)
          .get();

      final existingSeasonTaskIds = (loadedUser?.tasks ?? [])
          .where((t) => t.isSeason && t.seasonId != null)
          .map((t) => t.seasonId!)
          .toSet();

      var activeSeasons = seasonsSnap.docs
          .map((doc) => Season.fromFirestore(doc))
          .where((s) {
            final isRunning = now.isBefore(s.endDate);
            final isKeptByUser = existingSeasonTaskIds.contains(s.id);
            final isNotProcessed = !processedIds.contains(s.id);
            return isRunning && (isNotProcessed || isKeptByUser);
          })
          .toList();

      final seasonTasks = activeSeasons.map((s) => AppTask(
        title: s.taskName,
        isOneTime: false,
        isSeason: true,
        seasonId: s.id,
      )).toList();

      final doc =
          await FirebaseFirestore.instance.collection('users').doc(uid).get();
      if (doc.exists && mounted) {
        final rawUser = AppUser.fromFirestore(doc);

        // 期限切れシーズンタスクを通常タスクに自動移行するマイグレーション
        await _userService.migrateSeasonTasks(rawUser);

        // ワンタイムタスクの期限切れチェックと削除
        await _checkAndCleanupOneTimeTasks(rawUser);

        // ユーザーが既に持っているシーズンタスクも含めて進捗取得
        final allSeasonTasks = <AppTask>[...seasonTasks];
        for (final t in rawUser.tasks.where((t) => t.isSeason)) {
          if (!allSeasonTasks.any((s) => (t.seasonId != null && s.seasonId == t.seasonId) || s.title == t.title)) {
            allSeasonTasks.add(t);
          }
        }

        // シーズン情報とカウントの取得
        final progressData = await _postService.getSeasonProgressMap(uid, allSeasonTasks);
        final Map<String, Season> newSeasonsMap = Map<String, Season>.from(progressData['seasonsMap'] ?? {});
        final Map<String, int> newSeasonPostsCountMap = Map<String, int>.from(progressData['seasonPostsCountMap'] ?? {});

        // 今日の投稿を取得
        final todayPosts = await _postService.getFriendPostsList(uid);

        // 週次・月次の達成進捗計算用投稿を取得（週初め、または月初めの古い方から）
        final now = DateTime.now();
        final startOfWeek = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
        final startOfMonth = DateTime(now.year, now.month, 1);
        final earliestDate = startOfWeek.isBefore(startOfMonth) ? startOfWeek : startOfMonth;

        final periodPosts = await _postService.getMyPostsSince(earliestDate);

        // 再ロード（削除された可能性があるため）
        final freshDoc =
            await FirebaseFirestore.instance.collection('users').doc(uid).get();
        
        final freshRawUser = AppUser.fromFirestore(freshDoc);
        final mergedTasks = List<AppTask>.from(freshRawUser.tasks);
        final newSeasonTasks = <AppTask>[];
        for (final sTask in seasonTasks) {
          final exists = mergedTasks.any(
            (uTask) => uTask.title == sTask.title && uTask.isSeason,
          );
          if (!exists) {
            newSeasonTasks.add(sTask);
          }
        }
        
        bool didAdd = false;
        if (newSeasonTasks.isNotEmpty) {
          // 新規のシーズンタスクはリストの先頭に自動挿入する
          mergedTasks.insertAll(0, newSeasonTasks);
          didAdd = true;
        }

        // 新規追加が発生した場合は、Firestore に保存して同期
        if (didAdd) {
          await _userService.updateProfile(tasks: mergedTasks);
        }

        // 投稿をマージして週次・月次の達成日数を集計
        final allProgressPostsMap = <String, Post>{};
        for (final p in periodPosts) {
          allProgressPostsMap[p.id] = p;
        }
        for (final p in todayPosts) {
          allProgressPostsMap[p.id] = p;
        }
        final allProgressPosts = allProgressPostsMap.values.toList();

        final endOfWeek = startOfWeek.add(const Duration(days: 7));
        final endOfMonth = DateTime(now.year, now.month + 1, 1);

        final Map<String, int> weeklyMap = {};
        final Map<String, int> monthlyMap = {};

        for (final t in mergedTasks) {
          final weekPosts = allProgressPosts.where((p) {
            final isMatch = (p.taskId != null && p.taskId == t.id) || p.taskName == t.title;
            if (!isMatch) return false;
            return (p.createdAt.isAfter(startOfWeek) || p.createdAt.isAtSameMomentAs(startOfWeek)) &&
                   p.createdAt.isBefore(endOfWeek);
          });
          final uniqueWeekDays = weekPosts.map((p) => DateHelper.toDateString(p.createdAt)).toSet().length;
          if (t.id.isNotEmpty) weeklyMap[t.id] = uniqueWeekDays;
          weeklyMap[t.title] = uniqueWeekDays;

          final monthPosts = allProgressPosts.where((p) {
            final isMatch = (p.taskId != null && p.taskId == t.id) || p.taskName == t.title;
            if (!isMatch) return false;
            return (p.createdAt.isAfter(startOfMonth) || p.createdAt.isAtSameMomentAs(startOfMonth)) &&
                   p.createdAt.isBefore(endOfMonth);
          });
          final uniqueMonthDays = monthPosts.map((p) => DateHelper.toDateString(p.createdAt)).toSet().length;
          if (t.id.isNotEmpty) monthlyMap[t.id] = uniqueMonthDays;
          monthlyMap[t.title] = uniqueMonthDays;
        }

        if (mounted) {
          setState(() {
            _user = freshRawUser.copyWith(tasks: mergedTasks);
            _todayPosts = todayPosts;
            _weeklyPostsCountMap = weeklyMap;
            _monthlyPostsCountMap = monthlyMap;
            _seasonsMap = newSeasonsMap;
            _seasonPostsCountMap = newSeasonPostsCountMap;
            _loading = false;
          });
        }
      }
    } catch (e) {
      debugPrint('Error loading profile: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 完了日が昨日以前のワンタイムタスクを自動削除する
  Future<void> _checkAndCleanupOneTimeTasks(AppUser user) async {
    await _userService.cleanupExpiredTasks(user);
  }



  // ---── ヒーロータスクの追加 ──
  Future<void> _addTask({String? initialTitle, TaskFrequencyType? initialFrequency}) async {
    final controller = TextEditingController(text: initialTitle);
    final triggerController = TextEditingController();

    bool isOneTime = false;
    bool isSecret = false;
    String? selectedReminderTime;
    TaskFrequencyType selectedFrequency = initialFrequency ?? TaskFrequencyType.daily;
    int targetCount = selectedFrequency == TaskFrequencyType.weeklyTarget
        ? 3
        : (selectedFrequency == TaskFrequencyType.monthlyTarget ? 8 : 1);

    // AlertDialogからshowModalBottomSheetに変更し、キーボードの真上にせり上がるように設定
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true, // コンテンツサイズに応じて高さを調整可能にする
      backgroundColor: Colors.transparent, // 角丸のコンテナを綺麗に表現するため背景は透明に設定
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (context, setModalState) => Container(
                  decoration: BoxDecoration(
                    color: AppColors.bgElevated,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)), // 上部の角丸デザイン
                  ),
                  padding: EdgeInsets.only(
                    top: 16,
                    left: 16,
                    right: 16,
                    // MediaQueryを使用してキーボードの高さ分（viewInsets.bottom）だけ下部に余白を追加し、上に押し上げる
                    bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // --- タイトルとヒントボタン ---
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              AppLocalizations.of(context)!.profileScreenAddTask,
                              style: TextStyle(
                                color: AppColors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.lightbulb_outline,
                                color: AppColors.accentGold,
                                size: 18,
                              ),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              onPressed: () => _showHabitTipsDialog(context),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        // --- トリガー入力欄（習慣化のきっかけとなる行動、例：ワークアウト後） ---
                        TextField(
                          controller: triggerController,
                          style: TextStyle(color: AppColors.white, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: AppLocalizations.of(context)!.profileScreenTaskTriggerHint,
                            hintStyle: TextStyle(color: AppColors.grey30, fontSize: 14),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // --- タスク名入力欄 ---
                        TextField(
                          controller: controller,
                          autofocus: true,
                          style: TextStyle(color: AppColors.white, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: AppLocalizations.of(context)!.profileScreenTaskNameHint,
                            hintStyle: TextStyle(color: AppColors.grey30, fontSize: 14),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                        ),
                        const SizedBox(height: 8),
                        _buildHabitPreviewForDialog(triggerController, controller),
                        const SizedBox(height: 12),
                        // --- 達成頻度（毎日 / 週○回 / 月○回） ---
                        if (!isOneTime) ...[
                          _buildFrequencySelector(
                            selectedFrequency: selectedFrequency,
                            targetCount: targetCount,
                            setModalState: setModalState,
                            onChanged: (newFreq, newCount) {
                              selectedFrequency = newFreq;
                              targetCount = newCount;
                            },
                          ),
                          const SizedBox(height: 12),
                        ],
                        // --- リマインダー時間（プリセット＋カスタム） ---
                        Text(
                          AppLocalizations.of(context)!.taskReminderTitle,
                          style: TextStyle(color: AppColors.white, fontSize: 13, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              ...[
                                {'label': AppLocalizations.of(context)!.taskReminderNone, 'value': null},
                                {'label': AppLocalizations.of(context)!.taskReminderMorning, 'value': '08:00'},
                                {'label': AppLocalizations.of(context)!.taskReminderNoon, 'value': '12:00'},
                                {'label': AppLocalizations.of(context)!.taskReminderNight, 'value': '21:00'},
                              ].map((p) {
                                final label = p['label'] as String;
                                final value = p['value'];
                                final isSelected = selectedReminderTime == value;

                                return Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    label: Text(label),
                                    selected: isSelected,
                                    onSelected: (selected) {
                                      if (selected) {
                                        setModalState(() {
                                          selectedReminderTime = value;
                                        });
                                      }
                                    },
                                    labelStyle: TextStyle(
                                      color: isSelected ? Colors.black : Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    selectedColor: AppColors.accentGold,
                                    backgroundColor: AppColors.grey20,
                                    showCheckmark: false,
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                  ),
                                );
                              }),
                              ChoiceChip(
                                label: Text(
                                  (selectedReminderTime != null &&
                                          selectedReminderTime != '08:00' &&
                                          selectedReminderTime != '12:00' &&
                                          selectedReminderTime != '21:00')
                                      ? '⏱️ $selectedReminderTime'
                                      : '⏱️ ${AppLocalizations.of(context)!.taskReminderCustom}',
                                ),
                                selected: (selectedReminderTime != null &&
                                    selectedReminderTime != '08:00' &&
                                    selectedReminderTime != '12:00' &&
                                    selectedReminderTime != '21:00'),
                                onSelected: (selected) async {
                                  _showReminderTimePicker(
                                    context: context,
                                    currentReminderTime: selectedReminderTime,
                                    onTimeSelected: (formattedTime) {
                                      setModalState(() {
                                        selectedReminderTime = formattedTime;
                                      });
                                    },
                                  );
                                },
                                labelStyle: TextStyle(
                                  color: (selectedReminderTime != null &&
                                          selectedReminderTime != '08:00' &&
                                          selectedReminderTime != '12:00' &&
                                          selectedReminderTime != '21:00')
                                      ? Colors.black
                                      : Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                                selectedColor: AppColors.accentGold,
                                backgroundColor: AppColors.grey20,
                                showCheckmark: false,
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        // --- 単発タスク切り替えスイッチ ---
                        SwitchListTile(
                          visualDensity: VisualDensity.compact,
                          title: Text(
                            'One-Time Task',
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: 13,
                            ),
                          ),
                          subtitle: Text(
                            AppLocalizations.of(context)!.profileScreenOneTimeTaskTitle,
                            style: TextStyle(
                              color: AppColors.grey50,
                              fontSize: 10,
                            ),
                          ),
                          value: isOneTime,
                          activeColor: AppColors.accentGold,
                          onChanged: (val) {
                            setModalState(() => isOneTime = val);
                          },
                          contentPadding: EdgeInsets.zero,
                        ),
                        const SizedBox(height: 4),
                        SwitchListTile(
                          visualDensity: VisualDensity.compact,
                          title: Text(
                            AppLocalizations.of(context)!.profileScreenSecretTaskTitle,
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: 13,
                            ),
                          ),
                          subtitle: Text(
                            AppLocalizations.of(context)!.profileScreenSecretTaskSubtitle,
                            style: TextStyle(
                              color: AppColors.grey50,
                              fontSize: 10,
                            ),
                          ),
                          value: isSecret,
                          activeColor: AppColors.accentGold,
                          onChanged: (val) {
                            setModalState(() => isSecret = val);
                          },
                          contentPadding: EdgeInsets.zero,
                        ),
                        const SizedBox(height: 12),
                        // --- 操作ボタン（キャンセル・追加） ---
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: Text(
                                AppLocalizations.of(context)!.editProfileCancel,
                                style: TextStyle(color: AppColors.grey50),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                             onPressed: () => Navigator.pop(ctx, {
                                'title': controller.text,
                                'trigger': triggerController.text,
                                'frequencyType': selectedFrequency,
                                'targetCount': targetCount,
                                'isOneTime': isOneTime,
                                'isSecret': isSecret,
                                'reminderTime': selectedReminderTime,
                              }),
                              child: Text(
                                AppLocalizations.of(context)!.profileScreenAddTask,
                                style: TextStyle(color: AppColors.white, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
          ),
    );

    if (result != null && result['title'].toString().trim().isNotEmpty) {
      final rawTitle = result['title'].toString().trim();
      // デバッグ・テスト用：タイトルが [SEASON] で始まる場合はシーズンタスクとして登録する
      final isDebugSeason = rawTitle.toUpperCase().startsWith('[SEASON]');
      final title = isDebugSeason ? rawTitle.substring('[SEASON]'.length).trim() : rawTitle;

      final newTask = AppTask(
        title: title.isEmpty ? 'Test Season Task' : title,
        trigger: result['trigger']?.toString().trim().isEmpty == true ? null : result['trigger']?.toString().trim(),
        frequencyType: (result['frequencyType'] as TaskFrequencyType?) ?? TaskFrequencyType.daily,
        targetCount: (result['targetCount'] as int?) ?? 1,
        isOneTime: result['isOneTime'] as bool,
        isSeason: isDebugSeason,
        seasonId: isDebugSeason ? 'debug_season_test' : null,
        isSecret: result['isSecret'] as bool? ?? false,
        reminderTime: result['reminderTime'] as String?,
      );

      final updatedTasks = List<AppTask>.from(_user!.tasks);
      if (isDebugSeason) {
        updatedTasks.insert(0, newTask);
      } else {
        updatedTasks.add(newTask);
      }
      
      await _userService.updateProfile(tasks: updatedTasks);
      _loadProfile();
    }
  }

  // ---── ヒーロータスクの編集 ──
  Future<void> _editTask(int index) async {
    final task = _user!.tasks[index];
    final controller = TextEditingController(text: task.title);
    final triggerController = TextEditingController(text: task.trigger);

    bool isOneTime = task.isOneTime;
    bool isSecret = task.isSecret;
    String? selectedReminderTime = task.reminderTime;
    TaskFrequencyType selectedFrequency = task.frequencyType;
    int targetCount = task.targetCount;

    // AlertDialogからshowModalBottomSheetに変更し、キーボードの真上にせり上がるように設定
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true, // コンテンツサイズに応じて高さを調整可能にする
      backgroundColor: Colors.transparent, // 角丸のコンテナを綺麗に表現するため背景は透明に設定
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (context, setModalState) => Container(
                  decoration: BoxDecoration(
                    color: AppColors.bgElevated,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)), // 上部の角丸デザイン
                  ),
                  padding: EdgeInsets.only(
                    top: 16,
                    left: 16,
                    right: 16,
                    // MediaQueryを使用してキーボードの高さ分（viewInsets.bottom）だけ下部に余白を追加し、上に押し上げる
                    bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // --- タイトルとヒントボタン ---
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              AppLocalizations.of(context)!.profileScreenEditTask,
                              style: TextStyle(
                                color: AppColors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.lightbulb_outline,
                                color: AppColors.accentGold,
                                size: 18,
                              ),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              onPressed: () => _showHabitTipsDialog(context),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        // --- トリガー入力欄（習慣化のきっかけとなる行動、例：ワークアウト後） ---
                        TextField(
                          controller: triggerController,
                          style: TextStyle(color: AppColors.white, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: AppLocalizations.of(context)!.profileScreenTaskTriggerHint,
                            hintStyle: TextStyle(color: AppColors.grey30, fontSize: 14),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // --- タスク名入力欄 ---
                        TextField(
                          controller: controller,
                          autofocus: true,
                          style: TextStyle(color: AppColors.white, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: AppLocalizations.of(context)!.profileScreenTaskNameHint,
                            hintStyle: TextStyle(color: AppColors.grey30, fontSize: 14),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                        ),
                        const SizedBox(height: 8),
                        _buildHabitPreviewForDialog(triggerController, controller),
                        const SizedBox(height: 12),
                        // --- 達成頻度（毎日 / 週○回 / 月○回） ---
                        if (!isOneTime) ...[
                          _buildFrequencySelector(
                            selectedFrequency: selectedFrequency,
                            targetCount: targetCount,
                            setModalState: setModalState,
                            onChanged: (newFreq, newCount) {
                              selectedFrequency = newFreq;
                              targetCount = newCount;
                            },
                          ),
                          const SizedBox(height: 12),
                        ],
                        // --- リマインダー時間（プリセット＋カスタム） ---
                        Text(
                          AppLocalizations.of(context)!.taskReminderTitle,
                          style: TextStyle(color: AppColors.white, fontSize: 13, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              ...[
                                {'label': AppLocalizations.of(context)!.taskReminderNone, 'value': null},
                                {'label': AppLocalizations.of(context)!.taskReminderMorning, 'value': '08:00'},
                                {'label': AppLocalizations.of(context)!.taskReminderNoon, 'value': '12:00'},
                                {'label': AppLocalizations.of(context)!.taskReminderNight, 'value': '21:00'},
                              ].map((p) {
                                final label = p['label'] as String;
                                final value = p['value'];
                                final isSelected = selectedReminderTime == value;

                                return Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    label: Text(label),
                                    selected: isSelected,
                                    onSelected: (selected) {
                                      if (selected) {
                                        setModalState(() {
                                          selectedReminderTime = value;
                                        });
                                      }
                                    },
                                    labelStyle: TextStyle(
                                      color: isSelected ? Colors.black : Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    selectedColor: AppColors.accentGold,
                                    backgroundColor: AppColors.grey20,
                                    showCheckmark: false,
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                  ),
                                );
                              }),
                              ChoiceChip(
                                label: Text(
                                  (selectedReminderTime != null &&
                                          selectedReminderTime != '08:00' &&
                                          selectedReminderTime != '12:00' &&
                                          selectedReminderTime != '21:00')
                                      ? '⏱️ $selectedReminderTime'
                                      : '⏱️ ${AppLocalizations.of(context)!.taskReminderCustom}',
                                ),
                                selected: (selectedReminderTime != null &&
                                    selectedReminderTime != '08:00' &&
                                    selectedReminderTime != '12:00' &&
                                    selectedReminderTime != '21:00'),
                                onSelected: (selected) async {
                                  _showReminderTimePicker(
                                    context: context,
                                    currentReminderTime: selectedReminderTime,
                                    onTimeSelected: (formattedTime) {
                                      setModalState(() {
                                        selectedReminderTime = formattedTime;
                                      });
                                    },
                                  );
                                },
                                labelStyle: TextStyle(
                                  color: (selectedReminderTime != null &&
                                          selectedReminderTime != '08:00' &&
                                          selectedReminderTime != '12:00' &&
                                          selectedReminderTime != '21:00')
                                      ? Colors.black
                                      : Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                                selectedColor: AppColors.accentGold,
                                backgroundColor: AppColors.grey20,
                                showCheckmark: false,
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        // --- 単発タスク切り替えスイッチ ---
                        SwitchListTile(
                          visualDensity: VisualDensity.compact,
                          title: Text(
                            'One-Time Task',
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: 13,
                            ),
                          ),
                          subtitle: Text(
                            AppLocalizations.of(context)!.profileScreenOneTimeTaskTitle,
                            style: TextStyle(
                              color: AppColors.grey50,
                              fontSize: 10,
                            ),
                          ),
                          value: isOneTime,
                          activeColor: AppColors.accentGold,
                          onChanged: (val) {
                            setModalState(() => isOneTime = val);
                          },
                          contentPadding: EdgeInsets.zero,
                        ),
                        const SizedBox(height: 4),
                        SwitchListTile(
                          visualDensity: VisualDensity.compact,
                          title: Text(
                            AppLocalizations.of(context)!.profileScreenSecretTaskTitle,
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: 13,
                            ),
                          ),
                          subtitle: Text(
                            AppLocalizations.of(context)!.profileScreenSecretTaskSubtitle,
                            style: TextStyle(
                              color: AppColors.grey50,
                              fontSize: 10,
                            ),
                          ),
                          value: isSecret,
                          activeColor: AppColors.accentGold,
                          onChanged: (val) {
                            setModalState(() => isSecret = val);
                          },
                          contentPadding: EdgeInsets.zero,
                        ),
                        const SizedBox(height: 12),
                        // --- 操作ボタン（キャンセル・保存） ---
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: Text(
                                AppLocalizations.of(context)!.editProfileCancel,
                                style: TextStyle(color: AppColors.grey50),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                             onPressed: () => Navigator.pop(ctx, {
                                'title': controller.text,
                                'trigger': triggerController.text,
                                'frequencyType': selectedFrequency,
                                'targetCount': targetCount,
                                'isOneTime': isOneTime,
                                'isSecret': isSecret,
                                'reminderTime': selectedReminderTime,
                              }),
                              child: Text(
                                AppLocalizations.of(context)!.profileScreenSaveTask,
                                style: TextStyle(color: AppColors.white, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
          ),
    );

    if (result != null && result['title'].toString().trim().isNotEmpty) {
      final oldTitle = task.title;
      final newTitle = result['title'].toString().trim();
      
      final updatedTasks = List<AppTask>.from(_user!.tasks);
      final newTrigger = result['trigger']?.toString().trim().isEmpty == true ? null : result['trigger']?.toString().trim();

      final newReminderTime = result['reminderTime'] as String?;
      final newFrequencyType = (result['frequencyType'] as TaskFrequencyType?) ?? task.frequencyType;
      final newTargetCount = (result['targetCount'] as int?) ?? task.targetCount;
      updatedTasks[index] = task.copyWith(
        title: newTitle,
        trigger: newTrigger,
        clearTrigger: newTrigger == null,
        frequencyType: newFrequencyType,
        targetCount: newTargetCount,
        isOneTime: result['isOneTime'] as bool,
        isSecret: result['isSecret'] as bool? ?? false,
        reminderTime: newReminderTime,
        clearReminderTime: newReminderTime == null,
      );
      await _userService.updateProfile(tasks: updatedTasks);
      
      if (oldTitle != newTitle) {
        await _postService.updateTaskNameForPosts(oldTitle, newTitle);
      }
      
      _loadProfile();
    }
  }

  /// 達成頻度（毎日 / 週○回 / 月○回）と目標回数の入力セクション
  Widget _buildFrequencySelector({
    required TaskFrequencyType selectedFrequency,
    required int targetCount,
    required void Function(void Function()) setModalState,
    required void Function(TaskFrequencyType newFrequency, int newTargetCount) onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '達成ペース',
          style: TextStyle(color: AppColors.white, fontSize: 13, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _buildFrequencyChip(
              label: '毎日',
              isSelected: selectedFrequency == TaskFrequencyType.daily,
              onTap: () {
                setModalState(() {
                  onChanged(TaskFrequencyType.daily, 1);
                });
              },
            ),
            const SizedBox(width: 8),
            _buildFrequencyChip(
              label: '週○回',
              isSelected: selectedFrequency == TaskFrequencyType.weeklyTarget,
              onTap: () {
                setModalState(() {
                  final newCount = (targetCount < 1 || targetCount > 7) ? 3 : targetCount;
                  onChanged(TaskFrequencyType.weeklyTarget, newCount);
                });
              },
            ),
            const SizedBox(width: 8),
            _buildFrequencyChip(
              label: '月○回',
              isSelected: selectedFrequency == TaskFrequencyType.monthlyTarget,
              onTap: () {
                setModalState(() {
                  final newCount = (targetCount < 1 || targetCount > 31) ? 8 : targetCount;
                  onChanged(TaskFrequencyType.monthlyTarget, newCount);
                });
              },
            ),
          ],
        ),
        if (selectedFrequency != TaskFrequencyType.daily) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.grey20,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  selectedFrequency == TaskFrequencyType.weeklyTarget ? '週あたりの目標' : '月あたりの目標',
                  style: TextStyle(color: AppColors.grey50, fontSize: 12),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      icon: Icon(
                        Icons.remove_circle_outline,
                        size: 20,
                        color: targetCount > 1 ? AppColors.white : AppColors.grey30,
                      ),
                      onPressed: targetCount > 1
                          ? () {
                              setModalState(() {
                                onChanged(selectedFrequency, targetCount - 1);
                              });
                            }
                          : null,
                    ),
                    Container(
                      constraints: const BoxConstraints(minWidth: 50),
                      alignment: Alignment.center,
                      child: Text(
                        selectedFrequency == TaskFrequencyType.weeklyTarget
                            ? '$targetCount 回 / 週'
                            : '$targetCount 回 / 月',
                        style: TextStyle(
                          color: AppColors.accentGold,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      icon: Icon(
                        Icons.add_circle_outline,
                        size: 20,
                        color: (selectedFrequency == TaskFrequencyType.weeklyTarget ? targetCount < 7 : targetCount < 31)
                            ? AppColors.white
                            : AppColors.grey30,
                      ),
                      onPressed: (selectedFrequency == TaskFrequencyType.weeklyTarget ? targetCount < 7 : targetCount < 31)
                          ? () {
                              setModalState(() {
                                onChanged(selectedFrequency, targetCount + 1);
                              });
                            }
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFrequencyChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? AppColors.accentGold : AppColors.grey20,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? AppColors.accentGold : AppColors.white.withValues(alpha: 0.1),
              width: 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isSelected ? Colors.black : Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }

  // ---── 習慣化のコツをポップアップ表示 ──
  void _showHabitTipsDialog(BuildContext context) {
    showDialog(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: AppColors.bgElevated,
            title: Row(
              children: [
                Icon(
                  Icons.lightbulb_outline,
                  color: AppColors.accentGold,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  AppLocalizations.of(context)!.profileScreenHabitTipsTitle,
                  style: GoogleFonts.notoSansJp(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppColors.accentGold,
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppLocalizations.of(context)!.habitStackingHint,
                  style: GoogleFonts.notoSansJp(
                    fontSize: 13,
                    color: AppColors.grey50,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  AppLocalizations.of(context)!.temptationBundlingHint,
                  style: GoogleFonts.notoSansJp(
                    fontSize: 13,
                    color: AppColors.grey50,
                    height: 1.5,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  AppLocalizations.of(context)!.profileScreenHabitTipsClose,
                  style: TextStyle(color: AppColors.white),
                ),
              ),
            ],
          ),
    );
  }

  // ---── ヒーロータスクの削除 ──
  Future<void> _deleteTask(int index) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: AppColors.bgElevated,
            title: Text(
              AppLocalizations.of(context)!.profileScreenDeleteTaskTitle,
              style: TextStyle(color: AppColors.white),
            ),
            content: Text(AppLocalizations.of(context)!.profileScreenDeleteTaskMessage),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(
                  AppLocalizations.of(context)!.profileScreenDeleteTaskCancel,
                  style: TextStyle(color: AppColors.grey50),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  AppLocalizations.of(context)!.profileScreenDeleteTaskButton,
                  style: TextStyle(color: AppColors.error),
                ),
              ),
            ],
          ),
    );

    if (confirmed == true) {
      final task = _user!.tasks[index];
      // シーズンタスクを手動で削除した場合は、自動復活を防ぐために処理済み（スキップ）として記録
      if (task.isSeason && task.seasonId != null) {
        await _userService.markSeasonTaskAsProcessed(task.seasonId!);
      }

      final updatedTasks = List<AppTask>.from(_user!.tasks)..removeAt(index);
      if (updatedTasks.length != _user!.tasks.length) {
        await _userService.updateProfile(tasks: updatedTasks);
        _loadProfile();
      }
    }
  }

  Widget _buildHabitPreviewForDialog(
    TextEditingController triggerCtrl,
    TextEditingController taskCtrl,
  ) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: taskCtrl,
      builder: (context, taskVal, _) {
        return ValueListenableBuilder<TextEditingValue>(
          valueListenable: triggerCtrl,
          builder: (context, triggerVal, _) {
            final hasTrigger = triggerVal.text.trim().isNotEmpty;
            final hasQuest = taskVal.text.trim().isNotEmpty;

            if (!hasTrigger && !hasQuest) {
                  return const SizedBox.shrink();
                }

                // 余白やフォントサイズを極限まで縮小し、スクロールを減らすようにレイアウトを最適化
                return Container(
                  margin: const EdgeInsets.only(top: 4),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.grey10,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (hasTrigger) ...[
                        Text(
                          triggerVal.text.trim(),
                          style: GoogleFonts.notoSansJp(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textSecondary,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 2),
                        Icon(
                          Icons.arrow_downward_rounded,
                          size: 10,
                          color: AppColors.grey50,
                        ),
                        const SizedBox(height: 2),
                      ],
                      Text(
                        hasQuest ? taskVal.text.trim() : AppLocalizations.of(context)!.profileNoTaskPlaceholder,
                        style: GoogleFonts.notoSerifJp(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: hasQuest ? AppColors.accentGold : AppColors.grey50,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                );
          },
        );
      },
    );
  }

  Widget _buildSkeleton() {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ヘッダー部分のシマー
            Row(
              children: [
                const ShimmerContainer.circular(size: 80),
                const SizedBox(width: 20),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ShimmerContainer(width: 140, height: 24, borderRadius: 4),
                    SizedBox(height: 8),
                    ShimmerContainer(width: 90, height: 14, borderRadius: 4),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 40),
            // スタッツ部分のシマー
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(
                3,
                (i) => const Column(
                  children: [
                    ShimmerContainer(width: 40, height: 20, borderRadius: 4),
                    SizedBox(height: 8),
                    ShimmerContainer(width: 60, height: 12, borderRadius: 4),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 40),
            // 進捗（ストリークプログレス）セクションを模した大きなシマー
            const ShimmerContainer(
              width: double.infinity,
              height: 120,
              borderRadius: 16,
            ),
            const SizedBox(height: 40),
            // タスク一覧用の骨組みシマー
            const ShimmerContainer(width: 120, height: 18, borderRadius: 4),
            const SizedBox(height: 16),
            ...List.generate(
              2,
              (index) => Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  children: [
                    const ShimmerContainer.circular(size: 24),
                    const SizedBox(width: 12),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ShimmerContainer(width: 180, height: 14, borderRadius: 4),
                        SizedBox(height: 6),
                        ShimmerContainer(width: 120, height: 10, borderRadius: 4),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgBase,
      body:
          _user == null && _loading
              ? _buildSkeleton()
              : SafeArea(
                child: StreamBuilder<DocumentSnapshot>(
                  stream: _userStream,
                  builder: (context, snapshot) {
                    if (snapshot.hasData && snapshot.data!.exists) {
                      final rawUser = AppUser.fromFirestore(snapshot.data!);
                      _user = rawUser;
                    }
                    if (_user == null) return _buildEmptyState();
                    return _buildContent();
                  },
                ),
              ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Text(
        AppLocalizations.of(context)!.profileScreenProfileNotFound,
        style: TextStyle(color: AppColors.textSecondary),
      ),
    );
  }

  Widget _buildContent() {
    return Column(
      children: [
        _buildTitleBar(),
        Expanded(
          child: ResponsiveContainer(
            maxWidth: 600, // Profile can be slightly wider
            child: RefreshIndicator(
              onRefresh: _loadProfile,
              color: AppColors.primary,
              backgroundColor: AppColors.bgSurface,
              child: CustomScrollView(
                slivers: [
                  // ---── プロフィールヘッダー ──
                  SliverToBoxAdapter(
                    child: ProfileHeaderSection(
                      user: _user!,
                      uid: _uid,
                      onQrPressed: _showQrActionDialog,
                    ),
                  ),
  
                  // ---── ストリークプログレス（進捗状況） ──
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverToBoxAdapter(child: _buildStreakProgressCard()),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
  
                  // ---── 過去の軌跡を振り返るボタン ──────────────────────────
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverToBoxAdapter(
                      child: GestureDetector(
                        onTap: () {
                          if (_user == null) return;
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => PastComparisonScreen(userTasks: _user!.tasks),
                            ),
                          );
                        },
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                          decoration: BoxDecoration(
                            color: AppColors.bgElevated,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AppColors.accentGold, width: 1.5),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.isDark
                                    ? Colors.transparent
                                    : AppColors.accentGold.withValues(alpha: 0.08),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              // より柔らかい表現にするため、ひらがな表記の「積み重ねを振りかえる」にしました
                              Text(
                                AppLocalizations.of(context)!.profileScreenReviewButton,
                                style: GoogleFonts.notoSansJp(
                                  color: AppColors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                  
                  // ---── V-REWIND（年間振り返り）アーカイブ導線 ──
                  Consumer(
                    builder: (context, ref, child) {
                      final rewindConfig = ref.watch(yearlyReviewConfigProvider);
                      if (!rewindConfig.enabled) {
                        return const SliverToBoxAdapter(child: SizedBox.shrink());
                      }
                      return SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                        sliver: SliverToBoxAdapter(
                          child: VRewindBanner(
                            year: rewindConfig.year,
                            isCompact: true,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) =>
                                      VRewindScreen(year: rewindConfig.year),
                                ),
                              );
                            },
                          ),
                        ),
                      );
                    },
                  ),

                  // ---── 既読時の今週の振り返りバナー（週末のみ表示） ──
                  Consumer(
                    builder: (context, ref, child) {
                      final isWeeklyReviewReadAsync = ref.watch(isWeeklyReviewReadProvider);
                      final isWeeklyReviewRead = isWeeklyReviewReadAsync.value ?? false;
                      final isWeekend = DateTime.now().weekday == DateTime.saturday || DateTime.now().weekday == DateTime.sunday;

                      if (isWeekend && isWeeklyReviewRead) {
                        return SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                          sliver: SliverToBoxAdapter(
                            child: _buildProfileWeeklyReviewBanner(context, ref),
                          ),
                        );
                      }
                      return const SliverToBoxAdapter(child: SizedBox.shrink());
                    },
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),

                  // ---── HERO PICKS セクション ──────────────────────────
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverToBoxAdapter(
                      child: HeroPicksSection(
                        picks: _user!.heroPicks,
                        isOwner: true,
                        onPicksChanged: _loadProfile,
                        onPreview: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              settings: RouteSettings(
                                arguments: {
                                  'uid': _user!.uid,
                                  'username': _user!.username,
                                  'photoUrl': _user!.photoUrl,
                                },
                              ),
                              builder: (_) => const UserProfileScreen(),
                            ),
                          );
                        },

                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),


                  // ---── ヒーロータスクセクション ──

                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverTaskSectionHeader(
                      onShowTrendingTasks: () {
                        showTrendingTasksBottomSheet(
                          context,
                          trendingTasks: _trendingTasks,
                          onAddTask: ({String? initialTitle}) => _addTask(
                            initialTitle: initialTitle,
                            initialFrequency: _initialFrequencyForFilter(_taskFilter),
                          ),
                          existingTaskTitles:
                              _user?.tasks.map((t) => t.title).toList() ?? [],
                        );
                      },
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 8)),

                  if (_user!.tasks.isEmpty)
                    SliverPadding(
                      key: const ValueKey('profile_empty_task_card_padding'),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      sliver: SliverEmptyTaskCard(
                        onAddTask: () => _addTask(initialFrequency: _initialFrequencyForFilter(_taskFilter)),
                      ),
                    )
                  else ...[
                    // フィルターピル (ALL / TODAY / WEEKLY / MONTHLY)
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      sliver: SliverTaskFilterPills(
                        selectedFilter: _taskFilter,
                        counts: _taskFilterCounts,
                        onSelectFilter: (filter) {
                          setState(() {
                            _taskFilter = filter;
                          });
                        },
                      ),
                    ),

                    if (_filteredTasks.isEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        sliver: SliverFilteredEmptyCard(
                          filter: _taskFilter,
                          onAddTask: () => _addTask(initialFrequency: _initialFrequencyForFilter(_taskFilter)),
                        ),
                      )
                    else if (_taskFilter == TaskListFilter.all) ...[
                      SliverPadding(
                        key: const ValueKey('profile_reorderable_list_padding'),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        sliver: SliverReorderableList(
                          itemCount: _user!.tasks.length,
                          onReorder: (int oldIndex, int newIndex) async {
                            if (oldIndex < newIndex) {
                              newIndex -= 1;
                            }
                            final updatedTasks = List<AppTask>.from(_user!.tasks);
                            final task = updatedTasks.removeAt(oldIndex);
                            updatedTasks.insert(newIndex, task);
                            
                            setState(() {
                              _user!.tasks.clear();
                              _user!.tasks.addAll(updatedTasks);
                            });
                            
                            await _userService.updateProfile(tasks: updatedTasks);
                            _loadProfile();
                          },
                          itemBuilder: (context, index) {
                            final task = _user!.tasks[index];
                            return ReorderableDelayedDragStartListener(
                              key: ValueKey(task.id.isNotEmpty ? task.id : 'task_${task.title}_$index'),
                              index: index,
                              child: QuestCard(
                                index: index,
                                task: task,
                                seasonsMap: _seasonsMap,
                                seasonPostsCountMap: _seasonPostsCountMap,
                                todayPosts: _todayPosts,
                                weeklyPostsCountMap: _weeklyPostsCountMap,
                                monthlyPostsCountMap: _monthlyPostsCountMap,
                                onTap: () {
                                  if (task.isSeason) {
                                    final isWinterArc = task.title.replaceAll(RegExp(r'\s+'), '').toUpperCase().contains('WINTERARC') ||
                                        (task.seasonId != null && task.seasonId!.toLowerCase().contains('winter_arc'));
                                    final season = _seasonsMap[task.seasonId] ??
                                        (isWinterArc ? _seasonsMap['winter_arc_2026'] : null) ??
                                        _seasonsMap['debug_season'] ??
                                        _seasonsMap['debug_season_test'] ??
                                        Season.createFallback(
                                          task.title,
                                          seasonId: task.seasonId,
                                        );
                                    
                                    SeasonHintModal.show(context, task, season, (newTrigger) async {
                                      final updatedTasks = List<AppTask>.from(_user!.tasks);
                                      updatedTasks[index] = task.copyWith(
                                        trigger: newTrigger.isEmpty ? null : newTrigger,
                                        clearTrigger: newTrigger.isEmpty,
                                      );
                                      await _userService.updateProfile(tasks: updatedTasks);
                                      _loadProfile();
                                    });
                                  } else {
                                    _editTask(index);
                                  }
                                },
                                onDelete: () => _deleteTask(index),
                              ),
                            );
                          },
                        ),
                      ),
                    ] else ...[
                      SliverPadding(
                        key: ValueKey('profile_filtered_list_padding_${_taskFilter.name}'),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, index) {
                              final task = _filteredTasks[index];
                              final masterIndex = _user!.tasks.indexOf(task);
                              return QuestCard(
                                key: ValueKey(task.id.isNotEmpty ? task.id : 'task_${task.title}_$index'),
                                index: masterIndex != -1 ? masterIndex : index,
                                task: task,
                                seasonsMap: _seasonsMap,
                                seasonPostsCountMap: _seasonPostsCountMap,
                                todayPosts: _todayPosts,
                                weeklyPostsCountMap: _weeklyPostsCountMap,
                                monthlyPostsCountMap: _monthlyPostsCountMap,
                                onTap: () {
                                  if (task.isSeason) {
                                    final isWinterArc = task.title.replaceAll(RegExp(r'\s+'), '').toUpperCase().contains('WINTERARC') ||
                                        (task.seasonId != null && task.seasonId!.toLowerCase().contains('winter_arc'));
                                    final season = _seasonsMap[task.seasonId] ??
                                        (isWinterArc ? _seasonsMap['winter_arc_2026'] : null) ??
                                        _seasonsMap['debug_season'] ??
                                        _seasonsMap['debug_season_test'] ??
                                        Season.createFallback(
                                          task.title,
                                          seasonId: task.seasonId,
                                        );
                                    
                                    SeasonHintModal.show(context, task, season, (newTrigger) async {
                                      final currentIdx = _user!.tasks.indexOf(task);
                                      if (currentIdx == -1) return;
                                      final updatedTasks = List<AppTask>.from(_user!.tasks);
                                      updatedTasks[currentIdx] = task.copyWith(
                                        trigger: newTrigger.isEmpty ? null : newTrigger,
                                        clearTrigger: newTrigger.isEmpty,
                                      );
                                      await _userService.updateProfile(tasks: updatedTasks);
                                      _loadProfile();
                                    });
                                  } else {
                                    final currentIdx = _user!.tasks.indexOf(task);
                                    if (currentIdx != -1) {
                                      _editTask(currentIdx);
                                    }
                                  }
                                },
                                onDelete: () {
                                  final currentIdx = _user!.tasks.indexOf(task);
                                  if (currentIdx != -1) {
                                    _deleteTask(currentIdx);
                                  }
                                },
                              );
                            },
                            childCount: _filteredTasks.length,
                          ),
                        ),
                      ),
                    ],
                    const SliverToBoxAdapter(child: SizedBox(height: 8)),
                    SliverPadding(
                      key: const ValueKey('profile_add_task_slot_padding'),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      sliver: SliverAddTaskSlot(
                        onAddTask: () => _addTask(initialFrequency: _initialFrequencyForFilter(_taskFilter)),
                      ),
                    ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 120)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTitleBar() {
    return VEffectHeader(
      leading: IconButton(
        icon: Icon(Icons.edit_outlined, color: AppColors.white, size: 22),
        onPressed: () async {
          if (_user == null) return;
          final didUpdate = await Navigator.push<bool>(
            context,
            MaterialPageRoute(
              builder: (_) => EditProfileScreen(
                user: _user!,
                privateData: _privateData,
              ),
            ),
          );
          if (didUpdate == true) {
            _loadProfile();
          }
        },
      ),
      trailing: IconButton(
        icon: Icon(Icons.settings_outlined, color: AppColors.white, size: 22),
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SettingsScreen()),
          );
        },
      ),
    );
  }

  void _showQrActionDialog() {
    if (_user == null) return;
    showDialog(
      context: context,
      builder:
          (ctx) => SimpleDialog(
            backgroundColor: AppColors.bgSurface,
            title: Text(
              AppLocalizations.of(context)!.profileScreenQrTitle,
              style: TextStyle(color: AppColors.textPrimary),
            ),
            children: [
              SimpleDialogOption(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => QrDisplayScreen(user: _user!),
                    ),
                  );
                },
                child: Text(
                  AppLocalizations.of(context)!.profileScreenQrDisplay,
                  style: TextStyle(color: AppColors.textPrimary, fontSize: 16),
                ),
              ),
              SimpleDialogOption(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const QrScannerScreen()),
                  );
                },
                child: Text(
                  AppLocalizations.of(context)!.profileScreenQrScan,
                  style: TextStyle(color: AppColors.textPrimary, fontSize: 16),
                ),
              ),
            ],
          ),
    );
  }

  /// 習慣プランナー（予定・過去達成）ボトムシートを表示します
  void _showHabitPlanner({DateTime? initialDate}) {
    if (_user == null) return;
    HabitPlannerSheet.show(
      context,
      user: _user!,
      initialDate: initialDate,
      onScheduleUpdated: () {
        _loadProfile();
      },
    ).then((_) {
      if (mounted) _loadProfile();
    });
  }

  // ---
  // ---スケジュール設定（直接変更可能）
  // ---
  Widget _buildStreakProgressCard() {
    if (_user == null) return const SizedBox.shrink();

    final streak = _user!.streak;
    final l10n = AppLocalizations.of(context)!;
    
    // 閾値とカラーの定義
    final thresholds = [0, 3, 7, 14, 30, 66, 100, 180, 270, 365];
    final colors = [
      const Color(0xFF5E4B43),
      const Color(0xFF8F5338),
      const Color(0xFF8091A0),
      const Color(0xFFC89C3C),
      const Color(0xFF327A8A),
      const Color(0xFF10825B),
      const Color(0xFF4A60AB),
      const Color(0xFF8D2D9E),
      const Color(0xFFB53030),
      const Color(0xFFE0A33B),
    ];

    int currentThreshold = 0;
    int nextThreshold = 365;
    double percent = 1.0;
    Color currentTierColor = colors.first;

    if (streak < 365) {
      int index = 0;
      for (int i = 0; i < thresholds.length - 1; i++) {
        if (streak >= thresholds[i] && streak < thresholds[i + 1]) {
          index = i;
          break;
        }
      }
      currentThreshold = thresholds[index];
      nextThreshold = thresholds[index + 1];
    } else {
      currentThreshold = 365;
      nextThreshold = 365;
    }

    // セグメント数と進捗パーセントの動的計算 (1日 = 1メモリ、Challengerは60固定)
    int segmentCount;
    if (streak < 365) {
      segmentCount = nextThreshold >= 12 ? nextThreshold : 12;
      percent = (streak / nextThreshold).clamp(0.0, 1.0);
      currentTierColor = colors[thresholds.indexOf(currentThreshold)];
    } else {
      segmentCount = 60;
      percent = 1.0;
      currentTierColor = colors.last;
    }

    final isDark = AppColors.isDark;
    final inactiveColor = isDark 
        ? Colors.white.withValues(alpha: 0.08) 
        : Colors.black.withValues(alpha: 0.06);

    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.bgSurface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark ? AppColors.border : AppColors.grey20,
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: isDark 
                  ? Colors.black.withValues(alpha: 0.3)
                  : Colors.black.withValues(alpha: 0.04),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // 左側: セグメント分割型円形メーター（高さ72px）
            SizedBox(
              width: 72,
              height: 72,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size(72, 72),
                    painter: SegmentedCircularProgressPainter(
                      percent: percent,
                      activeColor: currentTierColor,
                      inactiveColor: inactiveColor,
                      segmentCount: segmentCount,
                      strokeWidth: 8,
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$streak',
                        style: GoogleFonts.outfit(
                          color: currentTierColor,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          height: 1.0,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        l10n.profileScreenStreak.toUpperCase(),
                        style: GoogleFonts.outfit(
                          color: currentTierColor,
                          fontSize: 7,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // 右側: 月間カレンダー表示（タップで習慣プランナー起動）
            Expanded(
              child: StreakMonthCalendarWidget(
                recentPostDates: _user!.recentPostDates,
                activeColor: currentTierColor,
                taskSchedules: _user!.taskSchedules,
                onDateTap: (date) => _showHabitPlanner(initialDate: date),
                onTap: () => _showHabitPlanner(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileWeeklyReviewBanner(BuildContext context, WidgetRef ref) {
    return GestureDetector(
      onTap: () async {
        try {
          if (!context.mounted) return;

          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const WeeklyReviewScreen(),
            ),
          );
        } catch (e) {
          debugPrint('WeeklyReview Load Error (Profile): $e');
        }
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        decoration: BoxDecoration(
          color: AppColors.bgElevated,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: AppColors.accentGold,
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.isDark
                  ? Colors.transparent
                  : AppColors.accentGold.withValues(alpha: 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'WEEKLY REVIEW',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppColors.accentGold,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppLocalizations.of(context)!.weeklyReviewReplay,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 14,
                      color: AppColors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              color: AppColors.white.withValues(alpha: 0.3),
              size: 14,
            ),
          ],
        ),
      ),
    );
  }

  void _showReminderTimePicker({
    required BuildContext context,
    required String? currentReminderTime,
    required void Function(String) onTimeSelected,
  }) {
    DateTime initialDateTime = DateTime.now();
    if (currentReminderTime != null && currentReminderTime.contains(':')) {
      try {
        final parts = currentReminderTime.split(':');
        final hour = int.parse(parts[0]);
        final minute = int.parse(parts[1]);
        final now = DateTime.now();
        initialDateTime = DateTime(now.year, now.month, now.day, hour, minute);
      } catch (_) {
        final now = DateTime.now();
        initialDateTime = DateTime(now.year, now.month, now.day, 12, 0);
      }
    } else {
      final now = DateTime.now();
      initialDateTime = DateTime(now.year, now.month, now.day, 12, 0);
    }

    DateTime tempDateTime = initialDateTime;

    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.bgElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext context) {
        return Container(
          height: 300,
          padding: const EdgeInsets.only(top: 6.0),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        child: Text(
                          AppLocalizations.of(context)!.editProfilePickerCancel,
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Text(
                        AppLocalizations.of(context)!.taskReminderPickerTitle,
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      TextButton(
                        child: Text(
                          AppLocalizations.of(context)!.editProfilePickerDone,
                          style: TextStyle(
                            color: AppColors.accentGold,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: () {
                          final formattedHour = tempDateTime.hour.toString().padLeft(2, '0');
                          final formattedMinute = tempDateTime.minute.toString().padLeft(2, '0');
                          onTimeSelected('$formattedHour:$formattedMinute');
                          Navigator.of(context).pop();
                        },
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: CupertinoTheme(
                    data: CupertinoThemeData(
                      brightness: Brightness.dark,
                      textTheme: CupertinoTextThemeData(
                        dateTimePickerTextStyle: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 22,
                        ),
                      ),
                    ),
                    child: CupertinoDatePicker(
                      mode: CupertinoDatePickerMode.time,
                      initialDateTime: initialDateTime,
                      use24hFormat: MediaQuery.of(context).alwaysUse24HourFormat,
                      onDateTimeChanged: (DateTime newDateTime) {
                        tempDateTime = newDateTime;
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}


class SegmentedCircularProgressPainter extends CustomPainter {
  final double percent;
  final Color activeColor;
  final Color inactiveColor;
  final int segmentCount;
  final double strokeWidth;

  SegmentedCircularProgressPainter({
    required this.percent,
    required this.activeColor,
    required this.inactiveColor,
    required this.segmentCount,
    this.strokeWidth = 12.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;
    
    final activeSegmentCount = (percent * segmentCount).round();
    final segmentAngle = 360.0 / segmentCount;
    
    // 総セグメント数に応じてスリット（隙間）の角度を動的に計算 (合計で72度程度が隙間になるように)
    final gapDegree = 72.0 / segmentCount;
    final gapAngleRad = gapDegree * (3.141592653589793 / 180.0);
    final drawAngleRad = (segmentAngle - gapDegree) * (3.141592653589793 / 180.0);

    double startAngleRad = -3.141592653589793 / 2; // 12時の位置から開始

    for (int i = 0; i < segmentCount; i++) {
      final isActive = i < activeSegmentCount;
      
      final paint = Paint()
        ..color = isActive ? activeColor : inactiveColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt;

      if (isActive) {
        // 単色ネオン感を引き立てる発光シャドウ
        paint.imageFilter = ui.ImageFilter.blur(sigmaX: 0.25, sigmaY: 0.25);
      }

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngleRad + (gapAngleRad / 2),
        drawAngleRad,
        false,
        paint,
      );

      startAngleRad += segmentAngle * (3.141592653589793 / 180.0);
    }
  }

  @override
  bool shouldRepaint(covariant SegmentedCircularProgressPainter oldDelegate) {
    return oldDelegate.percent != percent ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.segmentCount != segmentCount;
  }
}

/// ストリークカード用当月カレンダー表示ウィジェット（超コンパクト版）
class StreakMonthCalendarWidget extends StatefulWidget {
  final List<String> recentPostDates;
  final Color activeColor;
  final Map<String, List<String>> taskSchedules;
  final ValueChanged<DateTime>? onDateTap;
  final VoidCallback? onTap;

  const StreakMonthCalendarWidget({
    super.key,
    required this.recentPostDates,
    required this.activeColor,
    this.taskSchedules = const {},
    this.onDateTap,
    this.onTap,
  });

  @override
  State<StreakMonthCalendarWidget> createState() => _StreakMonthCalendarWidgetState();
}

class _StreakMonthCalendarWidgetState extends State<StreakMonthCalendarWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final year = now.year;
    final month = now.month;
    final isDark = AppColors.isDark;
    final firstDayOfMonth = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final startWeekday = firstDayOfMonth.weekday % 7; // 日曜=0, 月曜=1, ..., 土曜=6

    // 曜日ヘッダー（言語設定に応じた多言語対応）
    final isJa = Localizations.localeOf(context).languageCode == 'ja';
    final weekdays = isJa
        ? const ['日', '月', '火', '水', '木', '金', '土']
        : const ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

    // 今月の達成日数カウント
    int achievedDaysThisMonth = 0;
    for (int d = 1; d <= daysInMonth; d++) {
      final dStr = '$year-${month.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
      if (widget.recentPostDates.contains(dStr)) {
        achievedDaysThisMonth++;
      }
    }

    // 当月のすべてのセル数 (1日までの空セル + 日付セル)
    final totalCells = startWeekday + daysInMonth;

    // 達成セルの文字色は緑色背景に対して常に純白 (Colors.white)
    const achievedTextColor = Colors.white;

    return GestureDetector(
      onTap: widget.onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 月名 ＆ 今月達成数ヘッダー（左寄せ配置 ＆ 右側に予定・プランナーボタン）
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text(
                    '$month月',
                    style: GoogleFonts.outfit(
                      color: isDark ? AppColors.textPrimary : AppColors.pureBlack,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: isDark
                          ? widget.activeColor.withValues(alpha: 0.25)
                          : widget.activeColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      '$achievedDaysThisMonth/$daysInMonth日達成',
                      style: GoogleFonts.outfit(
                        color: isDark ? const Color(0xFF34D399) : widget.activeColor,
                        fontSize: 7.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              // タップアフォーダンス（習慣プランナーを開くヒント）
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: isDark ? Colors.white12 : Colors.black12,
                    width: 0.5,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.edit_calendar_outlined,
                      size: 8.5,
                      color: isDark ? AppColors.accentGoldLight : AppColors.accentGold,
                    ),
                    const SizedBox(width: 2.5),
                    Text(
                      '予定',
                      style: GoogleFonts.notoSansJp(
                        fontSize: 7.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 1.5),
          // 曜日ヘッダー
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: weekdays.map((w) {
              return Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: GoogleFonts.outfit(
                      color: isDark ? Colors.white54 : Colors.black45,
                      fontSize: 6.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 1),
          // カレンダーグリッド (超コンパクトアスペクト比 1.85)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: totalCells,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 1.2,
              crossAxisSpacing: 1.2,
              childAspectRatio: 1.85,
            ),
            itemBuilder: (context, index) {
              if (index < startWeekday) {
                return const SizedBox.shrink();
              }
              final dayNumber = index - startWeekday + 1;
              final dateStr = '$year-${month.toString().padLeft(2, '0')}-${dayNumber.toString().padLeft(2, '0')}';
              final isAchieved = widget.recentPostDates.contains(dateStr);
              final hasSchedule = (widget.taskSchedules[dateStr]?.isNotEmpty ?? false);
              final isToday = dayNumber == now.day;

              // アニメーション用の分割制御 (1日〜31日順に順番に塗りつぶし)
              final animStart = ((dayNumber - 1) / daysInMonth) * 0.7;
              final animEnd = (animStart + 0.3).clamp(0.0, 1.0);
              final curvedAnimation = CurvedAnimation(
                parent: _controller,
                curve: Interval(animStart, animEnd, curve: Curves.easeOutBack),
              );

              // 未達成セルの背景色
              final unachievedBg = isDark
                  ? const Color(0xFF222224)
                  : Colors.black.withValues(alpha: 0.04);

              return GestureDetector(
                onTap: () {
                  final date = DateTime(year, month, dayNumber);
                  if (widget.onDateTap != null) {
                    widget.onDateTap!(date);
                  } else if (widget.onTap != null) {
                    widget.onTap!();
                  }
                },
                behavior: HitTestBehavior.opaque,
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) {
                    final scale = isAchieved ? (0.3 + 0.7 * curvedAnimation.value) : 1.0;
                    final opacity = isAchieved ? curvedAnimation.value.clamp(0.0, 1.0) : 1.0;

                    return Transform.scale(
                      scale: scale,
                      child: Opacity(
                        opacity: opacity,
                        child: Container(
                          decoration: BoxDecoration(
                            color: isAchieved
                                ? widget.activeColor
                                : isToday
                                    ? widget.activeColor.withValues(alpha: isDark ? 0.3 : 0.12)
                                    : unachievedBg,
                            borderRadius: BorderRadius.circular(2),
                            border: isToday && !isAchieved
                                ? Border.all(color: widget.activeColor, width: 0.8)
                                : null,
                          ),
                          alignment: Alignment.center,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Padding(
                                padding: EdgeInsets.only(
                                  bottom: (hasSchedule && !isAchieved) ? 2.0 : 0.0,
                                ),
                                child: Text(
                                  '$dayNumber',
                                  style: GoogleFonts.outfit(
                                    color: isAchieved
                                        ? achievedTextColor
                                        : isToday
                                            ? widget.activeColor
                                            : (dayNumber > now.day)
                                                ? (isDark ? const Color(0xFF555558) : Colors.black26)
                                                : (isDark ? Colors.white70 : Colors.black87),
                                    fontSize: 9.5,
                                    fontWeight: isAchieved || isToday ? FontWeight.w800 : FontWeight.w600,
                                  ),
                                ),
                              ),
                              // 習慣コミットメント（予定）が存在する場合は下部にゴールドドットを表示
                              if (hasSchedule && !isAchieved)
                                Positioned(
                                  bottom: 0.8,
                                  child: Container(
                                    width: 3.2,
                                    height: 3.2,
                                    decoration: BoxDecoration(
                                      color: AppColors.accentGold,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
