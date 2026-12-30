import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'subtitle_loader.dart';

/// Defines how lyrics are repeated during playback. The [times] value
/// (when not null) is the number of times the current lyric is played
/// before advancing to the next lyric. A value of `0` plays normally without
/// looping or jumping between lyrics. A null [times] means the current
/// lyric loops forever without ever advancing.
enum LyricRepeatMode {
  /// Play the video normally without looping or jumping between lyrics.
  natural(times: 0),

  /// Play the current lyric exactly once, then advance to the next.
  repeatOne(times: 1),

  /// Play the current lyric exactly twice, then advance to the next.
  repeatTwo(times: 2),

  /// Play the current lyric exactly three times, then advance to the next.
  repeatThree(times: 3),

  /// Loop the current lyric indefinitely.
  repeatAll(times: null);

  const LyricRepeatMode({required this.times});

  /// Number of times the current lyric should be played before advancing.
  /// `null` means loop forever without advancing. `0` means play normally.
  final int? times;

  /// Human-readable label used in the dropdown.
  String get label {
    switch (this) {
      case LyricRepeatMode.natural:
        return 'Natural';
      case LyricRepeatMode.repeatOne:
        return 'Repeat 1× then next lyric 1×';
      case LyricRepeatMode.repeatTwo:
        return 'Repeat 2× then next lyric 2×';
      case LyricRepeatMode.repeatThree:
        return 'Repeat 3× then next lyric 3×';
      case LyricRepeatMode.repeatAll:
        return 'Repeat every lyric forever';
    }
  }

  /// Short label used on the mini-player trigger button.
  String get shortLabel {
    switch (this) {
      case LyricRepeatMode.natural:
        return 'Natural';
      case LyricRepeatMode.repeatOne:
        return '×1';
      case LyricRepeatMode.repeatTwo:
        return '×2';
      case LyricRepeatMode.repeatThree:
        return '×3';
      case LyricRepeatMode.repeatAll:
        return '∞';
    }
  }
}

/// The selected player mode.
enum PlayerMode {
  listening('Listening');

  const PlayerMode(this.label);

  final String label;
}

/// Singleton that owns the shared [Player] instance and exposes its
/// streams as ChangeNotifier state so any widget can react to playback.
class PlaybackManager extends ChangeNotifier {
  PlaybackManager._();

  static final PlaybackManager instance = PlaybackManager._();

  Player? _player;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<double>? _volumeSub;
  StreamSubscription<bool>? _completedSub;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = false;
  bool _isMuted = false;
  double _volume = 1.0;
  double _lastAudibleVolume = 1.0;
  bool _hasMedia = false;
  String _mediaTitle = 'No media playing';
  LyricRepeatMode _repeatMode = LyricRepeatMode.natural;
  PlayerMode _playerMode = PlayerMode.listening;
  bool _showSubtitleTrack = true;
  bool _showDesktopLyric = false;
  bool _showLyric = true;
  String? _desktopLyricText;
  Future<void> _desktopLyricQueue = Future<void>.value();
  static const _desktopLyricChannel = MethodChannel(
    'camellia_player/desktop_lyrics',
  );
  int _currentLyricRepeatCount = 0;
  int? _repeatLyricIndex;
  Duration? _automaticSeekTarget;
  int _seekRevision = 0;
  VoidCallback? onPlayPreviousLyric;
  VoidCallback? onPlayNextLyric;
  VoidCallback? onPlayFirstLyric;
  VoidCallback? onPlayLastLyric;
  VoidCallback? onShowLyricChanged;

  /// The active subtitle list pushed in by the player screen once it has
  /// finished loading the .srt file. Used by [_maybeAdvanceLyric] to walk
  /// through every lyric one by one when repeat-lyric is off.
  List<SubtitleEntry> _subtitles = const [];

  Duration? _loopStart;
  Duration? _loopEnd;

  Duration get position => _position;
  Duration get duration => _duration;
  bool get isPlaying => _isPlaying;
  bool get isMuted => _isMuted;
  double get volume => _volume;
  bool get hasMedia => _hasMedia;
  String get mediaTitle => _mediaTitle;
  LyricRepeatMode get repeatMode => _repeatMode;
  PlayerMode get playerMode => _playerMode;
  bool get showSubtitleTrack => _showSubtitleTrack;
  bool get showDesktopLyric => _showDesktopLyric;
  bool get showLyric => _showLyric;
  List<SubtitleEntry> get subtitles => _subtitles;
  bool get hasSubtitles => _subtitles.isNotEmpty;

