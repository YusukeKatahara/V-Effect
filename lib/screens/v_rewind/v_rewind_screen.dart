import 'dart:async';
import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../../config/app_colors.dart';
import '../../config/routes.dart';
import '../../models/yearly_review.dart';
import '../../providers/yearly_review_provider.dart';
import '../../services/push_notification_service.dart';
import '../../services/sound_service.dart';
import '../../widgets/v_flame_icon.dart';
import '../../widgets/v_rewind_heatmap.dart';
import '../../widgets/v_rewind_loading_view.dart';
import 'v_rewind_share_screen.dart';

/// ストーリー内の各スライド種別
enum _RewindSlideType {
  opening,
  volume,
  rhythm,
  heroTasks,
  evolution,
  legend,
  bonds,
  finale,
}

/// V-REWIND（年間振り返り）全画面ストーリーズ体験画面
///
/// Spotify Wrapped / Instagram ストーリーズ風のタップ進行UIで、
/// 1年間の努力の軌跡・写真・BGM・仲間との絆・AI総評を映画のように振り返ります。
class VRewindScreen extends ConsumerStatefulWidget {
  final int year;

  const VRewindScreen({
    super.key,
    this.year = 2026,
  });

  @override
  ConsumerState<VRewindScreen> createState() => _VRewindScreenState();
}

