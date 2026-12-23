import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:v_effect/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../config/app_colors.dart';
import '../config/routes.dart';
import '../models/post.dart';
import '../models/app_task.dart';
import '../models/season.dart';
import '../widgets/shimmer_container.dart';
import '../widgets/streak_flame.dart';
import '../widgets/v_effect_header.dart';
import '../widgets/home/smart_glass_banner.dart';
import '../services/wearable_capture_service.dart';
import '../widgets/frictionless_page_scroll_physics.dart';
import 'camera_screen.dart';
import '../widgets/entropic_conversion_overlay.dart';
import '../widgets/post_success_dialog.dart';
import '../widgets/season_hint_modal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'main_shell.dart';
import '../providers/dev_blog_provider.dart';
import '../providers/service_providers.dart';
import '../providers/hero_tasks_provider.dart';
import 'hero_tasks/components/hero_task_item.dart';
import 'hero_tasks/components/task_card.dart';
import 'hero_task_share_preview_screen.dart';
import '../services/sound_service.dart';
import '../utils/page_controller_extension.dart';



class HeroTasksScreen extends ConsumerStatefulWidget {
  final ValueChanged<bool>? onLoadingChanged;

  const HeroTasksScreen({super.key, this.onLoadingChanged});

  @override
  ConsumerState<HeroTasksScreen> createState() => _HeroTasksScreenState();
}