  /// Lyric that the UI should display. Unlike the decoder's raw subtitle
  /// stream, this remains on the repeated cue while an automatic seek returns
  /// to its start, preventing the following cue from flashing at the boundary.
  int? get displayLyricIndex {
    final repeat = _repeatLyricIndex;
    if (repeat != null && repeat >= 0 && repeat < _subtitles.length) {
      return repeat;
    }
    final current = currentLyricIndex;
    return current >= 0 && current < _subtitles.length ? current : null;
  }

  int get currentLyricIndex {
    if (_subtitles.isEmpty) return -1;
    for (int i = _subtitles.length - 1; i >= 0; i--) {
      if (_position >= _subtitles[i].start) return i;
    }
    return -1;
  }

  double get progress => _duration.inMilliseconds > 0
      ? _position.inMilliseconds / _duration.inMilliseconds
      : 0.0;

  Player get player {
    if (_player == null) {
      _player = Player();
      _listenToPlayer();
    }
    return _player!;
  }

  void _listenToPlayer() {
    final p = _player!;
    _positionSub = p.stream.position.listen((pos) {
      _position = pos;
      final target = _automaticSeekTarget;
      if (target != null) {
        if ((pos - target).abs() <= const Duration(milliseconds: 250)) {
          _automaticSeekTarget = null;
        }
      } else {
        _maybeLoopSegment();
      }
      _syncDesktopLyric();
      notifyListeners();
    });
    _durationSub = p.stream.duration.listen((dur) {
      _duration = dur;
      notifyListeners();
    });
    _playingSub = p.stream.playing.listen((playing) {
      _isPlaying = playing;
      notifyListeners();
    });
    _volumeSub = p.stream.volume.listen((vol) {
      _volume = vol / 100.0;
      _isMuted = vol == 0;
      if (vol > 0) _lastAudibleVolume = _volume;
      notifyListeners();
    });
    _completedSub = p.stream.completed.listen((completed) {
      if (!completed) return;
      if (_repeatMode == LyricRepeatMode.repeatAll) {
        final target = _loopStart ?? Duration.zero;
        _seekAutomatically(target, resume: true);
      } else {
        _repeatLyricIndex = null;
        _currentLyricRepeatCount = 0;
        _position = Duration.zero;
        notifyListeners();
      }
    });
  }

  Future<void> setMedia(Media media, {String? title}) async {
    _hasMedia = false;
    _mediaTitle = title ?? media.uri.toString();
    _position = Duration.zero;
    _duration = Duration.zero;
    _repeatMode = LyricRepeatMode.natural;
    _playerMode = PlayerMode.listening;
    _showSubtitleTrack = true;
    _showDesktopLyric = false;
    _showLyric = true;
    _syncDesktopLyric();
    _loopStart = null;
    _loopEnd = null;
    _currentLyricRepeatCount = 0;
    _repeatLyricIndex = null;
    _automaticSeekTarget = null;
    _seekRevision++;
    _subtitles = const [];
    notifyListeners();
    await player.open(media, play: false);
    _hasMedia = true;
    notifyListeners();
  }

  void setSubtitles(List<SubtitleEntry> subs) {
    _subtitles = subs;
    _syncDesktopLyric();
    _currentLyricRepeatCount = 0;
    _repeatLyricIndex = null;
    notifyListeners();
  }

  void setTitle(String title) {
    _mediaTitle = title;
    notifyListeners();
  }

  void setVolume(double vol) {
    player.setVolume(vol * 100);
    _volume = vol.clamp(0.0, 1.0);
    _isMuted = vol == 0;
    if (vol > 0) _lastAudibleVolume = _volume;
    notifyListeners();
  }

  void toggleMute() {
    if (_isMuted) {
      setVolume(_lastAudibleVolume);
    } else {
      setVolume(0);
    }
  }

  void play() => player.play();
  void pause() => player.pause();

  void seek(Duration d) {
    if (!_hasMedia) return;
    _currentLyricRepeatCount = 0;
    _repeatLyricIndex = null;
    _automaticSeekTarget = null;
    final revision = ++_seekRevision;
    _setLoopForPosition(d);
    player
        .seek(d)
        .then((_) {
          if (revision == _seekRevision && _automaticSeekTarget == d) {
            _automaticSeekTarget = null;
          }
        })
        .catchError((_) {
          if (revision == _seekRevision) _automaticSeekTarget = null;
        });
  }