class _VRewindScreenState extends ConsumerState<VRewindScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const String _bgmOwner = 'my_v_effect_rewind';

  List<_RewindSlideType> _slides = [];
  int _currentIndex = 0;
  bool _initializedForReview = false;
  bool _isSystemPaused = false;
  bool _isHoldPaused = false;
  bool _isManuallyPaused = false;
  DateTime? _tapDownAt;
  bool _isBgmMutedLocal = false;
  YearlyReview? _currentReview;
  YearlyBgmHighlight? _currentBgm;

  bool get _isEffectivelyPaused =>
      _isSystemPaused || _isHoldPaused || _isManuallyPaused;

  // 感謝送信済み状態（年間1回・SharedPreferences保持）
  bool _sentSupporterThanks = false;
  bool _sentCheereeThanks = false;

  // スライド自動進行用コントローラー
  late final AnimationController _progressController;
  // 各スライド内の登場演出（カウントアップ・ヒートマップ点灯・3D反転）用
  late final AnimationController _slideAnimController;

  // シネマティック固定カラー（写真とゴールドが最も美しく映える漆黒空間）
  static const Color _cinemaBg = Color(0xFF060606);
  static const Color _cinemaSurface = Color(0xFF141414);
  static const Color _cinemaWhite = Color(0xFFFFFFFF);
  static const Color _cinemaSubtle = Color(0xFFA6A6A6);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _isBgmMutedLocal = SoundService.instance.isBgmMuted;

    // 背面画面（HomeScreen の VisibilityDetector 等）からの遅延 stopBgm() で
    // 音楽が一瞬で止められないよう、画面生成と同時に BGM 排他ロックを取得する
    unawaited(SoundService.instance.acquireBgmLock(_bgmOwner));

    _progressController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          _advanceSlide(auto: true);
        }
      });

    _slideAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _pauseStory();
      unawaited(SoundService.instance.stopBgm(owner: _bgmOwner));
    } else if (state == AppLifecycleState.resumed) {
      _resumeStory();
      final bgmUrl = _currentBgm?.previewUrl;
      if (bgmUrl != null &&
          bgmUrl.isNotEmpty &&
          !SoundService.instance.isBgmMuted) {
        unawaited(
          SoundService.instance.playBgm(
            bgmUrl,
            initialVolume: 0.7,
            owner: _bgmOwner,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _progressController.dispose();
    _slideAnimController.dispose();
    // 画面終了時に排他ロックを解放し、BGMを確実に停止
    unawaited(SoundService.instance.releaseBgmLock(_bgmOwner));
    super.dispose();
  }

  /// レビュー内容に応じて表示するスライド配列を動的に構築（空データ章は自動スキップ）
  List<_RewindSlideType> _buildSlideSequence(YearlyReview review) {
    final seq = <_RewindSlideType>[
      _RewindSlideType.opening,
      _RewindSlideType.volume,
    ];

    if (!review.isPrologue && review.peakMonth > 0) {
      seq.add(_RewindSlideType.rhythm);
    }
    if (review.topTasks.isNotEmpty) {
      seq.add(_RewindSlideType.heroTasks);
    }
    if (review.hasBeforeAfter) {
      seq.add(_RewindSlideType.evolution);
    }
    if (review.hasLegendPost) {
      seq.add(_RewindSlideType.legend);
    }
    if (review.hasBonds) {
      seq.add(_RewindSlideType.bonds);
    }
    seq.add(_RewindSlideType.finale);
    return seq;
  }

  /// 各スライドの標準滞在時間（最終章は自動送りせず静止）
  Duration _durationForSlide(_RewindSlideType type) {
    switch (type) {
      case _RewindSlideType.opening:
        return const Duration(milliseconds: 5200);
      case _RewindSlideType.volume:
        return const Duration(milliseconds: 7000);
      case _RewindSlideType.rhythm:
        return const Duration(milliseconds: 6500);
      case _RewindSlideType.heroTasks:
        return const Duration(milliseconds: 6500);
      case _RewindSlideType.evolution:
        return const Duration(milliseconds: 7000);
      case _RewindSlideType.legend:
        return const Duration(milliseconds: 6500);
      case _RewindSlideType.bonds:
        return const Duration(milliseconds: 8000);
      case _RewindSlideType.finale:
        return const Duration(seconds: 60);
    }
  }

  void _initializeWithReview(YearlyReview review) {
    if (_initializedForReview) return;
    _initializedForReview = true;

    if (review.isZero) return;

    _currentReview = review;
    _slides = _buildSlideSequence(review);
    _currentIndex = 0;

    // 既読マーク
    unawaited(markYearlyReviewAsRead(ref, widget.year));
    // 感謝送信済み状態を復元
    unawaited(_loadThanksStatus(review));
    // 代表写真を事前キャッシュしてスライド遷移時のちらつきを防止
    _precacheStoryImages(review);

    _startCurrentSlideAnimation();
  }

  /// 各スライドに最適な「今年使った思い出の曲」を割り当てる
  ///
  /// - 殿堂入り1枚スライドでは、その投稿に付いていた思い出のBGMを最優先
  /// - それ以外のスライドでは、今年よく使った曲リスト（最大8曲）をスライドごとに切り替えて再生
  /// - フィナーレは今年No.1のアンセムで締める（直前と同じ曲になる場合は別曲で変化を演出）
  YearlyBgmHighlight? _resolveBgmForSlide(YearlyReview review, int slideIndex) {
    final tracks = review.effectiveBgmList;
    if (tracks.isEmpty &&
        (review.legendPost?.bgmUrl == null || review.legendPost!.bgmUrl!.isEmpty)) {
      return null;
    }

    final slide = _slides[slideIndex];

    // 殿堂入りの1枚に専用BGMが付いていれば、その思い出の曲を最優先で再生
    if (slide == _RewindSlideType.legend) {
      final lp = review.legendPost;
      if (lp != null && lp.bgmUrl != null && lp.bgmUrl!.isNotEmpty) {
        return YearlyBgmHighlight(
          title: lp.bgmTitle ?? '',
          artist: lp.bgmArtist ?? '',
          previewUrl: lp.bgmUrl!,
          artworkUrl: lp.bgmArtworkUrl,
          count: 1,
        );
      }
    }

    if (tracks.isEmpty) return null;
    if (tracks.length == 1) return tracks.first;

    // フィナーレは今年No.1曲で締めくくる（ただし直前スライドがNo.1曲だった場合は別曲を優先）
    if (slide == _RewindSlideType.finale) {
      final firstTrack = tracks.first;
      if (_currentBgm?.previewUrl != firstTrack.previewUrl) {
        return firstTrack;
      }
      return tracks.last;
    }

    // 成長比較スライドで最新投稿にBGMが付いており直前と違えばそれを優先
    if (slide == _RewindSlideType.evolution) {
      final latest = review.latestPost;
      if (latest != null &&
          latest.bgmUrl != null &&
          latest.bgmUrl!.isNotEmpty &&
          latest.bgmUrl != _currentBgm?.previewUrl) {
        return YearlyBgmHighlight(
          title: latest.bgmTitle ?? '',
          artist: latest.bgmArtist ?? '',
          previewUrl: latest.bgmUrl!,
          artworkUrl: latest.bgmArtworkUrl,
          count: 1,
        );
      }
    }

    // 通常スライド：使用回数順の曲リストをスライドごとに順番に切り替え
    final candidate = tracks[slideIndex % tracks.length];
    if (candidate.previewUrl == _currentBgm?.previewUrl) {
      return tracks[(slideIndex + 1) % tracks.length];
    }
    return candidate;
  }

  /// 現在のスライドに割り当てられたBGMへシームレスに切り替える
  Future<void> _switchBgmForCurrentSlide() async {
    final review = _currentReview;
    if (review == null || _slides.isEmpty) return;

    final nextBgm = _resolveBgmForSlide(review, _currentIndex);
    if (nextBgm == null || nextBgm.previewUrl.isEmpty) return;

    final prevUrl = _currentBgm?.previewUrl;
    if (mounted && prevUrl != nextBgm.previewUrl) {
      setState(() {
        _currentBgm = nextBgm;
      });
    } else {
      _currentBgm = nextBgm;
    }

    await SoundService.instance.acquireBgmLock(_bgmOwner);
    if (!mounted) return;
    // すでに別のスライドへ進んでいたら古い切替は破棄
    if (_currentBgm?.previewUrl != nextBgm.previewUrl) return;

    await SoundService.instance.playBgm(
      nextBgm.previewUrl,
      initialVolume: 0.7,
      owner: _bgmOwner,
      keepIfSameUrl: true,
    );
  }

  void _precacheStoryImages(YearlyReview review) {
    if (!mounted) return;
    final urls = <String>{
      if (review.originPost?.bestImageUrl != null) review.originPost!.bestImageUrl!,
      if (review.latestPost?.bestImageUrl != null) review.latestPost!.bestImageUrl!,
      if (review.legendPost?.bestImageUrl != null) review.legendPost!.bestImageUrl!,
      ...review.mosaicImageUrls.take(6),
    };
    for (final url in urls) {
      if (url.isNotEmpty) {
        precacheImage(CachedNetworkImageProvider(url), context).catchError((_) {});
      }
    }
  }

  Future<void> _loadThanksStatus(YearlyReview review) async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      if (review.biggestSupporter != null) {
        _sentSupporterThanks = prefs.getBool(
              'v_rewind_thanks_supporter_${widget.year}_${review.biggestSupporter!.uid}',
            ) ??
            false;
      }
      if (review.topCheeree != null) {
        _sentCheereeThanks = prefs.getBool(
              'v_rewind_thanks_cheeree_${widget.year}_${review.topCheeree!.uid}',
            ) ??
            false;
      }
    });
  }

  void _startCurrentSlideAnimation() {
    if (_slides.isEmpty) return;
    final slide = _slides[_currentIndex];
    _slideAnimController.forward(from: 0.0);

    // スライドごとに割り当てられた今年使用のBGMへ切り替え
    unawaited(_switchBgmForCurrentSlide());

    // スライド切替時の繊細な触覚演出
    if (slide == _RewindSlideType.finale) {
      HapticFeedback.heavyImpact();
      // 最終スライドはユーザー操作（シェア等）を邪魔しないよう自動送りしない
      _progressController.stop();
      _progressController.value = 1.0;
    } else {
      HapticFeedback.lightImpact();
      _progressController.duration = _durationForSlide(slide);
      _progressController.value = 0.0;
      _syncProgressPlayback();
    }
  }

  /// 一時停止状態（システム停止・長押し・手動一時停止ボタン）に応じて進行バーを制御する
  void _syncProgressPlayback() {
    if (_slides.isEmpty) return;
    if (_slides[_currentIndex] == _RewindSlideType.finale) {
      _progressController.stop();
      return;
    }
    if (_isEffectivelyPaused) {
      _progressController.stop();
    } else {
      _progressController.forward();
    }
  }

  void _advanceSlide({bool auto = false}) {
    if (_slides.isEmpty) return;
    if (_currentIndex < _slides.length - 1) {
      setState(() {
        _currentIndex += 1;
      });
      _startCurrentSlideAnimation();
    } else if (!auto) {
      // 最終スライドで右タップされた場合は何もしない（ボタン操作を優先）
      HapticFeedback.selectionClick();
    }
  }

  void _previousSlide() {
    if (_slides.isEmpty) return;
    if (_currentIndex > 0) {
      setState(() {
        _currentIndex -= 1;
      });
      _startCurrentSlideAnimation();
    } else {
      _startCurrentSlideAnimation();
    }
  }

  void _replayFromStart() {
    if (_slides.isEmpty) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _isManuallyPaused = false;
      _currentIndex = 0;
    });
    _startCurrentSlideAnimation();
  }

  void _pauseStory() {
    if (_isSystemPaused) return;
    _isSystemPaused = true;
    _syncProgressPlayback();
  }

  void _resumeStory() {
    if (!_isSystemPaused) return;
    _isSystemPaused = false;
    _syncProgressPlayback();
  }

  /// 右上の ⏸ / ▶ ボタンで、指を離したまま一時停止・再開を切り替える
  void _toggleManualPause() {
    HapticFeedback.selectionClick();
    setState(() {
      _isManuallyPaused = !_isManuallyPaused;
    });
    _syncProgressPlayback();
  }

  /// 画面に触れた瞬間に 0ms で即座にプログレスバーを一時停止する（Instagramストーリーズ式）
  void _handleStoryTapDown(TapDownDetails details) {
    _tapDownAt = DateTime.now();
    if (!_isHoldPaused) {
      _isHoldPaused = true;
      _syncProgressPlayback();
    }
  }

  /// 指を離したとき：短いタップ（250ms未満）のみ前後へ遷移、長押しなら遷移せず再開する
  void _handleStoryTapUp(TapUpDetails details, double screenWidth) {
    final downAt = _tapDownAt;
    _tapDownAt = null;
    if (_isHoldPaused) {
      _isHoldPaused = false;
      _syncProgressPlayback();
    }
    if (downAt == null) return;

    final elapsedMs = DateTime.now().difference(downAt).inMilliseconds;
    // 250ms 以上押し続けていた場合は「長押しでじっくり閲覧」とみなし、スライドを送らず留まる
    if (elapsedMs >= 250) {
      return;
    }

    // 短いタップ：左28%で前へ、右72%で次へ
    if (details.globalPosition.dx < screenWidth * 0.28) {
      _previousSlide();
    } else {
      _advanceSlide();
    }
  }

  /// ドラッグやボタンタップへ移行した場合はホールド停止を確実に解除する
  void _handleStoryTapCancel() {
    _tapDownAt = null;
    if (_isHoldPaused) {
      _isHoldPaused = false;
      _syncProgressPlayback();
    }
  }

  Future<void> _toggleBgmMute(YearlyReview review) async {
    final bgmUrl = _currentBgm?.previewUrl ?? review.topBgm?.previewUrl;
    await SoundService.instance.toggleBgmMute(bgmUrl, owner: _bgmOwner);
    if (mounted) {
      setState(() {
        _isBgmMutedLocal = SoundService.instance.isBgmMuted;
      });
    }
  }

  Future<void> _sendYearlyThanks({
    required YearlyFriendHighlight friend,
    required bool isMostSentTo,
  }) async {
    if (friend.uid.isEmpty) return;
    HapticFeedback.mediumImpact();

    final myUid = FirebaseAuth.instance.currentUser?.uid;
    String myName = 'フレンド';
    if (myUid != null) {
      try {
        final doc = await FirebaseFirestore.instance.collection('users').doc(myUid).get();
        myName = (doc.data()?['displayName'] ?? doc.data()?['username'] ?? 'フレンド').toString();
      } catch (_) {}
    }

    await PushNotificationService.instance.sendYearlyThanksNotification(
      toUid: friend.uid,
      fromUsername: myName,
      isMostSentTo: isMostSentTo,
      count: friend.count,
      year: widget.year,
    );

    final prefs = await SharedPreferences.getInstance();
    final key = isMostSentTo
        ? 'v_rewind_thanks_cheeree_${widget.year}_${friend.uid}'
        : 'v_rewind_thanks_supporter_${widget.year}_${friend.uid}';
    await prefs.setBool(key, true);

    if (!mounted) return;
    setState(() {
      if (isMostSentTo) {
        _sentCheereeThanks = true;
      } else {
        _sentSupporterThanks = true;
      }
    });

    final l10n = AppLocalizations.of(context)!;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.local_fire_department, color: Color(0xFFD4AF37), size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.vRewindThanksSentToast(friend.name),
                style: GoogleFonts.notoSansJp(
                  fontWeight: FontWeight.bold,
                  color: _cinemaWhite,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF1F1D18),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AppColors.accentGold.withValues(alpha: 0.4)),
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _openShareStudio(YearlyReview review) {
    _pauseStory();
    HapticFeedback.mediumImpact();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VRewindShareScreen(review: review),
      ),
    ).then((_) {
      if (mounted) _resumeStory();
    });
  }

  @override
  Widget build(BuildContext context) {
    final reviewAsync = ref.watch(yearlyReviewProvider(widget.year));
    final l10n = AppLocalizations.of(context)!;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _cinemaBg,
        body: reviewAsync.when(
          loading: () => _buildLoadingState(l10n),
          error: (err, _) => _buildErrorState(l10n),
          data: (review) {
            if (!_initializedForReview) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  setState(() => _initializeWithReview(review));
                }
              });
            }

            if (review.isZero) {
              return _buildZeroState(l10n);
            }
            if (_slides.isEmpty) {
              return _buildLoadingState(l10n);
            }

            return _buildStoryShell(review, l10n);
          },
        ),
      ),
    );
  }

  Widget _buildLoadingState(AppLocalizations l10n) {
    return VRewindLoadingView(
      year: widget.year,
      onClose: () => Navigator.pop(context),
    );
  }

  Widget _buildErrorState(AppLocalizations l10n) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_awesome, color: AppColors.accentGold, size: 42),
              const SizedBox(height: 16),
              Text(
                l10n.vRewindLoadError,
                textAlign: TextAlign.center,
                style: GoogleFonts.notoSansJp(
                  color: _cinemaWhite,
                  fontSize: 15,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () => ref.invalidate(yearlyReviewProvider(widget.year)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accentGold,
                  foregroundColor: _cinemaBg,
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  l10n.vRewindRetry,
                  style: GoogleFonts.notoSansJp(fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(
                  l10n.vRewindClose,
                  style: GoogleFonts.notoSansJp(color: _cinemaSubtle),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 今年0件ユーザー向けのノーギルト招待画面（初回投稿トリガー）
  Widget _buildZeroState(AppLocalizations l10n) {
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -0.3),
          radius: 1.15,
          colors: [Color(0xFF211B0F), _cinemaBg],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
          child: Column(
            children: [
              Align(
                alignment: Alignment.topRight,
                child: IconButton(
                  icon: const Icon(Icons.close, color: _cinemaWhite, size: 28),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              const Spacer(),
              const VFlameIcon(size: 64, glowRadius: 24),
              const SizedBox(height: 24),
              Text(
                'MY V EFFECT ${widget.year}',
                style: GoogleFonts.orbitron(
                  color: AppColors.accentGold,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.4,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                l10n.vRewindZeroTitle(widget.year),
                textAlign: TextAlign.center,
                style: GoogleFonts.notoSansJp(
                  color: _cinemaWhite,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                l10n.vRewindZeroDesc(widget.year),
                textAlign: TextAlign.center,
                style: GoogleFonts.notoSansJp(
                  color: _cinemaSubtle,
                  fontSize: 14,
                  height: 1.7,
                ),
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    Navigator.pushNamed(context, AppRoutes.camera);
                  },
                  icon: const Icon(Icons.camera_alt_rounded, color: _cinemaBg),
                  label: Text(
                    l10n.vRewindZeroCta,
                    style: GoogleFonts.notoSansJp(
                      color: _cinemaBg,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accentGold,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  /// ストーリーズ全画面シェル（プログレスバー・タップ遷移・長押し即停止・一時停止ボタン・下スワイプ終了）
  Widget _buildStoryShell(YearlyReview review, AppLocalizations l10n) {
    final currentSlide = _slides[_currentIndex];
    final screenWidth = MediaQuery.sizeOf(context).width;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _handleStoryTapDown,
      onTapUp: (details) => _handleStoryTapUp(details, screenWidth),
      onTapCancel: _handleStoryTapCancel,
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) > 450) {
          Navigator.pop(context);
        }
      },
      child: Container(
        decoration: BoxDecoration(
          gradient: _backgroundGradientForSlide(currentSlide),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              // 1. スライド本文（ボタン類はこの中で直接タップを受け、余白・テキストは親のGestureDetectorへ伝播）
              Positioned.fill(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 360),
                  switchInCurve: Curves.easeOutExpo,
                  switchOutCurve: Curves.easeIn,
                  child: KeyedSubtree(
                    key: ValueKey('${currentSlide.name}_$_currentIndex'),
                    child: _buildSlideContent(currentSlide, review, l10n),
                  ),
                ),
              ),

              // 2. 上部プログレスバー＆ヘッダーコントロール
              Positioned(
                top: 8,
                left: 14,
                right: 14,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildProgressBars(),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Text(
                          'MY V EFFECT ${review.year}',
                          style: GoogleFonts.orbitron(
                            color: AppColors.accentGold,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.6,
                          ),
                        ),
                        const Spacer(),
                        if ((_currentBgm ?? review.topBgm) != null &&
                            (_currentBgm ?? review.topBgm)!.previewUrl.isNotEmpty) ...[
                          GestureDetector(
                            onTap: () => _toggleBgmMute(review),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.15),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _isBgmMutedLocal
                                        ? Icons.volume_off_rounded
                                        : Icons.music_note_rounded,
                                    color: AppColors.accentGold,
                                    size: 14,
                                  ),
                                  const SizedBox(width: 4),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 96),
                                    child: AnimatedSwitcher(
                                      duration: const Duration(milliseconds: 280),
                                      child: Text(
                                        (_currentBgm ?? review.topBgm)!.title,
                                        key: ValueKey(
                                          (_currentBgm ?? review.topBgm)!.previewUrl,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.notoSansJp(
                                          color: _cinemaWhite,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        // 一時停止 / 再生トグルボタン（最終スライド以外で表示）
                        if (currentSlide != _RewindSlideType.finale) ...[
                          GestureDetector(
                            onTap: _toggleManualPause,
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: _isManuallyPaused
                                    ? AppColors.accentGold.withValues(alpha: 0.25)
                                    : Colors.white.withValues(alpha: 0.1),
                                shape: BoxShape.circle,
                                border: _isManuallyPaused
                                    ? Border.all(
                                        color: AppColors.accentGold,
                                        width: 1.2,
                                      )
                                    : null,
                              ),
                              child: Icon(
                                _isManuallyPaused
                                    ? Icons.play_arrow_rounded
                                    : Icons.pause_rounded,
                                color: _isManuallyPaused
                                    ? AppColors.accentGold
                                    : _cinemaWhite,
                                size: 18,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        GestureDetector(
                          onTap: () => Navigator.pop(context),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close_rounded,
                              color: _cinemaWhite,
                              size: 18,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Gradient _backgroundGradientForSlide(_RewindSlideType slide) {
    switch (slide) {
      case _RewindSlideType.opening:
        return const RadialGradient(
          center: Alignment(0, -0.15),
          radius: 1.0,
          colors: [Color(0xFF28200D), _cinemaBg],
        );
      case _RewindSlideType.volume:
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF14110A), _cinemaBg],
        );
      case _RewindSlideType.rhythm:
        return const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF111318), _cinemaBg],
        );
      case _RewindSlideType.heroTasks:
        return const RadialGradient(
          center: Alignment(0.4, -0.5),
          radius: 1.2,
          colors: [Color(0xFF241D0E), _cinemaBg],
        );
      case _RewindSlideType.evolution:
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF121212), _cinemaBg],
        );
      case _RewindSlideType.legend:
        return const RadialGradient(
          center: Alignment(0, 0),
          radius: 1.05,
          colors: [Color(0xFF291C0B), _cinemaBg],
        );
      case _RewindSlideType.bonds:
        return const RadialGradient(
          center: Alignment(0, -0.3),
          radius: 1.1,
          colors: [Color(0xFF23170F), _cinemaBg],
        );
      case _RewindSlideType.finale:
        return const RadialGradient(
          center: Alignment(0, -0.25),
          radius: 1.15,
          colors: [Color(0xFF2C230E), _cinemaBg],
        );
    }
  }

  Widget _buildProgressBars() {
    return Row(
      children: List.generate(_slides.length, (idx) {
        return Expanded(
          child: Padding(
            padding: EdgeInsets.only(right: idx == _slides.length - 1 ? 0 : 4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: Container(
                height: 3,
                color: Colors.white.withValues(alpha: 0.2),
                child: AnimatedBuilder(
                  animation: _progressController,
                  builder: (context, _) {
                    final double value;
                    if (idx < _currentIndex) {
                      value = 1.0;
                    } else if (idx == _currentIndex) {
                      value = _progressController.value;
                    } else {
                      value = 0.0;
                    }
                    return FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: value.clamp(0.0, 1.0),
                      child: Container(color: AppColors.accentGold),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildSlideContent(
    _RewindSlideType slide,
    YearlyReview review,
    AppLocalizations l10n,
  ) {
    switch (slide) {
      case _RewindSlideType.opening:
        return _buildOpeningSlide(review, l10n);
      case _RewindSlideType.volume:
        return _buildVolumeSlide(review, l10n);
      case _RewindSlideType.rhythm:
        return _buildRhythmSlide(review, l10n);
      case _RewindSlideType.heroTasks:
        return _buildHeroTasksSlide(review, l10n);
      case _RewindSlideType.evolution:
        return _buildEvolutionSlide(review, l10n);
      case _RewindSlideType.legend:
        return _buildLegendSlide(review, l10n);
      case _RewindSlideType.bonds:
        return _buildBondsSlide(review, l10n);
      case _RewindSlideType.finale:
        return _buildFinaleSlide(review, l10n);
    }
  }

  // ════════════════════════════════════════════════════════════════
  // Slide 1: OPENING
  // ════════════════════════════════════════════════════════════════
  Widget _buildOpeningSlide(YearlyReview review, AppLocalizations l10n) {
    final isJa = Localizations.localeOf(context).languageCode == 'ja';
    final firstDateFormatted = _formatYmdDisplay(review.firstPostDate, isJa);

    return AnimatedBuilder(
      animation: _slideAnimController,
      builder: (context, _) {
        final t = Curves.easeOutExpo.transform(_slideAnimController.value);
        return Padding(
          padding: const EdgeInsets.fromLTRB(28, 90, 28, 40),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Transform.scale(
                scale: 0.75 + 0.25 * t,
                child: Opacity(
                  opacity: t,
                  child: const VFlameIcon(size: 76, glowRadius: 28),
                ),
              ),
              const SizedBox(height: 28),
              Opacity(
                opacity: t,
                child: Text(
                  '${review.year}',
                  style: GoogleFonts.orbitron(
                    fontSize: 64,
                    fontWeight: FontWeight.w900,
                    color: AppColors.accentGold,
                    letterSpacing: 6,
                    shadows: [
                      Shadow(
                        color: AppColors.accentGold.withValues(alpha: 0.4),
                        blurRadius: 24,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Opacity(
                opacity: t,
                child: Text(
                  review.isPrologue
                      ? l10n.vRewindOpeningPrologueTitle
                      : l10n.vRewindOpeningTitle,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.notoSansJp(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: _cinemaWhite,
                    height: 1.4,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              if (firstDateFormatted != null)
                Opacity(
                  opacity: (t * 1.4 - 0.3).clamp(0.0, 1.0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(
                        color: AppColors.accentGold.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      l10n.vRewindOpeningStartedOn(firstDateFormatted),
                      style: GoogleFonts.notoSansJp(
                        fontSize: 13,
                        color: _cinemaWhite.withValues(alpha: 0.9),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 44),
              Text(
                l10n.vRewindTapToContinue,
                style: GoogleFonts.outfit(
                  fontSize: 12,
                  color: _cinemaSubtle,
                  letterSpacing: 1.5,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ════════════════════════════════════════════════════════════════
  // Slide 2: THE VOLUME + 365日ゴールドヒートマップ
  // ════════════════════════════════════════════════════════════════
  Widget _buildVolumeSlide(YearlyReview review, AppLocalizations l10n) {
    return AnimatedBuilder(
      animation: _slideAnimController,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_slideAnimController.value);
        final animatedPosts = (review.totalPosts * t).round();
        final animatedDays = (review.activeDays * t).round();
        final animatedStreak = (review.maxStreakInYear * t).round();

        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 84, 24, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'THE VOLUME',
                style: GoogleFonts.orbitron(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accentGold,
                  letterSpacing: 2.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.vRewindVolumeHeadline(review.year),
                style: GoogleFonts.notoSansJp(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: _cinemaWhite,
                ),
              ),
              const Spacer(),
              Center(
                child: Column(
                  children: [
                    Text(
                      '$animatedPosts',
                      style: GoogleFonts.orbitron(
                        fontSize: 78,
                        fontWeight: FontWeight.w900,
                        color: AppColors.accentGold,
                        height: 1.0,
                        shadows: [
                          Shadow(
                            color: AppColors.accentGold.withValues(alpha: 0.35),
                            blurRadius: 24,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.vRewindStatVictories,
                      style: GoogleFonts.notoSansJp(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: _cinemaWhite.withValues(alpha: 0.85),
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              Row(
                children: [
                  Expanded(
                    child: _buildMetricBox(
                      label: l10n.vRewindStatActiveDays,
                      value: '$animatedDays',
                      unit: l10n.vRewindUnitDays,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildMetricBox(
                      label: l10n.vRewindStatMaxStreak,
                      value: '$animatedStreak',
                      unit: l10n.vRewindUnitDays,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              // 365日ゴールドヒートマップ
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _cinemaSurface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.accentGold.withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${review.year} ACTIVITY MAP',
                          style: GoogleFonts.orbitron(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppColors.accentGold,
                            letterSpacing: 1.5,
                          ),
                        ),
                        Text(
                          'JAN — DEC',
                          style: GoogleFonts.outfit(
                            fontSize: 10,
                            color: _cinemaSubtle,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    VRewindHeatmap(
                      year: review.year,
                      activeDates: review.heatmapDates,
                      revealProgress: t,
                      height: 76,
                    ),
                  ],
                ),
              ),
              if (review.secretPostsCount > 0) ...[
                const SizedBox(height: 14),
                Center(
                  child: Text(
                    l10n.vRewindSecretNote(review.secretPostsCount),
                    textAlign: TextAlign.center,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 12,
                      color: _cinemaSubtle,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],
              const Spacer(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMetricBox({
    required String label,
    required String value,
    required String unit,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        color: _cinemaSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.notoSansJp(
              fontSize: 11,
              color: _cinemaSubtle,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: GoogleFonts.orbitron(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: _cinemaWhite,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                unit,
                style: GoogleFonts.notoSansJp(
                  fontSize: 12,
                  color: AppColors.accentGold,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════
  // Slide 3: YOUR RHYTHM（ピーク月・時間帯・曜日・トリビア）
  // ════════════════════════════════════════════════════════════════
  Widget _buildRhythmSlide(YearlyReview review, AppLocalizations l10n) {
    final isJa = Localizations.localeOf(context).languageCode == 'ja';
    final maxMonthly = review.monthlyCounts.fold<int>(1, (m, v) => v > m ? v : m);
    final peakMonthLabel = _monthLabel(review.peakMonth, isJa);
    final weekdayLabel = _weekdayLabel(review.mostActiveDayOfWeek, isJa);
    final goldenLabel = _timeRangeLabel(review.goldenTimeRange, l10n);
    final trivia = _buildTriviaLine(review, l10n);

    return AnimatedBuilder(
      animation: _slideAnimController,
      builder: (context, _) {
        final t = Curves.easeOutExpo.transform(_slideAnimController.value);
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 84, 24, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'YOUR RHYTHM',
                style: GoogleFonts.orbitron(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accentGold,
                  letterSpacing: 2.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.vRewindRhythmHeadline,
                style: GoogleFonts.notoSansJp(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: _cinemaWhite,
                ),
              ),
              const Spacer(),
              // 12ヶ月ゴールド棒グラフ
              Container(
                padding: const EdgeInsets.fromLTRB(14, 20, 14, 14),
                decoration: BoxDecoration(
                  color: _cinemaSurface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.accentGold.withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          l10n.vRewindPeakMonthLabel,
                          style: GoogleFonts.notoSansJp(
                            fontSize: 12,
                            color: _cinemaSubtle,
                          ),
                        ),
                        Text(
                          '$peakMonthLabel (${review.peakMonthCount})',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppColors.accentGold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      height: 130,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: List.generate(12, (idx) {
                          final cnt = review.monthlyCounts[idx];
                          final isPeak = (idx + 1) == review.peakMonth && cnt > 0;
                          final ratio = (cnt / maxMonthly).clamp(0.06, 1.0);
                          return Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2.5),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.bottomCenter,
                                      child: FractionallySizedBox(
                                        heightFactor: (ratio * t).clamp(0.04, 1.0),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(6),
                                            color: isPeak
                                                ? AppColors.accentGold
                                                : Colors.white.withValues(
                                                    alpha: cnt > 0 ? 0.28 : 0.08,
                                                  ),
                                            boxShadow: isPeak
                                                ? [
                                                    BoxShadow(
                                                      color: AppColors.accentGold
                                                          .withValues(alpha: 0.45),
                                                      blurRadius: 10,
                                                    ),
                                                  ]
                                                : null,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${idx + 1}',
                                    style: GoogleFonts.outfit(
                                      fontSize: 10,
                                      fontWeight:
                                          isPeak ? FontWeight.w800 : FontWeight.w500,
                                      color: isPeak
                                          ? AppColors.accentGold
                                          : _cinemaSubtle,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _buildInfoPillCard(
                      icon: Icons.bolt_rounded,
                      label: l10n.vRewindGoldenTimeLabel,
                      value: goldenLabel,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildInfoPillCard(
                      icon: Icons.calendar_today_rounded,
                      label: l10n.vRewindActiveWeekdayLabel,
                      value: weekdayLabel,
                    ),
                  ),
                ],
              ),
              if (trivia != null) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.accentGold.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.accentGold.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.auto_awesome, color: AppColors.accentGold, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          trivia,
                          style: GoogleFonts.notoSansJp(
                            color: _cinemaWhite,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const Spacer(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildInfoPillCard({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cinemaSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: AppColors.accentGold),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.notoSansJp(
                    fontSize: 11,
                    color: _cinemaSubtle,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.notoSansJp(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: _cinemaWhite,
            ),
          ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════
  // Slide 4: YOUR HERO TASK（年間TOP3タスク＋AIカテゴリ構成）
  // ════════════════════════════════════════════════════════════════
  Widget _buildHeroTasksSlide(YearlyReview review, AppLocalizations l10n) {
    final top = review.topTasks.first;

    return AnimatedBuilder(
      animation: _slideAnimController,
      builder: (context, _) {
        final t = Curves.easeOutExpo.transform(_slideAnimController.value);
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 84, 24, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'YOUR HERO TASK',
                style: GoogleFonts.orbitron(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accentGold,
                  letterSpacing: 2.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.vRewindTopTaskHeadline,
                style: GoogleFonts.notoSansJp(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: _cinemaWhite,
                ),
              ),
              const Spacer(),
              // 1位スポットライトカード
              Transform.translate(
                offset: Offset(0, 20 * (1 - t)),
                child: Opacity(
                  opacity: t,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          AppColors.accentGold.withValues(alpha: 0.22),
                          _cinemaSurface,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: AppColors.accentGold,
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.accentGold.withValues(alpha: 0.18),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.accentGold,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                '#1 PARTNER',
                                style: GoogleFonts.orbitron(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: _cinemaBg,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '${top.sharePercent}%',
                              style: GoogleFonts.orbitron(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: AppColors.accentGold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          top.name,
                          style: GoogleFonts.notoSansJp(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            color: _cinemaWhite,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          l10n.vRewindTaskCountLabel(top.count),
                          style: GoogleFonts.notoSansJp(
                            fontSize: 14,
                            color: _cinemaWhite.withValues(alpha: 0.8),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // 2位・3位
              for (int i = 1; i < review.topTasks.length; i++) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: _cinemaSurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '#${i + 1}',
                        style: GoogleFonts.orbitron(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.accentGold.withValues(alpha: 0.85),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          review.topTasks[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.notoSansJp(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: _cinemaWhite,
                          ),
                        ),
                      ),
                      Text(
                        l10n.vRewindTaskCountLabel(review.topTasks[i].count),
                        style: GoogleFonts.outfit(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _cinemaSubtle,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (review.categoryBreakdown.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  'FOCUS SPECTRUM',
                  style: GoogleFonts.orbitron(
                    fontSize: 10,
                    color: _cinemaSubtle,
                    letterSpacing: 1.6,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: review.categoryBreakdown.take(4).map((cat) {
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                      ),
                      child: Text(
                        '${cat.category} ${cat.sharePercent}%',
                        style: GoogleFonts.notoSansJp(
                          fontSize: 12,
                          color: _cinemaWhite,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
              const Spacer(),
            ],
          ),
        );
      },
    );
  }

  // ════════════════════════════════════════════════════════════════
  // Slide 5: THE EVOLUTION（最初の1枚 vs 最新の1枚）
  // ════════════════════════════════════════════════════════════════
  Widget _buildEvolutionSlide(YearlyReview review, AppLocalizations l10n) {
    final origin = review.originPost!;
    final latest = review.latestPost!;
    final isJa = Localizations.localeOf(context).languageCode == 'ja';

    return AnimatedBuilder(
      animation: _slideAnimController,
      builder: (context, _) {
        final t = Curves.easeOutExpo.transform(_slideAnimController.value);
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 84, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'THE EVOLUTION',
                style: GoogleFonts.orbitron(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accentGold,
                  letterSpacing: 2.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.vRewindEvolutionHeadline,
                style: GoogleFonts.notoSansJp(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: _cinemaWhite,
                ),
              ),
              const SizedBox(height: 18),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: Transform.translate(
                        offset: Offset(-16 * (1 - t), 0),
                        child: Opacity(
                          opacity: t,
                          child: _buildComparisonPhotoCard(
                            tag: 'ORIGIN',
                            post: origin,
                            dateText: _formatYmdDisplay(origin.dateYmd, isJa) ?? '',
                            highlightBorder: false,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Transform.translate(
                        offset: Offset(16 * (1 - t), 0),
                        child: Opacity(
                          opacity: t,
                          child: _buildComparisonPhotoCard(
                            tag: 'NOW',
                            post: latest,
                            dateText: _formatYmdDisplay(latest.dateYmd, isJa) ?? '',
                            highlightBorder: true,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Center(
                child: Column(
                  children: [
                    if (review.evolutionDays > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.accentGold.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppColors.accentGold),
                        ),
                        child: Text(
                          '+${review.evolutionDays} DAYS OF GROWTH',
                          style: GoogleFonts.orbitron(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.accentGold,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    Text(
                      l10n.vRewindEvolutionSubtitle,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.notoSansJp(
                        fontSize: 13,
                        color: _cinemaSubtle,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildComparisonPhotoCard({
    required String tag,
    required YearlyHighlightPost post,
    required String dateText,
    required bool highlightBorder,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: highlightBorder
              ? AppColors.accentGold
              : Colors.white.withValues(alpha: 0.2),
          width: highlightBorder ? 2 : 1,
        ),
        boxShadow: highlightBorder
            ? [
                BoxShadow(
                  color: AppColors.accentGold.withValues(alpha: 0.25),
                  blurRadius: 16,
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (post.bestImageUrl != null)
              CachedNetworkImage(
                imageUrl: post.bestImageUrl!,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(color: _cinemaSurface),
                errorWidget: (_, __, ___) => Container(
                  color: _cinemaSurface,
                  child: Icon(Icons.photo, color: _cinemaSubtle),
                ),
              )
            else
              Container(color: _cinemaSurface),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.55),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.8),
                    ],
                    stops: const [0.0, 0.45, 1.0],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: highlightBorder
                      ? AppColors.accentGold
                      : Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  tag,
                  style: GoogleFonts.orbitron(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: highlightBorder ? _cinemaBg : _cinemaWhite,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    dateText,
                    style: GoogleFonts.outfit(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.accentGold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    post.taskName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.notoSansJp(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _cinemaWhite,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════
  // Slide 6: THE LEGEND（今年いちばん燃え上がった1枚）
  // ════════════════════════════════════════════════════════════════
  Widget _buildLegendSlide(YearlyReview review, AppLocalizations l10n) {
    final post = review.legendPost!;
    final isJa = Localizations.localeOf(context).languageCode == 'ja';

    return AnimatedBuilder(
      animation: _slideAnimController,
      builder: (context, _) {
        final t = Curves.easeOutExpo.transform(_slideAnimController.value);
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 84, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'THE LEGENDARY MOMENT',
                style: GoogleFonts.orbitron(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accentGold,
                  letterSpacing: 2.2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.vRewindLegendHeadline,
                style: GoogleFonts.notoSansJp(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: _cinemaWhite,
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: Transform.scale(
                  scale: 0.92 + 0.08 * t,
                  child: Opacity(
                    opacity: t,
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: AppColors.accentGold,
                          width: 2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.accentGold.withValues(alpha: 0.28),
                            blurRadius: 28,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (post.bestImageUrl != null)
                              CachedNetworkImage(
                                imageUrl: post.bestImageUrl!,
                                fit: BoxFit.cover,
                                placeholder: (_, __) =>
                                    Container(color: _cinemaSurface),
                                errorWidget: (_, __, ___) =>
                                    Container(color: _cinemaSurface),
                              ),
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.black.withValues(alpha: 0.25),
                                      Colors.transparent,
                                      Colors.black.withValues(alpha: 0.88),
                                    ],
                                    stops: const [0.0, 0.45, 1.0],
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              top: 14,
                              right: 14,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: AppColors.accentGold),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const VFlameIcon(size: 16, isGlowing: false),
                                    const SizedBox(width: 4),
                                    Text(
                                      '${post.reactionCount} VFIRE',
                                      style: GoogleFonts.orbitron(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.accentGold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              left: 18,
                              right: 18,
                              bottom: 18,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _formatYmdDisplay(post.dateYmd, isJa) ?? '',
                                    style: GoogleFonts.outfit(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.accentGold,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    post.taskName,
                                    style: GoogleFonts.notoSansJp(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: _cinemaWhite,
                                    ),
                                  ),
                                  if (post.caption != null &&
                                      post.caption!.trim().isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      post.caption!.trim(),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.notoSansJp(
                                        fontSize: 13,
                                        color: _cinemaWhite.withValues(alpha: 0.85),
                                        height: 1.4,
                                      ),
                                    ),
                                  ],
                                  if (post.topEmojis.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      post.topEmojis.join(' '),
                                      style: const TextStyle(fontSize: 18),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ════════════════════════════════════════════════════════════════
  // Slide 7: THE BONDS（仲間との絆・不死鳥復活・1タップ感謝送信）
  // ════════════════════════════════════════════════════════════════
  Widget _buildBondsSlide(YearlyReview review, AppLocalizations l10n) {
    return AnimatedBuilder(
      animation: _slideAnimController,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_slideAnimController.value);
        final animReceived = (review.totalVFireReceived * t).round();
        final animSent = (review.totalVFireSent * t).round();

        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 84, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'THE BONDS',
                style: GoogleFonts.orbitron(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accentGold,
                  letterSpacing: 2.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.vRewindBondsHeadline,
                style: GoogleFonts.notoSansJp(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: _cinemaWhite,
                ),
              ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: _buildMetricBox(
                      label: l10n.vRewindVFireReceivedLabel,
                      value: '$animReceived',
                      unit: '🔥',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildMetricBox(
                      label: l10n.vRewindVFireSentLabel,
                      value: '$animSent',
                      unit: '🔥',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (review.rescueRevivedCount > 0 || review.helpedRescueCount > 0) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.accentGold.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AppColors.accentGold.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Text('🦅', style: TextStyle(fontSize: 24)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          review.rescueRevivedCount > 0
                              ? l10n.vRewindPhoenixRevivedText(review.rescueRevivedCount)
                              : l10n.vRewindPhoenixHelpedText(review.helpedRescueCount),
                          style: GoogleFonts.notoSansJp(
                            color: _cinemaWhite,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (review.biggestSupporter != null) ...[
                _buildFriendBondCard(
                  badge: 'BIGGEST SUPPORTER',
                  friend: review.biggestSupporter!,
                  subtitle: l10n.vRewindSupporterDesc(
                    review.biggestSupporter!.count,
                  ),
                  isSent: _sentSupporterThanks,
                  l10n: l10n,
                  onSendThanks: () => _sendYearlyThanks(
                    friend: review.biggestSupporter!,
                    isMostSentTo: false,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (review.topCheeree != null)
                _buildFriendBondCard(
                  badge: 'YOUR #1 CHEEREE',
                  friend: review.topCheeree!,
                  subtitle: l10n.vRewindCheereeDesc(review.topCheeree!.count),
                  isSent: _sentCheereeThanks,
                  l10n: l10n,
                  onSendThanks: () => _sendYearlyThanks(
                    friend: review.topCheeree!,
                    isMostSentTo: true,
                  ),
                ),
              const Spacer(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFriendBondCard({
    required String badge,
    required YearlyFriendHighlight friend,
    required String subtitle,
    required bool isSent,
    required AppLocalizations l10n,
    required VoidCallback onSendThanks,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cinemaSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppColors.accentGold.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: AppColors.accentGold.withValues(alpha: 0.2),
                backgroundImage: (friend.photoUrl != null && friend.photoUrl!.isNotEmpty)
                    ? CachedNetworkImageProvider(friend.photoUrl!)
                    : null,
                child: (friend.photoUrl == null || friend.photoUrl!.isEmpty)
                    ? Text(
                        friend.name.isNotEmpty ? friend.name[0].toUpperCase() : 'V',
                        style: GoogleFonts.outfit(
                          color: AppColors.accentGold,
                          fontWeight: FontWeight.w800,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      badge,
                      style: GoogleFonts.orbitron(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: AppColors.accentGold,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      friend.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.notoSansJp(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _cinemaWhite,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: GoogleFonts.notoSansJp(
                        fontSize: 12,
                        color: _cinemaSubtle,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: OutlinedButton.icon(
              onPressed: isSent ? null : onSendThanks,
              icon: Icon(
                isSent ? Icons.check_circle_rounded : Icons.send_rounded,
                size: 14,
                color: isSent ? _cinemaSubtle : AppColors.accentGold,
              ),
              label: Text(
                isSent ? l10n.vRewindThanksSent : l10n.vRewindSendThanks(widget.year),
                style: GoogleFonts.notoSansJp(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isSent ? _cinemaSubtle : AppColors.accentGold,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                  color: isSent
                      ? Colors.white.withValues(alpha: 0.15)
                      : AppColors.accentGold.withValues(alpha: 0.7),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════
  // Slide 8: FINALE（3D称号カード・Gemini総評・シェアスタジオ遷移）
  // ════════════════════════════════════════════════════════════════
  Widget _buildFinaleSlide(YearlyReview review, AppLocalizations l10n) {
    final isJa = Localizations.localeOf(context).languageCode == 'ja';
    final narrative = review.narrativeForLocale(isJa);
    final nextTheme = review.nextYearThemeForLocale(isJa);

    return AnimatedBuilder(
      animation: _slideAnimController,
      builder: (context, _) {
        final t = Curves.easeOutBack.transform(
          (_slideAnimController.value * 1.15).clamp(0.0, 1.0),
        );
        // 3D フリップ演出（Y軸回転: 90度 -> 0度）
        final angle = (1 - t.clamp(0.0, 1.0)) * (math.pi / 2);

        return Padding(
          padding: const EdgeInsets.fromLTRB(22, 82, 22, 20),
          child: Column(
            children: [
              Text(
                'YOUR ${review.year} ARCHETYPE',
                style: GoogleFonts.orbitron(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accentGold,
                  letterSpacing: 2.5,
                ),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    children: [
                      // 3D反転で登場する称号カード
                      Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..setEntry(3, 2, 0.0012)
                          ..rotateY(angle),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(22),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color(0xFF28200D),
                                Color(0xFF12100B),
                                Color(0xFF1F190D),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: AppColors.accentGold,
                              width: 1.8,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.accentGold.withValues(alpha: 0.25),
                                blurRadius: 28,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: Column(
                            children: [
                              Icon(
                                _archetypeIcon(review.archetype.id),
                                color: AppColors.accentGold,
                                size: 44,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                review.archetype.titleEn,
                                textAlign: TextAlign.center,
                                style: GoogleFonts.orbitron(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.accentGold,
                                  letterSpacing: 1.8,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isJa
                                    ? review.archetype.titleJa
                                    : review.archetype.subtitleEn,
                                textAlign: TextAlign.center,
                                style: GoogleFonts.notoSansJp(
                                  fontSize: isJa ? 17 : 13,
                                  fontWeight: FontWeight.w800,
                                  color: _cinemaWhite,
                                ),
                              ),
                              if (isJa) ...[
                                const SizedBox(height: 6),
                                Text(
                                  review.archetype.subtitleJa,
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.notoSansJp(
                                    fontSize: 12,
                                    color: _cinemaSubtle,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              Divider(
                                color: AppColors.accentGold.withValues(alpha: 0.25),
                                height: 1,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                narrative,
                                textAlign: TextAlign.center,
                                style: GoogleFonts.notoSansJp(
                                  fontSize: 13.5,
                                  color: _cinemaWhite.withValues(alpha: 0.94),
                                  height: 1.7,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      // 来年へのワンテーマ
                      if (nextTheme.isNotEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: _cinemaSurface,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'NEXT CHAPTER — ${review.year + 1}',
                                style: GoogleFonts.orbitron(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.accentGold,
                                  letterSpacing: 1.5,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                nextTheme,
                                style: GoogleFonts.notoSansJp(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: _cinemaWhite,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // シェアスタジオボタン（メインCTA）
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton.icon(
                  onPressed: () => _openShareStudio(review),
                  icon: const Icon(Icons.ios_share_rounded, color: _cinemaBg),
                  label: Text(
                    l10n.vRewindOpenShareStudio,
                    style: GoogleFonts.notoSansJp(
                      color: _cinemaBg,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accentGold,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    elevation: 6,
                    shadowColor: AppColors.accentGold.withValues(alpha: 0.4),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // もう一度見る＆閉じる
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _replayFromStart,
                      icon: const Icon(Icons.replay_rounded, size: 18),
                      label: Text(
                        l10n.vRewindReplay,
                        style: GoogleFonts.notoSansJp(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _cinemaWhite,
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.25),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _cinemaSubtle,
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        l10n.vRewindClose,
                        style: GoogleFonts.notoSansJp(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  IconData _archetypeIcon(String id) {
    switch (id) {
      case 'dawnbreaker':
        return Icons.wb_twilight_rounded;
      case 'midnight_architect':
        return Icons.nights_stay_rounded;
      case 'iron_phoenix':
        return Icons.local_fire_department_rounded;
      case 'flamekeeper':
        return Icons.volunteer_activism_rounded;
      case 'silent_titan':
        return Icons.shield_rounded;
      case 'iron_athlete':
        return Icons.fitness_center_rounded;
      case 'knowledge_seeker':
        return Icons.menu_book_rounded;
      case 'spark_igniter':
      default:
        return Icons.auto_awesome_rounded;
    }
  }

  String? _formatYmdDisplay(String? ymd, bool isJa) {
    if (ymd == null || ymd.isEmpty) return null;
    final parts = ymd.split('-');
    if (parts.length != 3) return ymd;
    final m = int.tryParse(parts[1]) ?? 1;
    final d = int.tryParse(parts[2]) ?? 1;
    if (isJa) return '$m月$d日';
    const months = [
      '',
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final mStr = (m >= 1 && m <= 12) ? months[m] : '$m';
    return '$mStr $d';
  }

  String _monthLabel(int month, bool isJa) {
    if (month < 1 || month > 12) return '-';
    if (isJa) return '$month月';
    const names = [
      '',
      'JANUARY',
      'FEBRUARY',
      'MARCH',
      'APRIL',
      'MAY',
      'JUNE',
      'JULY',
      'AUGUST',
      'SEPTEMBER',
      'OCTOBER',
      'NOVEMBER',
      'DECEMBER',
    ];
    return names[month];
  }

  String _weekdayLabel(int day, bool isJa) {
    if (day < 1 || day > 7) return '-';
    if (isJa) {
      const names = ['', '月曜日', '火曜日', '水曜日', '木曜日', '金曜日', '土曜日', '日曜日'];
      return names[day];
    }
    const names = ['', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    return names[day];
  }

  String _timeRangeLabel(String? range, AppLocalizations l10n) {
    switch (range) {
      case 'morning':
        return l10n.vRewindTimeMorning;
      case 'afternoon':
        return l10n.vRewindTimeAfternoon;
      case 'evening':
        return l10n.vRewindTimeEvening;
      case 'lateNight':
        return l10n.vRewindTimeLateNight;
      default:
        return '-';
    }
  }

  String? _buildTriviaLine(YearlyReview review, AppLocalizations l10n) {
    final type = review.triviaType;
    final val = review.triviaValue;
    if (type == null || val == null || val.isEmpty) return null;
    final isJa = Localizations.localeOf(context).languageCode == 'ja';
    switch (type) {
      case 'earliest_morning':
        final dateStr = _formatYmdDisplay(review.triviaMeta, isJa) ?? '';
        return l10n.vRewindTriviaEarliest(dateStr, val);
      case 'top_runner':
        return l10n.vRewindTriviaTopRunner(int.tryParse(val) ?? 1);
      case 'wearable_instant':
        return l10n.vRewindTriviaWearable(int.tryParse(val) ?? 1);
      case 'global_sharer':
        return l10n.vRewindTriviaGlobal(int.tryParse(val) ?? 1);
      default:
        return null;
    }
  }
}