class _HeroTasksScreenState extends ConsumerState<HeroTasksScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  int _streak = 0;
  int _streakProtections = 0;
  bool _loading = true;
  List<HeroTaskItem> _taskItems = [];
  late final SoundService _soundService; // BGM制御用サービス（アンマウント時のクラッシュ防止のため保持）
  DateTime? _lastPausedTime; // バックグラウンド移行時の時刻（アプリ復帰時の経過時間判定用）

  // ── Card Expansion ──
  int? _expandedIndex; // 長押しで拡大中のカードインデックス
  int _expandedPostPage = 0; // 拡大中カードの現在選択中の投稿写真ページ番号
  final Map<String, String?> _userPhotos = {};
  final Map<String, String> _userNames = {};
  String? _myPhotoUrl;
  String _myUsername = 'V';
  String? _myBadgeUrl;
  String? _myBadgeAnimation;


  // ── Sublimation ──
  late final AnimationController _sublimationController;
  late final Animation<double> _sublimation;
  late final Animation<double> _sublimationFlash;
  late final Animation<double> _sublimationTextOpacity;
  late final Animation<double> _sublimationTextScale;
  late final Animation<double> _sublimationAura;
  late final Animation<double> _sublimationBgDim;
  int? _heroIndex; // 選ばれたHero Taskのインデックス
  bool _isSublimating = false;

  // ── Card Swiping ──
  late final PageController _pageController;
  late final ValueNotifier<double> _scrollPositionNotifier;

  // ── Swipe Guide Tutorial ──
  // 初回スワイプチュートリアルの表示状態を管理するフラグ
  bool _showSwipeGuide = false;
  // チュートリアル矢印の揺れ（バウンスアニメーション）を制御するコントローラー
  late final AnimationController _swipeGuideController;
  // チュートリアル矢印の移動量を表すアニメーション
  late final Animation<double> _swipeGuideTranslation;

  // 今日の予約タスクへの初期フォーカスを一度だけ行うためのフラグ
  bool _hasInitiallyFocused = false;

  /// 今日の予約タスク（未達成）が存在する場合、初期表示カードとして優先フォーカス
  void _focusCommittedCardIfNeeded() {
    if (_hasInitiallyFocused || _taskItems.isEmpty) return;
    final targetIndex = _taskItems.indexWhere((item) => item.isCommittedToday && !item.isCompleted);
    if (targetIndex != -1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_hasInitiallyFocused && _pageController.hasClients) {
          final len = _taskItems.length;
          final currentPos = _scrollPositionNotifier.value.round();
          final currentFocused = (currentPos % len + len) % len;
          final diff = targetIndex - currentFocused;
          final targetPage = currentPos + diff;
          _hasInitiallyFocused = true;
          _pageController.jumpToPage(targetPage);
          _scrollPositionNotifier.value = targetPage.toDouble();
        }
      });
    }
  }

  int get _focusedIndex {
    if (_taskItems.isEmpty) return 0;
    final len = _taskItems.length;
    final pos = _scrollPositionNotifier.value.round();
    return (pos % len + len) % len;
  }

  @override
  void initState() {
    super.initState();
    _soundService = ref.read(soundServiceProvider);
    WidgetsBinding.instance.addObserver(this);
    MainShell.activeTabIndex.addListener(_onTabChanged);
    final initialPage = 10000;
    _scrollPositionNotifier = ValueNotifier<double>(initialPage.toDouble());
    _pageController = PageController(initialPage: initialPage)
      ..addListener(() {
        if (mounted && _pageController.hasClients) {
          if (_expandedIndex != null) return; // カード拡大中は外側のスクロールリスナーを無効化
          final page = _pageController.safePage;
          if (page != null && !page.isNaN) {
            _scrollPositionNotifier.value = page;
            // ユーザーがスワイプ（画面移動）を開始したら、ガイドを非表示にする
            if (_showSwipeGuide) {
              _dismissSwipeGuide();
            }
          }
        }
      });

    _sublimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );
    _sublimation = CurvedAnimation(
      parent: _sublimationController,
      curve: Curves.easeInOutCubic,
    );
    
    _sublimationFlash = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 15),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 85),
    ]).animate(CurvedAnimation(
      parent: _sublimationController,
      curve: const Interval(0.2, 0.45, curve: Curves.easeOut),
    ));

    _sublimationTextOpacity = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 20),
      TweenSequenceItem(tween: ConstantTween(1.0), weight: 60),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 20),
    ]).animate(CurvedAnimation(
      parent: _sublimationController,
      curve: const Interval(0.4, 0.95),
    ));

    _sublimationTextScale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.5, end: 1.1).chain(CurveTween(curve: Curves.easeOutBack)), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 1.1, end: 1.0).chain(CurveTween(curve: Curves.easeInOut)), weight: 70),
    ]).animate(CurvedAnimation(
      parent: _sublimationController,
      curve: const Interval(0.4, 0.7),
    ));

    _sublimationAura = CurvedAnimation(
      parent: _sublimationController,
      curve: const Interval(0.25, 1.0, curve: Curves.easeOut),
    );

    _sublimationBgDim = Tween<double>(begin: 0.0, end: 0.95).animate(
      CurvedAnimation(
        parent: _sublimationController,
        curve: const Interval(0.0, 0.35, curve: Curves.easeOut),
      ),
    );

    // ── Swipe Guide Tutorial ──
    // スワイプガイド用のアニメーションコントローラーを初期化
    _swipeGuideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    // 左右に揺れる動き（0.0 から 8.0 の位置への往復）を設定
    _swipeGuideTranslation = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 0.0, end: 8.0).chain(CurveTween(curve: Curves.easeOut)),
        weight: 50,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 8.0, end: 0.0).chain(CurveTween(curve: Curves.easeIn)),
        weight: 50,
      ),
    ]).animate(_swipeGuideController);

    // チュートリアルの表示状態を判定して初期化
    _initSwipeGuide();
  }

  @override
  void dispose() {
    MainShell.activeTabIndex.removeListener(_onTabChanged);
    WidgetsBinding.instance.removeObserver(this);
    _soundService.stopBgm();
    _pageController.dispose();
    _sublimationController.dispose();
    _swipeGuideController.dispose();
    super.dispose();
  }

  /// 初回スワイプチュートリアルの表示状態を判定して初期化します。
  /// (SharedPreferences からフラグを読み込み、表示が必要な場合はアニメーションを開始します)
  Future<void> _initSwipeGuide() async {
    final prefs = await SharedPreferences.getInstance();
    // すでにチュートリアルが表示されたかどうかを確認します
    final hasShown = prefs.getBool('v_quest_swipe_tutorial_shown') ?? false;
    if (!hasShown && mounted) {
      setState(() {
        _showSwipeGuide = true;
      });
      // バウンスアニメーションをリピート開始（リバースありで往復させます）
      _swipeGuideController.repeat(reverse: true);
    }
  }

  /// スワイプ操作を検知した際に、ガイドを非表示にし、表示済みフラグを保存します。
  Future<void> _dismissSwipeGuide() async {
    if (!mounted) return;
    setState(() {
      _showSwipeGuide = false;
    });
    _swipeGuideController.stop();
    final prefs = await SharedPreferences.getInstance();
    // 次回以降表示されないようにフラグを保存します
    await prefs.setBool('v_quest_swipe_tutorial_shown', true);
  }





  void _onTabChanged() {
    if (!mounted) return;
    if (MainShell.activeTabIndex.value == MainShell.tabHeroTasks && _expandedIndex != null) {
      // 炎タブに戻ってきた時、拡大中なら音楽を再開する
      final currentFocused = _focusedIndex;
      if (_taskItems.isNotEmpty && currentFocused >= 0 && currentFocused < _taskItems.length) {
        final focusedTask = _taskItems[currentFocused];
        if (focusedTask.isCompleted && focusedTask.completedPosts.isNotEmpty) {
          final sortedPosts = List<Post>.from(focusedTask.completedPosts)
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          final targetPost = sortedPosts.first;
          if (targetPost.bgmUrl != null) {
            _soundService.playBgm(targetPost.bgmUrl!);
          }
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _soundService.stopBgm();
      _lastPausedTime ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      // アプリ復帰時に Metaグラスの新着未投稿写真をサイレント検知
      ref.read(detectedWearablePhotoProvider.notifier).refresh();
      // 復帰時に自動で鳴らさない
      if (_lastPausedTime != null) {
        final elapsed = DateTime.now().difference(_lastPausedTime!);
        _lastPausedTime = null; // リセット
        if (elapsed.inSeconds >= 30) {
          // 30秒以上のバックグラウンド経過があった場合はデータを最新化（再ロード）する
          ref.invalidate(heroTasksDataProvider);
        }
      }
    }
  }

  Future<void> _deleteHeroPost(String postId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: AppColors.bgElevated,
            title: Text(AppLocalizations.of(context)!.heroTasksDeletePostTitle, style: TextStyle(color: AppColors.white)),
            content: Text(AppLocalizations.of(context)!.heroTasksDeletePostDesc),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(AppLocalizations.of(context)!.heroTasksDeletePostCancel),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  AppLocalizations.of(context)!.heroTasksDeletePostButton,
                  style: TextStyle(color: AppColors.error),
                ),
              ),
            ],
          ),
    );

    if (confirmed == true) {
      setState(() => _loading = true);
      try {
        await ref.read(postServiceProvider).deletePost(postId);
        if (mounted) {
          setState(() {
            if (_expandedIndex != null) {
              _expandedIndex = null; // 拡大状態をリセット
              _expandedPostPage = 0;
              _soundService.stopBgm(); // スワイプ時に音楽を止める
            }
          });
        }
        ref.invalidate(heroTasksDataProvider);
      } catch (e) {
        debugPrint('Delete post error: $e');
        if (mounted) setState(() => _loading = false);
      }
    }
  }

  Future<void> _togglePostPublicStatus(Post post) async {
    final bool currentStatus = post.isPublic;
    final String title = currentStatus
        ? AppLocalizations.of(context)!.heroTasksUnpublishConfirmTitle
        : AppLocalizations.of(context)!.heroTasksPublishConfirmTitle;
    final String desc = currentStatus
        ? AppLocalizations.of(context)!.heroTasksUnpublishConfirmDesc
        : AppLocalizations.of(context)!.heroTasksPublishConfirmDesc;
    final String buttonText = currentStatus
        ? AppLocalizations.of(context)!.heroTasksUnpublishButton
        : AppLocalizations.of(context)!.heroTasksPublishButton;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bgElevated,
        title: Text(title, style: TextStyle(color: AppColors.white)),
        content: Text(desc),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppLocalizations.of(context)!.editProfilePickerCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              buttonText,
              style: TextStyle(
                color: currentStatus ? AppColors.white : AppColors.accentGold,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _loading = true);
      try {
        await ref.read(postServiceProvider).updatePostPublicStatus(post.id, !currentStatus);
        ref.invalidate(heroTasksDataProvider);
      } catch (e) {
        debugPrint('Toggle post public status error: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error: ${e.toString()}'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _loading = false);
        }
      }
    }
  }

  void _showSeasonHint(HeroTaskItem item) {
    final fallbackSeason = item.season ?? Season.createFallback(
      item.name,
      seasonId: item.seasonId,
    );
    
    SeasonHintModal.show(
      context,
      AppTask(
        title: item.name,
        trigger: item.trigger,

        isSeason: item.isSeason,
        seasonId: item.seasonId,
      ),
      fallbackSeason,
      (newTrigger) async {
        final uid = ref.read(userServiceProvider).currentUid;
        if (uid == null) return;
        final snap = await FirebaseFirestore.instance.collection('users').doc(uid).get();
        if (!snap.exists) return;
        final tasks = (snap.data()?['tasks'] as List? ?? [])
            .map((e) => AppTask.fromFirestore(e))
            .toList();
        final updatedTasks = tasks.map((t) {
          if (t.title == item.name) {
            return t.copyWith(
              trigger: newTrigger.isEmpty ? null : newTrigger,
              clearTrigger: newTrigger.isEmpty,

            );
          }
          return t;
        }).toList();
        await ref.read(userServiceProvider).updateProfile(tasks: updatedTasks);
      },
    );
  }

  void _handleCardTap(
    int actualIndex,
    int rawIndex,
    TapUpDetails details,
    double finalCardWidth,
    double maxCardHeight,
  ) {
    if (_expandedIndex != null) {
      setState(() {
        _expandedIndex = null;
        _expandedPostPage = 0;
      });
      _soundService.stopBgm();
      return;
    }
    // カードが中央にない場合はスナップして終了
    if (actualIndex != _focusedIndex) {
      _pageController.animateToPage(
        rawIndex,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    final item = _taskItems[actualIndex];
    if (item.isCompleted) {
      // カードの真ん中付近（追いVボタン）か判定
      final cardCenter = Offset(finalCardWidth / 2, maxCardHeight / 2);
      final tapPos = details.localPosition;
      final dist = (tapPos - cardCenter).distance;
      if (dist < 60) {
        // 半径60以内なら追加撮影へ
        _selectHeroTask(actualIndex);
      } else {
        // それ以外は拡大
        HapticFeedback.mediumImpact();
        setState(() {
          _expandedIndex = actualIndex;
          _expandedPostPage = 0;
        });
        if (item.latestPost?.bgmUrl != null) {
          _soundService.playBgm(item.latestPost!.bgmUrl!);
        }
      }
    } else {
      // 未完了ならカメラへ
      _selectHeroTask(actualIndex);
    }
  }

  Future<void> _selectHeroTask(int index) async {
    HapticFeedback.lightImpact();

    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => CameraScreen(heroTaskName: _taskItems[index].name),
      ),
    );

    if (result != null && result['posted'] == true && mounted) {
      final String? localImagePath = result['imagePath'] as String?;
      final int newStreak = result['newStreak'] as int;
      final bool isRecordUpdating = result['isRecordUpdating'] as bool;

      // 1. 一時的に「完了」状態にしてUI上の反映漏れを防ぐ
      final originalItem = _taskItems[index];
      final newTempPosts = List<Post>.from(originalItem.completedPosts)
        ..add(Post(
          id: 'temp',
          userId: 'temp',
          imageUrl: null, // まだURLはないが、後続の演出でlocalImagePathを使う
          taskName: originalItem.name,
          reactionCount: 0,
          emojiReactedUserIds: const [],
          createdAt: DateTime.now(),
          expiresAt: DateTime.now().add(const Duration(hours: 24)),
        ));

        _taskItems[index] = HeroTaskItem(
          name: originalItem.name,
          trigger: originalItem.trigger,

          completedPosts: newTempPosts,
          isOneTime: originalItem.isOneTime,
        );

      setState(() {
        _heroIndex = index;
        _isSublimating = true;
      });

      // 2. 再誕の V-Entropic 演出を実行
      await EntropicConversionOverlay.show(
        context,
        finishedImagePath: localImagePath,
        taskName: originalItem.name,
      );

      if (mounted) {
        setState(() {
          _isSublimating = false;
        });
      }

      // 3. 演出完了後に結果ダイアログを表示
      if (mounted) {
        await PostSuccessDialog.show(
          context,
          streakDays: newStreak,
          isRecordUpdating: isRecordUpdating,
        );
        
        // ダイアログ（7秒間の演出）が完了した直後に、必要に応じてレビューをリクエスト
        await ref.read(appReviewServiceProvider).requestReviewIfNeeded(newStreak);
        
        // 4. 最後にデータを最新化して、NetworkImageなどへの切り替えを完了させる
        ref.invalidate(heroTasksDataProvider);
      }
    }
  }





  Color _getTierColor(int streak) {
    if (streak >= 365) return const Color(0xFFE0A33B); // Challenger (Gold/Blue)
    if (streak >= 270) return const Color(0xFFB53030); // Grandmaster (Red)
    if (streak >= 180) return const Color(0xFF8D2D9E); // Master (Purple)
    if (streak >= 100) return const Color(0xFF4A60AB); // Diamond (Vivid Blue)
    if (streak >= 66) return const Color(0xFF10825B);  // Emerald (Green)
    if (streak >= 30) return const Color(0xFF327A8A);  // Platinum (Teal)
    if (streak >= 14) return const Color(0xFFC89C3C);  // Gold (Gold)
    if (streak >= 7) return const Color(0xFF8091A0);   // Silver (Blue-Gray)
    if (streak >= 3) return const Color(0xFF8F5338);   // Bronze (Copper)
    return const Color(0xFF5E4B43);                    // Iron (Dark Brown-Gray)
  }

  Widget _buildSkeleton() {
    return Scaffold(
      backgroundColor: AppColors.black,
      body: SafeArea(
        child: Column(
          children: [
            _buildTitleBar(),
            const SizedBox(
              height: 76,
              child: Center(
                child: ShimmerContainer(
                  width: 140,
                  height: 36,
                  borderRadius: 18,
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final cardWidth = constraints.maxWidth * 0.85;
                    final cardHeight = cardWidth * (16 / 9);
                    final maxCardHeight = (constraints.maxHeight - 40).clamp(
                      0.0,
                      cardHeight,
                    );
                    return ShimmerContainer(
                      width: cardWidth,
                      height: maxCardHeight,
                      borderRadius: 24,
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final asyncData = ref.watch(heroTasksDataProvider);

    // キャッシュデータがすでに存在し、かつローカルがまだ未初期化（_taskItemsが空でかつ初回ロード待ち）の場合、即座にローカルに同期（ゼロディレイ表示）
    if (_loading && asyncData.hasValue) {
      final data = asyncData.value!;
      _streak = data.streak;
      _streakProtections = data.streakProtections;
      _taskItems = List.from(data.taskItems);
      _userPhotos.addAll(data.userPhotos);
      _userNames.addAll(data.userNames);
      _myPhotoUrl = data.myPhotoUrl;
      _myUsername = data.myUsername;
      _myBadgeUrl = data.myBadgeUrl;
      _myBadgeAnimation = data.myBadgeAnimation;
      _loading = false;
      _focusCommittedCardIfNeeded();
      
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onLoadingChanged?.call(false);
      });
    }

    // データ更新時にローカルステートへ同期するリスナー
    ref.listen<AsyncValue<HeroTasksData>>(heroTasksDataProvider, (previous, next) {
      next.when(
        data: (data) {
          if (mounted) {
            setState(() {
              _streak = data.streak;
              _streakProtections = data.streakProtections;
              _taskItems = List.from(data.taskItems);
              _userPhotos.clear();
              _userPhotos.addAll(data.userPhotos);
              _userNames.clear();
              _userNames.addAll(data.userNames);
              _myPhotoUrl = data.myPhotoUrl;
              _myUsername = data.myUsername;
              _myBadgeUrl = data.myBadgeUrl;
              _myBadgeAnimation = data.myBadgeAnimation;
              _loading = false;
            });
            _focusCommittedCardIfNeeded();
            widget.onLoadingChanged?.call(false);
          }
        },
        error: (err, stack) {
          if (mounted) {
            setState(() => _loading = false);
            widget.onLoadingChanged?.call(false);
          }
        },
        loading: () {
          // キャッシュがない最初期のみシマーを出す
          if (_taskItems.isEmpty) {
            if (mounted) setState(() => _loading = true);
          }
        },
      );
    });

    if (_taskItems.isEmpty && _loading) return _buildSkeleton();

    return VisibilityDetector(
      key: const Key('hero_tasks_screen_visibility'),
      onVisibilityChanged: (info) {
        if (info.visibleFraction < 0.1) {
          _soundService.stopBgm();
        }
      },
      child: Scaffold(
      backgroundColor: AppColors.black,
      body: Stack(
        children: [
          if (_isSublimating) _buildSublimationBackgroundDim(),
          if (_isSublimating) _buildSublimationAura(),
          SafeArea(
            child: Column(
              children: [
                _buildTitleBar(),
                const SmartGlassBanner(),
                SizedBox(
                  height: 76, // 固定高さで全画面統一
                  child: Center(
                    child: _streak > 0
                        ? _buildStreakRow()
                        : const SizedBox.shrink(),
                  ),
                ),
                Expanded(
                  child: _buildCardStack(),
                ),
              ],
            ),
          ),
          if (_isSublimating)
            IgnorePointer(child: _buildSublimationFlash()),
          if (_isSublimating)
            IgnorePointer(child: _buildVictoryOverlay()),
        ],
      ),
    ));
  }



  Widget _buildSublimationBackgroundDim() {
    return AnimatedBuilder(
      animation: _sublimationBgDim,
      builder: (context, _) {
        return Positioned.fill(
          child: Container(
            color: AppColors.black.withValues(alpha: _sublimationBgDim.value * 0.7),
          ),
        );
      },
    );
  }

  Widget _buildSublimationAura() {
    return AnimatedBuilder(
      animation: _sublimationAura,
      builder: (context, _) {
        final t = _sublimationAura.value;
        final size = 200.0 + t * 400.0;
        final opacity = (1.0 - t).clamp(0.0, 1.0) * 0.4;
        final tierColor = _getTierColor(_streak);

        return Center(
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: tierColor.withValues(alpha: opacity),
                  blurRadius: 100,
                  spreadRadius: 20,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSublimationFlash() {
    return AnimatedBuilder(
      animation: _sublimationFlash,
      builder: (context, _) {
        final opacity = _sublimationFlash.value;
        if (opacity <= 0) return const SizedBox.shrink();
        return Positioned.fill(
          child: IgnorePointer(
            child: Container(
              color: AppColors.white.withValues(alpha: opacity),
            ),
          ),
        );
      },
    );
  }

  Widget _buildVictoryOverlay() {
    return AnimatedBuilder(
      animation: _sublimationController,
      builder: (context, _) {
        final opacity = _sublimationTextOpacity.value;
        final scale = _sublimationTextScale.value;
        if (opacity <= 0) return const SizedBox.shrink();

        return Center(
          child: Transform.scale(
            scale: scale,
            child: Opacity(
              opacity: opacity,
              child: Text(
                'VICTORY',
                style: GoogleFonts.outfit(
                  fontSize: 48,
                  fontWeight: FontWeight.w900,
                  color: _getTierColor(_streak),
                  letterSpacing: 12.0,
                  shadows: [
                    Shadow(
                      color: _getTierColor(_streak).withValues(alpha: 0.5),
                      blurRadius: 20,
                    ),
                    Shadow(
                      color: AppColors.white,
                      blurRadius: 4,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTitleBar() => VEffectHeader(
        leading: Consumer(
          builder: (context, ref, _) {
            final hasUnreadBlog = ref.watch(hasUnreadBlogProvider);
            return Stack(
              alignment: Alignment.center,
              children: [
                IconButton(
                  // 左上のブックマーク（本）アイコン。ベルマークの色と統一するために白（AppColors.white）に設定
                  icon: Icon(Icons.menu_book_rounded, color: AppColors.white, size: 22),
                  onPressed: () {
                    _soundService.stopBgm();
                    Navigator.pushNamed(context, AppRoutes.vPractice);
                  },
                ),
                if (hasUnreadBlog)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: AppColors.error,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        trailing: const NotificationBellIcon(),
        hideLogo: _isSublimating,
      );

  Widget _buildStreakRow() {
    return ValueListenableBuilder<double>(
      valueListenable: _scrollPositionNotifier,
      builder: (context, _, __) {
        final focusedTask =
            _taskItems.isNotEmpty ? _taskItems[_focusedIndex] : null;
        final isCompleted = focusedTask?.isCompleted ?? false;
        final tierColor = _getTierColor(_streak);

        final sortedPosts = (focusedTask != null)
            ? (List<Post>.from(focusedTask.completedPosts)
              ..sort((a, b) => b.createdAt.compareTo(a.createdAt)))
            : <Post>[];

        final displayedPost = (_expandedIndex == _focusedIndex && sortedPosts.isNotEmpty)
            ? sortedPosts[_expandedPostPage.clamp(0, sortedPosts.length - 1)]
            : (sortedPosts.isNotEmpty ? sortedPosts.first : null);

        final currentUid = ref.watch(userServiceProvider).currentUid;
        final isMyPost = displayedPost?.userId == currentUid;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            height: 32,
            width: double.infinity,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Tooltip(
                  richMessage: TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Icon(
                          Icons.shield_rounded,
                          size: 14,
                          color: tierColor.withValues(alpha: 0.9),
                        ),
                      ),
                      TextSpan(
                        text: ' ストリークが途切れるのを1回防ぎます',
                        style: GoogleFonts.notoSansJp(
                          color: AppColors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  triggerMode: TooltipTriggerMode.tap,
                  preferBelow: true,
                  verticalOffset: 24,
                  decoration: BoxDecoration(
                    color: AppColors.black.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: tierColor.withValues(alpha: 0.5)),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.black.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: tierColor.withValues(alpha: 0.4),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: tierColor.withValues(alpha: 0.15),
                          blurRadius: 12,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StreakFlame(size: 16, color: tierColor),
                        const SizedBox(width: 6),
                        Text(
                          '$_streak Day Streak',
                          style: GoogleFonts.outfit(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: tierColor,
                            letterSpacing: 0.5,
                          ),
                        ),
                        if (_streakProtections > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            width: 4,
                            height: 4,
                            decoration: BoxDecoration(
                              color: AppColors.grey50,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.shield_rounded,
                            size: 14,
                            color: tierColor.withValues(alpha: 0.9),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (isCompleted && _expandedIndex == _focusedIndex && isMyPost && displayedPost != null) ...[
                  // 推薦ユーザー制限をなくし、全員が全体公開の切り替えを行えるように公開・非公開ボタンを表示します。
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: IconButton(
                          onPressed: () => _togglePostPublicStatus(displayedPost),
                          icon: Icon(
                            Icons.public,
                            color: displayedPost.isPublic
                                ? AppColors.accentGold
                                : AppColors.white,
                            size: 18,
                          ),
                          padding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 32,
                          height: 32,
                          child: IconButton(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => HeroTaskSharePreviewScreen(
                                    imageUrl: displayedPost.imageUrl,
                                    currentStreak: _streak,
                                  ),
                                ),
                              );
                            },
                            icon: Icon(
                              Icons.ios_share,
                              color: AppColors.white,
                              size: 18,
                            ),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 32,
                          height: 32,
                          child: IconButton(
                            onPressed: () => _deleteHeroPost(displayedPost.id),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: AppColors.error,
                              size: 18,
                            ),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCardStack() {
    if (_taskItems.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.layers_outlined,
              size: 48,
              color: AppColors.grey20,
            ),
            const SizedBox(height: 16),
            Text(
              AppLocalizations.of(context)!.heroTasksNoTasks,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.grey50,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              AppLocalizations.of(context)!.heroTasksNoTasksDesc,
              style: TextStyle(fontSize: 12, color: AppColors.grey30),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = constraints.maxWidth * 0.85;
        final cardHeight = cardWidth * (16 / 9);
        final maxCardHeight = (constraints.maxHeight - 40).clamp(
          0.0,
          cardHeight,
        );
        final finalCardWidth = maxCardHeight * (9 / 16);

        return ValueListenableBuilder<double>(
          valueListenable: _scrollPositionNotifier,
          builder: (context, scrollPos, _) {
            final sortedIndices = _sortedCardIndices(scrollPos);
            // 描画負荷軽減：手前にある一定数（最大5枚）のカードのみ描画
            // ※sortedIndicesは奥から順に並んでいる（Stack用）
            final visibleIndices =
                sortedIndices.length > 5
                    ? sortedIndices.sublist(sortedIndices.length - 5)
                    : sortedIndices;

            return Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                for (final i in visibleIndices)
                  _buildStackedCard(
                    index: i,
                    total: _taskItems.length,
                    cardWidth: finalCardWidth,
                    cardHeight: maxCardHeight,
                    scrollPos: scrollPos,
                  ),

                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: _isSublimating,
                    child: PageView.builder(
                      controller: _pageController,
                      physics: _expandedIndex != null
                          ? const NeverScrollableScrollPhysics()
                          : const FrictionlessPageScrollPhysics(),
                      itemBuilder: (context, rawIndex) {
                        if (_taskItems.isEmpty) return const SizedBox.shrink();
                        final actualIndex = rawIndex % _taskItems.length;
                        final item = _taskItems[actualIndex];

                        return Center(
                          child: SizedBox(
                            width: finalCardWidth,
                            height: maxCardHeight,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                // 全体検知（タップで拡大・タスク選択 / 拡大時は写真スワイプ）
                                if (actualIndex == _expandedIndex && item.completedPosts.length > 1)
                                  PageView.builder(
                                    itemCount: item.completedPosts.length,
                                    onPageChanged: (pageIdx) {
                                      setState(() {
                                        _expandedPostPage = pageIdx;
                                      });
                                    },
                                    itemBuilder: (context, postIdx) {
                                      return GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTapUp: (details) => _handleCardTap(
                                          actualIndex,
                                          rawIndex,
                                          details,
                                          finalCardWidth,
                                          maxCardHeight,
                                        ),
                                        child: const SizedBox.expand(),
                                      );
                                    },
                                  )
                                else
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTapUp: (details) => _handleCardTap(
                                      actualIndex,
                                      rawIndex,
                                      details,
                                      finalCardWidth,
                                      maxCardHeight,
                                    ),
                                    child: const SizedBox.expand(),
                                  ),

                                // [New] ヒントボタン（SEASONタスクの場合のみ、右上に配置）
                                // 手前のフォーカスされたカード、または拡大されている時に表示する
                                if (item.isSeason && 
                                    (actualIndex == _focusedIndex || actualIndex == _expandedIndex) &&
                                    !_isSublimating)
                                  ValueListenableBuilder<double>(
                                    valueListenable: _scrollPositionNotifier,
                                    builder: (context, scrollPos, _) {
                                      final isExpanded = actualIndex == _expandedIndex;
                                      
                                      // 拡大中でない場合、スワイプ中はズレを防ぐため＆スワイプの邪魔をしないために非表示にする
                                      if (!isExpanded) {
                                        final diff = (scrollPos - actualIndex).abs();
                                        if (diff > 0.05) return const SizedBox.shrink();
                                      }

                                      // カードは通常0.9倍、拡大時は1.0倍でスケールされる
                                      final scale = isExpanded ? 1.0 : 0.9;
                                      final postCount = item.completedPosts.length;
                                      final rightOffset = (item.isCompleted && postCount > 1) ? 72.0 : 16.0;

                                      return Transform.scale(
                                        scale: scale,
                                        child: Stack(
                                          clipBehavior: Clip.none,
                                          children: [
                                            Positioned(
                                              top: 16,
                                              right: rightOffset,
                                              child: IconButton(
                                                icon: Icon(Icons.lightbulb_outline, color: AppColors.accentGold, size: 28),
                                                onPressed: () {
                                                  _showSeasonHint(item);
                                                },
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),

                // ── Swipe Guide Tutorial UI ──
                // 初めてのユーザー向けに左右のスワイプガイド矢印を表示（揺れるアニメーション付き）
                if (_showSwipeGuide && _taskItems.length > 1)
                  IgnorePointer(
                    child: SizedBox(
                      width: finalCardWidth + 64, // カードの左右端の少し外側（32pxずつ）にガイドを配置
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // 左側のゴールド矢印（◀）をバウンス（往復）移動させます
                          AnimatedBuilder(
                            animation: _swipeGuideTranslation,
                            builder: (context, child) {
                              return Transform.translate(
                                offset: Offset(-_swipeGuideTranslation.value, 0),
                                child: child,
                              );
                            },
                            child: Icon(
                              Icons.chevron_left_rounded,
                              color: AppColors.accentGold.withValues(alpha: 0.7),
                              size: 40,
                            ),
                          ),
                          // 右側のゴールド矢印（▶）をバウンス（往復）移動させます
                          AnimatedBuilder(
                            animation: _swipeGuideTranslation,
                            builder: (context, child) {
                              return Transform.translate(
                                offset: Offset(_swipeGuideTranslation.value, 0),
                                child: child,
                              );
                            },
                            child: Icon(
                              Icons.chevron_right_rounded,
                              color: AppColors.accentGold.withValues(alpha: 0.7),
                              size: 40,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  List<int> _sortedCardIndices(double scrollPos) {
    final indices = List.generate(_taskItems.length, (i) => i);
    indices.sort((a, b) {
      if (a == _expandedIndex) return 1;
      if (b == _expandedIndex) return -1;

      if (_taskItems.isEmpty) return 0;
      final halfLength = _taskItems.length / 2.0;

      double distA = (a - scrollPos) % _taskItems.length;
      if (distA > halfLength) distA -= _taskItems.length;
      if (distA < -halfLength) distA += _taskItems.length;
      final depthA = distA.abs();

      double distB = (b - scrollPos) % _taskItems.length;
      if (distB > halfLength) distB -= _taskItems.length;
      if (distB < -halfLength) distB += _taskItems.length;
      final depthB = distB.abs();

      return depthB.compareTo(depthA);
    });
    return indices;
  }

  Widget _buildStackedCard({
    required int index,
    required int total,
    required double cardWidth,
    required double cardHeight,
    required double scrollPos,
  }) {
    final halfLength = _taskItems.length / 2.0;

    double fanPosition = (index - scrollPos) % _taskItems.length;
    if (fanPosition > halfLength) fanPosition -= _taskItems.length;
    if (fanPosition < -halfLength) fanPosition += _taskItems.length;

    final double smoothDepth = fanPosition.abs();
    const fanSpreadDeg = 6.0;
    final fanAngleDeg = fanPosition * fanSpreadDeg;
    final fanAngleRad = fanAngleDeg * 3.14159265 / 180.0;

    final item = _taskItems[index];
    final isExpanded = index == _expandedIndex;

    // 通常時は0.9倍、拡大時はホームと同じ1.0倍
    final baseScale = isExpanded ? 1.0 : 0.9;
    final scale = isExpanded
        ? 1.0
        : (baseScale - smoothDepth * 0.04).clamp(0.4, baseScale);
    final dimAlpha = isExpanded ? 0.0 : (smoothDepth * 0.15).clamp(0.0, 0.85);

    return AnimatedBuilder(
      animation: _sublimation,
      builder: (context, child) {
        double currentOpacity = (_isSublimating && index == _heroIndex) ? 0.0 : 1.0;
        double currentScale = scale;
        double currentAngle = isExpanded ? 0.0 : fanAngleRad;
        double currentSublimateY = 0;

        if (currentOpacity <= 0) return const SizedBox.shrink();

        return Transform.translate(
          offset: Offset(0, currentSublimateY),
          child: Transform(
            alignment: Alignment.center,
            transform:
                Matrix4.identity()
                  ..rotateZ(currentAngle)
                  ..scale(currentScale, currentScale, currentScale),
            child: Opacity(opacity: currentOpacity, child: child),
          ),
        );
      },
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          RepaintBoundary(
            child: SizedBox(
              width: cardWidth,
              height: cardHeight,
              child: TaskCard(
                item: item,
                index: index + 1,
                total: total,
                depth: smoothDepth.round(),
                showCamera: !_isSublimating && index == _focusedIndex,
                tierColor: _getTierColor(_streak),
                isExpanded: isExpanded,
                activePostIndex: (index == _expandedIndex) ? _expandedPostPage : 0,
                userPhotos: _userPhotos,
                onDelete: item.latestPost != null
                    ? () => _deleteHeroPost(item.latestPost!.id)
                    : null,
                myPhotoUrl: _myPhotoUrl,
                myUsername: _myUsername,
                myBadgeUrl: _myBadgeUrl,
                myBadgeAnimation: _myBadgeAnimation,
              ),
            ),
          ),
          if (dimAlpha > 0 && !isExpanded)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.black.withValues(alpha: dimAlpha),
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
              ),
            ),
          if (index == _focusedIndex && 
              item.name == 'Welcome to V EFFECT' && 
              !item.isCompleted &&
              !_isSublimating)
            Positioned(
              top: -80,
              child: IgnorePointer(
                child: Container(
                  width: cardWidth * 0.95,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: AppColors.accentGold,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.accentGold.withValues(alpha: 0.4),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        AppLocalizations.of(context)!.heroTasksWelcomeMessage,
                        style: GoogleFonts.notoSansJp(
                          color: AppColors.black,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          height: 1.5,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
