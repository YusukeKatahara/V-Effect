import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:audio_session/audio_session.dart' as asession;
import 'package:sound_mode_advanced/sound_mode_advanced.dart';

class SoundService {
  SoundService._internal();
  static final SoundService instance = SoundService._internal();

  // 単一のプレイヤーを再利用する（メモリ効率と低遅延のため）
  final AudioPlayer _player = AudioPlayer();
  // 連打時のサウンド用に独立したプレイヤーを用意（タスク完了音と競合させないため）
  final AudioPlayer _tapPlayer = AudioPlayer();
  // 投稿BGM用のストリーミングプレイヤー
  final AudioPlayer _bgmPlayer = AudioPlayer();

  bool _isBgmMuted = false;
  bool get isBgmMuted => _isBgmMuted;

  Timer? _fadeTimer;
  bool _isFirstBgmPlay = true;

  /// アプリ起動時に音声を事前ロード（キャッシュ）しておくことで遅延を防ぎます
  Future<void> init() async {
    try {
      // iOSのオーディオセッション管理は audio_session プラグイン（main.dart）に委譲します。
      // 起動直後の不意な音楽停止を防ぐため、audioplayers 側での初期化や事前ロード（setSource）を控えます。
      
      // BGMをループ再生に設定
      await _bgmPlayer.setReleaseMode(ReleaseMode.loop);

      // 端末のマナーモード状態を確認して初期状態を同期します。
      // デフォルトではミュート解除（音が鳴る状態）としますが、マナーモード中はミュートを優先します。
      // sound_mode_advanced は Web 非対応のためスキップ（ミュート解除のまま）
      if (!kIsWeb) {
        try {
          final ringerStatus = await SoundMode.ringerModeStatus;
          if (ringerStatus == RingerModeStatus.silent || ringerStatus == RingerModeStatus.vibrate) {
            _isBgmMuted = true;
          } else {
            _isBgmMuted = false;
          }
        } catch (e) {
          debugPrint('Error getting ringer mode: $e');
          _isBgmMuted = false;
        }
      }
    } catch (e) {
      debugPrint('Error initializing sound service: $e');
    }
  }

  int _bgmSessionId = 0;
  bool _isBgmPlaying = false;
  bool get isBgmPlaying => _isBgmPlaying;
  String? _currentBgmUrl;
  String? get currentBgmUrl => _currentBgmUrl;

  /// 全画面モーダル（MY V EFFECT 等）が BGM を占有している間のオーナーID。
  /// 設定されている間は、背面画面（HomeScreen の VisibilityDetector 等）からの
  /// 遅延 stopBgm / playBgm 割り込みをすべてブロックします。
  String? _exclusiveBgmOwner;
  Future<void>? _pendingLockStop;

  /// テスト・デバッグ確認用：現在の排他BGMオーナー
  String? get exclusiveBgmOwner => _exclusiveBgmOwner;

  /// 指定オーナーに BGM の排他制御権を付与し、既存BGMを安全に停止します
  Future<void> acquireBgmLock(String owner) async {
    if (_exclusiveBgmOwner == owner) {
      // すでに同オーナーでロック中の場合、初回停止処理が進行中なら完了まで待機する
      await _pendingLockStop;
      return;
    }
    // await の前に同期的にロックを握ることで、直後の背面画面からの割り込みを即座に遮断する
    _exclusiveBgmOwner = owner;
    final stopFuture = _forceStopBgmInternal();
    _pendingLockStop = stopFuture;
    try {
      await stopFuture;
    } finally {
      if (_pendingLockStop == stopFuture) {
        _pendingLockStop = null;
      }
    }
  }

  /// 指定オーナーの排他制御権を解放し、BGMを停止します
  Future<void> releaseBgmLock(String owner) async {
    if (_exclusiveBgmOwner == owner) {
      _exclusiveBgmOwner = null;
      _pendingLockStop = null;
      await _forceStopBgmInternal();
    }
  }

  bool _isBlockedByLock(String? owner) {
    return _exclusiveBgmOwner != null && owner != _exclusiveBgmOwner;
  }

  /// BGM再生時にオーディオセッションを playback に変更し、マナーモードを上書きする
  Future<void> _setPlaybackSession() async {
    try {
      final session = await asession.AudioSession.instance;
      await session.configure(const asession.AudioSessionConfiguration(
        avAudioSessionCategory: asession.AVAudioSessionCategory.playback,
        avAudioSessionCategoryOptions: asession.AVAudioSessionCategoryOptions.mixWithOthers,
        androidAudioAttributes: asession.AndroidAudioAttributes(
          contentType: asession.AndroidAudioContentType.music,
          usage: asession.AndroidAudioUsage.media,
        ),
        androidAudioFocusGainType: asession.AndroidAudioFocusGainType.gainTransientMayDuck,
      ));
      await session.setActive(true);
    } catch (e) {
      debugPrint('Error setting playback session: $e');
    }
  }