  void togglePlay() {
    player.playOrPause();
  }

  void playPreviousLyric() => onPlayPreviousLyric?.call();
  void playNextLyric() => onPlayNextLyric?.call();
  void playFirstLyric() => onPlayFirstLyric?.call();
  void playLastLyric() => onPlayLastLyric?.call();

  Future<void> jumpToFirstLyricAndPlay() async {
    await seekFirstLyricAndPlay();
  }

  Future<void> jumpToLyricIndex(int index) async {
    final subs = _subtitles;
    if (subs.isEmpty || !_hasMedia) return;
    final safe = index.clamp(0, subs.length - 1);
    final p = player;
    final mediaDuration = p.state.duration > Duration.zero
        ? p.state.duration
        : await p.stream.duration
              .firstWhere((duration) => duration > Duration.zero)
              .timeout(const Duration(seconds: 10));
    if (!_hasMedia) return;
    final target = subs[safe].start;
    if (target >= mediaDuration && target > Duration.zero) {
      throw StateError('Lyric starts after the end of the media');
    }
    _setLoopForIndex(safe);
    _repeatLyricIndex = safe;
    _currentLyricRepeatCount = 0;
    for (var attempt = 0; attempt < 2; attempt++) {
      final arrived = Completer<void>();
      bool atTarget(Duration position) =>
          (position - target).abs() <= const Duration(milliseconds: 150);
      final subscription = p.stream.position.listen((position) {
        if (atTarget(position) && !arrived.isCompleted) arrived.complete();
      });
      try {
        await p.seek(target);
        if (!_hasMedia) return;
        if (atTarget(p.state.position) && !arrived.isCompleted) {
          arrived.complete();
        }
        await arrived.future.timeout(const Duration(seconds: 3));
        await p.play();
        return;
      } on TimeoutException {
        if (attempt == 1) rethrow;
      } finally {
        await subscription.cancel();
      }
    }
  }

  Future<void> seekFirstLyricAndPlay() async {
    await jumpToLyricIndex(0);
  }

  /// Locked to Listening mode only.
  void setPlayerMode(PlayerMode mode) {
    if (_playerMode == PlayerMode.listening) return;
    _playerMode = PlayerMode.listening;
    _syncDesktopLyric();
    _applySubtitleTrackVisibility();
    notifyListeners();
  }

  void setRepeatMode(LyricRepeatMode mode) {
    final index = _subtitles.isEmpty
        ? null
        : (_repeatLyricIndex ??
              (currentLyricIndex >= 0 ? currentLyricIndex : 0));
    _repeatMode = mode;
    _currentLyricRepeatCount = 0;
    _repeatLyricIndex = mode == LyricRepeatMode.natural ? null : index;
    if (index != null && mode != LyricRepeatMode.natural) {
      _setLoopForIndex(index);
    }
    notifyListeners();
    if (index != null && _hasMedia && mode != LyricRepeatMode.natural) {
      unawaited(_restartLyric(index));
    }
  }

  Future<void> _restartLyric(int index) async {
    final target = _subtitles[index].start;
    final revision = ++_seekRevision;
    _automaticSeekTarget = target;
    try {
      await player.seek(target);
      if (revision == _seekRevision && _hasMedia) {
        await player.play();
      }
    } catch (_) {
      if (revision == _seekRevision) {
        _automaticSeekTarget = null;
      }
    }
  }

  void toggleShowLyric() {
    _showLyric = !_showLyric;
    notifyListeners();
    onShowLyricChanged?.call();
  }

  void toggleShowSubtitleTrack() {
    _showSubtitleTrack = !_showSubtitleTrack;
    _applySubtitleTrackVisibility();
    notifyListeners();
  }

  void toggleShowDesktopLyric() {
    if (!Platform.isWindows || !_hasMedia) return;
    _showDesktopLyric = !_showDesktopLyric;
    _syncDesktopLyric();
    notifyListeners();
  }

  void _syncDesktopLyric() {
    if (!Platform.isWindows) return;
    String? text;
    if (_showDesktopLyric && _hasMedia) {
      final index = displayLyricIndex;
      if (index != null) text = _subtitles[index].text;
    }
    if (text == _desktopLyricText) return;
    _desktopLyricText = text;
    _desktopLyricQueue = _desktopLyricQueue
        .then((_) async {
          if (text == null) {
            await _desktopLyricChannel.invokeMethod<void>('hide');
          } else {
            await _desktopLyricChannel.invokeMethod<void>('show', text);
          }
        })
        .catchError((Object error) {
          debugPrint('Could not update desktop lyric: $error');
        });
  }

