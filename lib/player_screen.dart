import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import 'app_colors.dart';
import 'custom_title_bar.dart';
import 'last_played.dart';
import 'mini_player.dart';
import 'playback_manager.dart';
import 'subtitle_loader.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.videoFile,
    required this.videoPath,
    required this.videoName,
    this.subtitleFile,
    this.subtitlePath,
    this.initialLyricIndex,
  });

  final File? videoFile;
  final String? videoPath;
  final String videoName;
  final File? subtitleFile;
  final String? subtitlePath;

  /// Optional cue to jump to before starting playback. Used by callers
  /// that resume the user's last position (e.g. the "last played" card
  /// on the home screen). When null, playback starts at the first lyric.
  final int? initialLyricIndex;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final VideoController _videoController;
  List<SubtitleEntry> _subtitles = const [];
  bool _subtitleFileFound = false;

  static const Duration _positionTickMinInterval = Duration(milliseconds: 80);
  DateTime _lastPositionRebuild = DateTime.fromMillisecondsSinceEpoch(0);
  Duration _position = Duration.zero;
  StreamSubscription<Duration>? _positionSub;
  final ScrollController _lyricsScrollController = ScrollController();
  int? _lastScrolledIndex;
  int? _lastPersistedLyricIndex;
  Future<void> _persistQueue = Future.value();

  bool get _isMp3 =>
      p
              .extension(
                widget.videoFile?.path ?? widget.videoPath ?? widget.videoName,
              )
              .toLowerCase() ==
          '.mp3' ||
      p
              .extension(
                widget.videoFile?.path ?? widget.videoPath ?? widget.videoName,
              )
              .toLowerCase() ==
          '.wav' ||
      p
              .extension(
                widget.videoFile?.path ?? widget.videoPath ?? widget.videoName,
              )
              .toLowerCase() ==
          '.aac';

  @override
  void initState() {
    super.initState();
    final pm = PlaybackManager.instance;
    _videoController = VideoController(pm.player);

    pm.onPlayPreviousLyric = () => _stepLyric(-1);
    pm.onPlayNextLyric = () => _stepLyric(1);
    pm.onPlayFirstLyric = () => _seekToSubtitleIndex(0);
    pm.onPlayLastLyric = () => _seekToSubtitleIndex(_subtitles.length - 1);
    pm.onShowLyricChanged = () {
      if (mounted) setState(() {});
    };

    _bootstrap();
    _positionSub = pm.player.stream.position.listen((pos) {
      if (!mounted) return;
      _position = pos;
      _scrollToCurrent();
      final now = DateTime.now();
      if (now.difference(_lastPositionRebuild) < _positionTickMinInterval) {
        return;
      }
      _lastPositionRebuild = now;
      setState(() {});
    });
  }

  Future<void> _bootstrap() async {
    try {
      await _openMedia();
      if (!mounted) return;
      await _loadSubtitles();
      if (_subtitles.isEmpty) await _discoverCompanionSubtitle();
      if (!mounted) return;

      final pm = PlaybackManager.instance;
      if (_subtitles.isNotEmpty && pm.hasMedia) {
        await pm.jumpToLyricIndex(_resolveInitialLyricIndex());
      } else if (pm.hasMedia) {
        if (widget.initialLyricIndex != null || _subtitleFileFound) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not load lyrics for this video.'),
            ),
          );
          return;
        }
        pm.play();
      }
    } catch (error) {
      debugPrint('Could not start playback at the lyric: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not seek to the lyric. Playback is paused.'),
        ),
      );
    }
  }

  int _resolveInitialLyricIndex() {
    final saved = widget.initialLyricIndex;
    if (saved == null || _subtitles.isEmpty) return 0;
    return saved.clamp(0, _subtitles.length - 1);
  }

  Future<void> _discoverCompanionSubtitle() async {
    final videoPath =
        widget.videoFile?.path ?? widget.videoPath ?? widget.videoName;
    if (videoPath.isEmpty) return;
    final dir = p.dirname(videoPath);
    final base = videoPath.replaceAll(RegExp(r'\.[^.]+$'), '');
    const exts = ['srt', 'vtt', 'ass', 'ssa'];

    File? found;
    for (final e in exts) {
      final f = File('$base.$e');
      if (f.existsSync()) {
        found = f;
        break;
      }
    }
    found ??= await _pickClosestSubtitleIn(dir, base, exts);
    if (found == null) return;
    _subtitleFileFound = true;

    try {
      final loaded = await SubtitleLoader.loadFromFile(found);
      if (!mounted || loaded.isEmpty) return;
      setState(() => _subtitles = loaded);
      PlaybackManager.instance.setSubtitles(loaded);
    } catch (_) {}
  }

  Future<File?> _pickClosestSubtitleIn(
    String dir,
    String base,
    List<String> exts,
  ) async {
    final directory = Directory(dir);
    if (!directory.existsSync()) return null;
    File? best;
    File? onlySubtitle;
    var subtitleCount = 0;
    int bestScore = -1;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.path.split(Platform.pathSeparator).last.toLowerCase();
      final dot = name.lastIndexOf('.');
      if (dot <= 0) continue;
      final ext = name.substring(dot + 1);
      if (!exts.contains(ext)) continue;
      onlySubtitle = entity;
      subtitleCount++;
      final stem = name.substring(0, dot);
      final baseStem = base.split(Platform.pathSeparator).last.toLowerCase();
      if (stem != baseStem &&
          !stem.startsWith('$baseStem.') &&
          !stem.startsWith('$baseStem-') &&
          !stem.startsWith('${baseStem}_') &&
          !stem.startsWith('$baseStem ')) {
        continue;
      }
      var score = 0;
      final max = stem.length < baseStem.length ? stem.length : baseStem.length;
      for (var i = 0; i < max; i++) {
        if (stem[i] != baseStem[i]) break;
        score++;
      }
      if (score > 0 && score > bestScore) {
        bestScore = score;
        best = entity;
      }
    }
    return best ?? (subtitleCount == 1 ? onlySubtitle : null);
  }

  Future<void> _openMedia() async {
    final pm = PlaybackManager.instance;
    final dir = p.dirname(Platform.resolvedExecutable);

    if (widget.videoFile != null) {
      final path = p.isAbsolute(widget.videoFile!.path)
          ? widget.videoFile!.path
          : p.join(dir, widget.videoFile!.path);
      await pm.setMedia(Media(path), title: widget.videoName);
    } else if (widget.videoPath != null) {
      final path = p.isAbsolute(widget.videoPath!)
          ? widget.videoPath!
          : p.join(dir, widget.videoPath!);
      await pm.setMedia(Media(path), title: widget.videoName);
    }
  }

  Future<void> _loadSubtitles() async {
    if (widget.subtitleFile == null) return;
    _subtitleFileFound = true;
    try {
      final dir = p.dirname(Platform.resolvedExecutable);
      final path = p.isAbsolute(widget.subtitleFile!.path)
          ? widget.subtitleFile!.path
          : p.join(dir, widget.subtitleFile!.path);
      final loaded = await SubtitleLoader.loadFromFile(File(path));
      if (!mounted) return;
      setState(() => _subtitles = loaded);
      PlaybackManager.instance.setSubtitles(loaded);
    } catch (_) {}
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _lyricsScrollController.dispose();
    final idx = _currentIndex;
    if (idx != null) _persistLyricIndex(idx);
    final pm = PlaybackManager.instance;
    pm.onPlayPreviousLyric = null;
    pm.onPlayNextLyric = null;
    pm.onPlayFirstLyric = null;
    pm.onPlayLastLyric = null;
    pm.onShowLyricChanged = null;
    pm.stop();
    super.dispose();
  }

  int? get _currentIndex {
    for (int i = 0; i < _subtitles.length; i++) {
      if (_subtitles[i].textAt(_position) != null) return i;
    }
    return null;
  }

  int? _stickyHighlightIndex;

  void _seekToSubtitleIndex(int index) {
    if (index < 0 || index >= _subtitles.length) return;
    _seekToEntry(_subtitles[index]);
  }

  void _stepLyric(int direction) {
    final subs = _subtitles;
    if (subs.isEmpty) return;
    final cur = _currentIndex;
    int targetIdx;
    if (cur != null) {
      targetIdx = (cur + direction) % subs.length;
    } else {
      final pos = _position;
      if (direction > 0) {
        targetIdx = 0;
        for (int i = 0; i < subs.length; i++) {
          if (subs[i].start > pos) {
            targetIdx = i;
            break;
          }
        }
      } else {
        targetIdx = subs.length - 1;
        for (int i = subs.length - 1; i >= 0; i--) {
          if (subs[i].end < pos) {
            targetIdx = i;
            break;
          }
        }
      }
    }
    _seekToSubtitleIndex(targetIdx);
  }

  void _scrollToCurrent() {
    final idx = _currentIndex;
    if (idx == null) return;
    _persistLyricIndex(idx);
    if (!PlaybackManager.instance.showLyric ||
        !_lyricsScrollController.hasClients) {
      return;
    }
    if (idx == _lastScrolledIndex) return;
    _lastScrolledIndex = idx;
    _stickyHighlightIndex = idx;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_lyricsScrollController.hasClients) return;
      const itemHeight = 56.0;
      final viewportHeight = _lyricsScrollController.position.viewportDimension;
      final offset = idx * itemHeight - (viewportHeight / 2) + (itemHeight / 2);
      final maxScroll = _lyricsScrollController.position.maxScrollExtent;
      _lyricsScrollController.animateTo(
        offset.clamp(0.0, maxScroll),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    });
  }

  void _persistLyricIndex(int index) {
    if (index == _lastPersistedLyricIndex) return;
    _lastPersistedLyricIndex = index;
    final path = widget.videoFile?.path ?? widget.videoPath;
    final name = widget.videoName;
    if (path == null || path.isEmpty) return;
    _scheduleWrite(path, name, index);
  }

  void _scheduleWrite(String path, String name, int index) {
    final record = LastPlayed(path: path, name: name, lyricIndex: index);
    _persistQueue = _persistQueue
        .then((_) => LastPlayedStore.write(record))
        .catchError((_) {});
  }

  Future<void> persistAndFlushBeforeClose() async {
    final idx = _currentIndex;
    if (idx != null) {
      final path = widget.videoFile?.path ?? widget.videoPath;
      final name = widget.videoName;
      if (path != null && path.isNotEmpty) {
        _scheduleWrite(path, name, idx);
      }
    }
    await _persistQueue;
  }

  void _toggleSubtitleTrack() {
    PlaybackManager.instance.toggleShowSubtitleTrack();
    if (mounted) setState(() {});
  }

  void _seekToEntry(SubtitleEntry entry) {
    final pm = PlaybackManager.instance;
    final idx = _subtitles.indexOf(entry);
    final nextEntry = (idx >= 0 && idx + 1 < _subtitles.length)
        ? _subtitles[idx + 1]
        : null;
    pm.setLyricLoopSegment(start: entry.start, end: nextEntry?.start);
    pm.seek(entry.start);
    if (idx >= 0) {
      _stickyHighlightIndex = idx;
      _lastScrolledIndex = idx;
      _persistLyricIndex(idx);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final pm = PlaybackManager.instance;
    final hasMedia = pm.hasMedia;
    final displaySubtitleIndex = pm.displayLyricIndex;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final videoBackdrop = dark
        ? AppColors.videoBackdrop
        : theme.colorScheme.surface;
    final overlaySurface = dark
        ? Colors.black.withValues(alpha: 0.5)
        : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.92);
    final overlayIconColor = dark ? Colors.white : theme.colorScheme.onSurface;
    final subtitleBackground = dark
        ? const Color(0xAA000000)
        : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.94);
    final subtitleTextColor = dark ? Colors.white : theme.colorScheme.onSurface;
    void noop() {}

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): hasMedia
            ? () => pm.togglePlay()
            : noop,
        const SingleActivator(LogicalKeyboardKey.home): hasMedia
            ? () => pm.playFirstLyric()
            : noop,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): hasMedia
            ? () => pm.playPreviousLyric()
            : noop,
        const SingleActivator(LogicalKeyboardKey.arrowRight): hasMedia
            ? () => pm.playNextLyric()
            : noop,
        const SingleActivator(LogicalKeyboardKey.end): hasMedia
            ? () => pm.playLastLyric()
            : noop,
        const SingleActivator(LogicalKeyboardKey.keyR): hasMedia
            ? () => pm.setRepeatMode(LyricRepeatMode.repeatAll)
            : noop,
        const SingleActivator(LogicalKeyboardKey.keyL): () =>
            pm.toggleShowLyric(),
        const SingleActivator(LogicalKeyboardKey.arrowUp): hasMedia
            ? () => pm.setVolume((pm.volume + 0.1).clamp(0.0, 1.0))
            : noop,
        const SingleActivator(LogicalKeyboardKey.arrowDown): hasMedia
            ? () => pm.setVolume((pm.volume - 0.1).clamp(0.0, 1.0))
            : noop,
        const SingleActivator(LogicalKeyboardKey.keyS): hasMedia
            ? _toggleSubtitleTrack
            : noop,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: videoBackdrop,
          body: Column(
            children: [
              CustomTitleBar(onClose: persistAndFlushBeforeClose),
              Expanded(
                child: Row(
                  children: [
                    // ── Video area ──
                    Expanded(
                      flex: 65,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: Center(
                              child: _isMp3
                                  ? Padding(
                                      padding: const EdgeInsets.all(32),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.music_note_rounded,
                                            size: 80,
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                          const SizedBox(height: 16),
                                          Text(
                                            widget.videoName,
                                            textAlign: TextAlign.center,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color:
                                                  theme.colorScheme.onSurface,
                                              fontSize: 20,
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  : Video(
                                      controller: _videoController,
                                      controls: NoVideoControls,
                                      fill: videoBackdrop,
                                      subtitleViewConfiguration:
                                          SubtitleViewConfiguration(
                                            visible:
                                                _subtitles.isEmpty &&
                                                pm.showSubtitleTrack,
                                            style: TextStyle(
                                              height: 1.4,
                                              fontSize: 32,
                                              color: subtitleTextColor,
                                              backgroundColor:
                                                  subtitleBackground,
                                            ),
                                            padding: const EdgeInsets.fromLTRB(
                                              16,
                                              0,
                                              16,
                                              24,
                                            ),
                                          ),
                                    ),
                            ),
                          ),

                          // Controlled subtitle overlay
                          if (_subtitles.isNotEmpty &&
                              pm.showSubtitleTrack &&
                              displaySubtitleIndex != null)
                            AnimatedPositioned(
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOut,
                              bottom: 12,
                              left: 16,
                              right: 16,
                              child: IgnorePointer(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: subtitleBackground,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    _subtitles[displaySubtitleIndex].text,
                                    textAlign: TextAlign.center,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: subtitleTextColor,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w500,
                                      height: 1.3,
                                    ),
                                  ),
                                ),
                              ),
                            ),

                          // Floating back button
                          Positioned(
                            top: 8,
                            left: 8,
                            child: Material(
                              color: overlaySurface,
                              borderRadius: BorderRadius.circular(20),
                              child: InkWell(
                                onTap: () async {
                                  await persistAndFlushBeforeClose();
                                  if (!context.mounted) return;
                                  Navigator.of(context).pop();
                                },
                                borderRadius: BorderRadius.circular(20),
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Icon(
                                    Icons.arrow_back,
                                    color: overlayIconColor,
                                    size: 22,
                                  ),
                                ),
                              ),
                            ),
                          ),

                          // Lyrics toggle button
                          Positioned(
                            top: 8,
                            right: 8,
                            child: Material(
                              color: overlaySurface,
                              borderRadius: BorderRadius.circular(20),
                              child: InkWell(
                                onTap: () => pm.toggleShowLyric(),
                                borderRadius: BorderRadius.circular(20),
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Icon(
                                    pm.showLyric
                                        ? Icons.view_sidebar
                                        : Icons.view_sidebar_outlined,
                                    color: overlayIconColor,
                                    size: 22,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // ── Lyrics panel ──
                    if (pm.showLyric)
                      SizedBox(
                        width: 340,
                        child: _LyricsPanel(
                          subtitles: _subtitles,
                          currentIndex: _stickyHighlightIndex ?? _currentIndex,
                          scrollController: _lyricsScrollController,
                          onSeek: _seekToEntry,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.only(bottom: bottomPadding),
                child: MiniPlayerBar(
                  onToggleSubtitleTrack: _toggleSubtitleTrack,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Lyrics panel ────────────────────────────────────────────────────────────

class _LyricsPanel extends StatelessWidget {
  const _LyricsPanel({
    required this.subtitles,
    required this.currentIndex,
    required this.scrollController,
    required this.onSeek,
  });

  final List<SubtitleEntry> subtitles;
  final int? currentIndex;
  final ScrollController scrollController;
  final void Function(SubtitleEntry) onSeek;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          left: BorderSide(color: theme.colorScheme.outlineVariant, width: 0.5),
        ),
      ),
      child: Column(
        children: [
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: theme.colorScheme.outlineVariant,
                  width: 0.5,
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.lyrics_outlined,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  'Lyrics',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const Spacer(),
                Text(
                  subtitles.isEmpty
                      ? ''
                      : currentIndex == null || currentIndex == -1
                      ? ''
                      : '${currentIndex! + 1} / ${subtitles.length} lines',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: subtitles.isEmpty
                ? Center(
                    child: Text(
                      'No lyrics loaded',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: subtitles.length,
                    itemExtent: 56,
                    itemBuilder: (context, index) {
                      final entry = subtitles[index];
                      final isActive = index == currentIndex;

                      return _LyricLine(
                        entry: entry,
                        isActive: isActive,
                        onTap: () => onSeek(entry),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _LyricLine extends StatelessWidget {
  const _LyricLine({
    required this.entry,
    required this.isActive,
    required this.onTap,
  });

  final SubtitleEntry entry;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isActive
              ? theme.colorScheme.primaryContainer
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          entry.text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: isActive
                ? theme.colorScheme.onPrimaryContainer
                : theme.colorScheme.onSurfaceVariant,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
            fontSize: isActive ? 14 : 13,
          ),
        ),
      ),
    );
  }
}