  /// BGM停止時にオーディオセッションを ambient に戻し、他アプリの音楽を優先する
  Future<void> _setAmbientSession() async {
    try {
      final session = await asession.AudioSession.instance;
      await session.configure(const asession.AudioSessionConfiguration(
        avAudioSessionCategory: asession.AVAudioSessionCategory.ambient,
        avAudioSessionCategoryOptions: asession.AVAudioSessionCategoryOptions.mixWithOthers,
        androidAudioAttributes: asession.AndroidAudioAttributes(
          contentType: asession.AndroidAudioContentType.sonification,
          usage: asession.AndroidAudioUsage.assistanceSonification,
        ),
        androidAudioFocusGainType: asession.AndroidAudioFocusGainType.gainTransientMayDuck,
      ));
      await session.setActive(false);
    } catch (e) {
      debugPrint('Error setting ambient session: $e');
    }
  }

  /// タスク完了時のドーパミンサウンドを再生
  Future<void> playTaskCompleteSound() async {
    try {
      if (_player.state == PlayerState.playing) {
        await _player.stop();
      }
      // lowLatency は iOS で mp3 の再生に失敗する原因になることがあるため外す
      // stop() してから play() で最速再生
      await _player.play(AssetSource('sounds/task_complete_sync.mp3'));
    } catch (e) {
      debugPrint('Error playing sound: $e');
    }
  }

  /// V-FIRE 連打時の効果音（Overwatch風）を再生
  Future<void> playFireTapSound({required double playbackRate}) async {
    try {
      // 連打に対応するため、再生中なら直ちに停止する
      if (_tapPlayer.state == PlayerState.playing) {
        await _tapPlayer.stop();
      }
      await _tapPlayer.setPlaybackRate(playbackRate);
      await _tapPlayer.play(AssetSource('sounds/fire_tap.wav'));
    } catch (e) {
      debugPrint('Error playing fire tap sound: $e');
    }
  }