  void _applySubtitleTrackVisibility() {
    final player = _player;
    if (player == null) return;
    if (_showSubtitleTrack) {
      final tracks = player.state.tracks;
      final firstSub = tracks.subtitle.isNotEmpty
          ? tracks.subtitle.first
          : null;
      if (firstSub != null) player.setSubtitleTrack(firstSub);
    } else {
      player.setSubtitleTrack(SubtitleTrack('no', null, null));
    }
  }

  void setLyricLoopSegment({Duration? start, Duration? end}) {
    _loopStart = start;
    _loopEnd = end;
    _currentLyricRepeatCount = 0;
    _repeatLyricIndex = null;
  }

  void _setLoopForIndex(int index) {
    final entry = _subtitles[index];
    final end = index + 1 < _subtitles.length
        ? _subtitles[index + 1].start
        : entry.end;
    _loopStart = entry.start;
    _loopEnd = end > entry.start ? end : null;
  }

  void _setLoopForPosition(Duration position) {
    int index = -1;
    for (int i = _subtitles.length - 1; i >= 0; i--) {
      if (_subtitles[i].start <= position) {
        index = i;
        break;
      }
    }
    if (index < 0) {
      _repeatLyricIndex = null;
      _loopStart = null;
      _loopEnd = null;
    } else {
      _repeatLyricIndex = index;
      _setLoopForIndex(index);
    }
  }

  Future<void> _seekAutomatically(
    Duration target, {
    bool resume = false,
  }) async {
    if (!_hasMedia || _automaticSeekTarget != null) return;
    final revision = ++_seekRevision;
    _automaticSeekTarget = target;
    try {
      await player.seek(target);
      if (revision == _seekRevision && resume) {
        await player.play();
      }
    } catch (_) {
      if (revision == _seekRevision) {
        _automaticSeekTarget = null;
      }
    }
  }

  void _maybeLoopSegment() {
    if (_repeatMode == LyricRepeatMode.natural) return;
    if (_repeatMode == LyricRepeatMode.repeatAll) {
      final start = _loopStart;
      final end = _loopEnd;
      if (start == null) return;
      if (end != null && end > start && _position >= end) {
        _seekAutomatically(start);
      }
      return;
    }
    _maybeAdvanceLyric();
  }

  void _maybeAdvanceLyric() {
    if (_subtitles.isEmpty) return;
    if (!_isPlaying) return;
    final subs = _subtitles;

    var idx = _repeatLyricIndex;
    if (idx == null) {
      for (int i = subs.length - 1; i >= 0; i--) {
        if (subs[i].start <= _position) {
          idx = i;
          _repeatLyricIndex = i;
          break;
        }
      }
    }
    if (idx == null) return;

    final current = subs[idx];
    if (_position < current.start) return;
    if (_position >= current.end) {
      final required = _repeatMode.times;
      if (required != null && required > 1) {
        _currentLyricRepeatCount++;
        if (_currentLyricRepeatCount < required) {
          _seekAutomatically(current.start);
          return;
        }
        _currentLyricRepeatCount = 0;
      }

      final nextIdx = (idx + 1) % subs.length;
      final next = subs[nextIdx];
      _setLoopForIndex(nextIdx);
      _repeatLyricIndex = nextIdx;
      _seekAutomatically(next.start);
    } else {
      _setLoopForIndex(idx);
    }
  }

  void stop() {
    _hasMedia = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    _isPlaying = false;
    _repeatMode = LyricRepeatMode.natural;
    _playerMode = PlayerMode.listening;
    _showSubtitleTrack = true;
    _showDesktopLyric = false;
    _showLyric = true;
    _syncDesktopLyric();
    _loopStart = null;
    _loopEnd = null;
    _currentLyricRepeatCount = 0;
    _repeatLyricIndex = null;
    _automaticSeekTarget = null;
    _seekRevision++;
    _subtitles = const [];
    player.stop();
    notifyListeners();
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _durationSub?.cancel();
    _playingSub?.cancel();
    _volumeSub?.cancel();
    _completedSub?.cancel();
    _player?.dispose();
    _player = null;
    super.dispose();
  }
}