  /// 投稿のBGMを再生（初回のみゆっくりフェードイン、以降は即座に再生）
  /// [userExplicitAction] が true の場合、ユーザーが明示的にミュート解除したと見なし、マナーモードを上書き（playback）して音を鳴らします。
  /// それ以外（自動再生）の場合はマナーモードに従います（ambient）。
  /// [owner] 排他ロック取得中の画面からは自身のオーナーIDを渡します。
  /// [keepIfSameUrl] true の場合、同じURLがすでに再生中なら途切れさせずにそのまま流し続けます。
  /// [smoothFadeIn] true の場合、2曲目以降でも短時間（約450ms）かけて滑らかにフェードインします。
  Future<void> playBgm(
    String url, {
    bool userExplicitAction = false,
    double initialVolume = 1.0,
    String? owner,
    bool keepIfSameUrl = false,
    bool smoothFadeIn = false,
  }) async {
    if (_isBlockedByLock(owner)) {
      debugPrint('[SoundService] playBgm blocked by exclusive owner: $_exclusiveBgmOwner (caller: $owner)');
      return;
    }

    if (keepIfSameUrl && _isBgmPlaying && _currentBgmUrl == url && !_isBgmMuted) {
      return;
    }

    _fadeTimer?.cancel();
    _fadeTimer = null;
    
    if (_isBgmMuted) {
      // ミュート設定時は再生しない（UIで切り替え可能にする）
      return;
    }

    final int sessionId = ++_bgmSessionId;
    _isBgmPlaying = true;
    _currentBgmUrl = url;

    try {
      await _bgmPlayer.setReleaseMode(ReleaseMode.loop);

      if (_bgmPlayer.state == PlayerState.playing) {
        await _bgmPlayer.stop();
      }

      // セッションIDが変わっている（直後にstopBgmなどが呼ばれた）場合は中断
      if (_bgmSessionId != sessionId || !_isBgmPlaying) return;
      
      // BGM再生開始に合わせてセッションを切り替え
      if (userExplicitAction) {
        await _setPlaybackSession();
      } else {
        await _setAmbientSession();
      }

      if (_bgmSessionId != sessionId || !_isBgmPlaying) return;
      
      if (_isFirstBgmPlay) {
        _isFirstBgmPlay = false;
        
        // 1曲目：フェードイン
        // エラー（-12860等）を防ぐため、再生を開始してから少し遅延を入れて音量を上げ始める
        await _bgmPlayer.setVolume(0.0);
        await _bgmPlayer.play(UrlSource(url));

        if (_bgmSessionId != sessionId || !_isBgmPlaying) {
          await _bgmPlayer.stop();
          return;
        }
        
        // ストリーミングのバッファリングが始まるのを少し待つ
        await Future.delayed(const Duration(milliseconds: 300));

        if (_bgmSessionId != sessionId || !_isBgmPlaying) {
          await _bgmPlayer.stop();
          return;
        }
        
        int fadeTicks = 0;
        const int maxTicks = 20; // 2秒間かけてフェードイン
        _fadeTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
          if (_bgmSessionId != sessionId || !_isBgmPlaying) {
            timer.cancel();
            _fadeTimer = null;
            return;
          }
          fadeTicks++;
          if (fadeTicks > maxTicks) {
            timer.cancel();
            _fadeTimer = null;
            _bgmPlayer.setVolume(initialVolume);
          } else {
            final vol = ((fadeTicks / maxTicks) * initialVolume).clamp(0.0, 1.0);
            _bgmPlayer.setVolume(vol);
          }
        });
      } else if (smoothFadeIn) {
        // シネマティック切替：約450msかけて上品にフェードインし、曲切替の途切れ感を和らげる
        await _bgmPlayer.setVolume(0.0);
        await _bgmPlayer.play(UrlSource(url));

        if (_bgmSessionId != sessionId || !_isBgmPlaying) {
          await _bgmPlayer.stop();
          return;
        }

        int fadeTicks = 0;
        const int maxTicks = 9; // 9 * 50ms = 450ms
        _fadeTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
          if (_bgmSessionId != sessionId || !_isBgmPlaying) {
            timer.cancel();
            _fadeTimer = null;
            return;
          }
          fadeTicks++;
          if (fadeTicks > maxTicks) {
            timer.cancel();
            _fadeTimer = null;
            _bgmPlayer.setVolume(initialVolume);
          } else {
            final vol = ((fadeTicks / maxTicks) * initialVolume).clamp(0.0, 1.0);
            _bgmPlayer.setVolume(vol);
          }
        });
      } else {
        // 2曲目以降：即座に指定の初期音量で再生
        await _bgmPlayer.setVolume(initialVolume);
        await _bgmPlayer.play(UrlSource(url));

        if (_bgmSessionId != sessionId || !_isBgmPlaying) {
          await _bgmPlayer.stop();
          return;
        }
      }
      
    } catch (e) {
      debugPrint('Error playing BGM: $e');
    }
  }

  /// BGMの停止（排他ロック中は他画面からの割り込み停止を無視します）
  Future<void> stopBgm({String? owner}) async {
    if (_isBlockedByLock(owner)) {
      debugPrint('[SoundService] stopBgm blocked by exclusive owner: $_exclusiveBgmOwner (caller: $owner)');
      return;
    }
    await _forceStopBgmInternal();
  }

  /// 内部用：ロックチェックを行わずに確実にBGMを停止する
  Future<void> _forceStopBgmInternal() async {
    _bgmSessionId++;
    _isBgmPlaying = false;
    _currentBgmUrl = null;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    try {
      await _bgmPlayer.stop();
    } catch (e) {
      debugPrint('Error stopping BGM: $e');
    } finally {
      // BGM停止に合わせてオーディオ設定を戻す
      await _setAmbientSession();
    }
  }


  /// 現在再生中のBGMの音量を変更します (0.0 〜 1.0)
  Future<void> setBgmVolume(double volume, {String? owner}) async {
    if (_isBlockedByLock(owner)) return;
    try {
      await _bgmPlayer.setVolume(volume.clamp(0.0, 1.0));
    } catch (e) {
      debugPrint('Error setting BGM volume: $e');
    }
  }

  /// BGMミュートの切り替え
  Future<void> toggleBgmMute(String? currentPlayingUrl, {String? owner}) async {
    if (_isBlockedByLock(owner)) return;
    _isBgmMuted = !_isBgmMuted;

    if (_isBgmMuted) {
      await stopBgm(owner: owner);
    } else if (currentPlayingUrl != null) {
      // ミュート解除時、現在のURLがあれば再生開始（ユーザーの明示的な操作なので強制再生）
      await playBgm(currentPlayingUrl, userExplicitAction: true, owner: owner);
    }
  }

  /// アプリ終了時のリソース解放
  void dispose() {
    _fadeTimer?.cancel();
    _player.dispose();
    _tapPlayer.dispose();
    _bgmPlayer.dispose();
  }
}
