import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'app_theme_controller.dart';
import 'custom_title_bar.dart';
import 'last_played.dart';
import 'library_cards.dart';
import 'library_models.dart';
import 'library_prep_service.dart';
import 'library_settings_dialog.dart';
import 'media_library_store.dart';
import 'player_screen.dart';

class LibraryHomeScreen extends StatefulWidget {
  const LibraryHomeScreen({super.key});

  @override
  State<LibraryHomeScreen> createState() => _LibraryHomeScreenState();
}

class _LibraryHomeScreenState extends State<LibraryHomeScreen> {
  final _searchController = TextEditingController();
  final Map<String, MediaPrepState> _prepStates = {};
  final Map<String, List<String>> _prepLogs = {};
  MediaLibrary _library = const MediaLibrary();
  Map<String, List<String>> _folderFiles = const {};
  LastPlayed? _lastPlayed;
  LibrarySort _sort = LibrarySort.nameAscending;
  bool _gridView = true;
  bool _dragging = false;
  bool _loading = true;
  int _loadRevision = 0;
  String? _openFolderPath;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_refreshSearch);
    _loadLibrary();
    _loadLastPlayed();
  }

  @override
  void dispose() {
    _searchController
      ..removeListener(_refreshSearch)
      ..dispose();
    super.dispose();
  }

  void _refreshSearch() {
    if (mounted) setState(() {});
  }

  String _key(String path) {
    final value = p.normalize(p.absolute(path));
    return Platform.isWindows ? value.toLowerCase() : value;
  }

  bool _isMedia(String path) => mediaExtensions.contains(
    p.extension(path).replaceFirst('.', '').toLowerCase(),
  );

  void _enqueuePrep(Iterable<String> paths) {
    for (final path in paths) {
      final k = _key(path);
      if (_prepStates.containsKey(k)) continue;
      unawaited(_runPrep(path));
    }
  }

  void _rebuildPrep(String path, {int? step}) {
    final k = _key(path);
    if (_prepStates[k]?.status == PrepStatus.processing) {
      _toast('Already processing this item.');
      return;
    }
    unawaited(_runPrep(path, onlyStep: step));
  }

  Future<void> _runPrep(String path, {int? onlyStep}) {
    final k = _key(path);
    if (onlyStep == null) {
      _prepLogs[k] = [];
    }
    return LibraryPrepService.runPipeline(
      path: path,
      config: _library,
      onlyStep: onlyStep,
      onLog: (message) {
        _prepLogs
            .putIfAbsent(k, () => [])
            .add('[${LibraryPrepService.timestamp()}] $message');
      },
      onState: (state) {
        if (!mounted) return;
        setState(() => _prepStates[k] = state);
      },
    );
  }

  Future<void> _showLog(String path) {
    final logs = _prepLogs[_key(path)] ?? const <String>[];
    return LibraryPrepService.showLogDialog(context, path: path, logs: logs);
  }

  Future<List<String>> _scan(String folder) async {
    final result = <String>[];
    try {
      await for (final entity in Directory(
        folder,
      ).list(recursive: true, followLinks: false)) {
        if (entity is File && _isMedia(entity.path)) result.add(entity.path);
      }
    } catch (_) {}
    return result;
  }

  Future<void> _loadLibrary() async {
    final revision = ++_loadRevision;
    if (mounted) setState(() => _loading = true);
    final stored = await MediaLibraryStore.read();
    final folders = stored.folderPaths
        .where((path) => Directory(path).existsSync())
        .toList();
    final files = stored.filePaths
        .where((path) => File(path).existsSync() && _isMedia(path))
        .toList();
    final scans = <String, List<String>>{};
    for (final folder in folders) {
      scans[folder] = await _scan(folder);
    }
    if (!mounted || revision != _loadRevision) return;
    final clean = stored.copyWith(folderPaths: folders, filePaths: files);
    setState(() {
      _library = clean;
      _folderFiles = scans;
      if (_openFolderPath != null &&
          !folders.any((path) => _key(path) == _key(_openFolderPath!))) {
        _openFolderPath = null;
      }
      _loading = false;
    });
    if (folders.length != stored.folderPaths.length ||
        files.length != stored.filePaths.length) {
      await MediaLibraryStore.write(clean);
    }
  }

  Future<void> _loadLastPlayed() async {
    final record = await LastPlayedStore.read();
    if (!mounted) return;
    setState(() {
      _lastPlayed = record != null && File(record.path).existsSync()
          ? record
          : null;
    });
  }

  Future<void> _save(MediaLibrary value) async {
    setState(() => _library = value);
    await MediaLibraryStore.write(value);
  }

  Future<void> _addVideo() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Audio and video',
          extensions: mediaExtensions,
        ),
      ],
    );
    if (file != null && mounted) await _addFiles([file.path]);
  }

  Future<void> _addFolder() async {
    final folder = await getDirectoryPath(confirmButtonText: 'Add folder');
    if (folder == null || !mounted) return;
    if (_library.folderPaths.any((value) => _key(value) == _key(folder))) {
      _toast('That folder is already in your library.');
      return;
    }
    await MediaLibraryStore.write(
      _library.copyWith(folderPaths: [..._library.folderPaths, folder]),
    );
    if (mounted) {
      await _loadLibrary();
      final folderKey = _key(folder);
      final match = _folderFiles.entries.where((e) => _key(e.key) == folderKey);
      if (match.isNotEmpty) {
        _enqueuePrep(match.first.value);
      }
    }
  }

  Future<void> _addFiles(Iterable<String> paths) async {
    final known = _library.filePaths.map(_key).toSet();
    final added = <String>[];
    for (final path in paths) {
      if (!_isMedia(path) || !File(path).existsSync()) continue;
      final inFolder = _library.folderPaths.any(
        (folder) => p.isWithin(folder, path),
      );
      if (!inFolder && known.add(_key(path))) added.add(path);
    }
    if (added.isEmpty) {
      _toast('No new supported media files were found.');
      return;
    }
    await _save(
      _library.copyWith(filePaths: [..._library.filePaths, ...added]),
    );
    _enqueuePrep(added);
    _toast('${added.length} item${added.length == 1 ? '' : 's'} added.');
  }

  Future<void> _removeFolder(String path) async {
    final value = _library.copyWith(
      folderPaths: _library.folderPaths
          .where((item) => _key(item) != _key(path))
          .toList(),
    );
    await MediaLibraryStore.write(value);
    if (!mounted) return;
    setState(() {
      _library = value;
      _folderFiles = Map.of(_folderFiles)..remove(path);
      if (_openFolderPath != null && _key(_openFolderPath!) == _key(path)) {
        _openFolderPath = null;
      }
    });
  }

  Future<void> _removeFile(String path) {
    final k = _key(path);
    _prepStates.remove(k);
    _prepLogs.remove(k);
    return _save(
      _library.copyWith(
        filePaths: _library.filePaths
            .where((item) => _key(item) != k)
            .toList(),
      ),
    );
  }

  List<String> get _allFiles {
    final files = <String>[];
    final seen = <String>{};
    for (final group in _folderFiles.values) {
      for (final path in group) {
        if (seen.add(_key(path))) files.add(path);
      }
    }
    for (final path in _library.filePaths) {
      if (seen.add(_key(path))) files.add(path);
    }
    return files;
  }

  bool _insideAddedFolder(String path) =>
      _library.folderPaths.any((folder) => p.isWithin(folder, path));

  void _openFolder(String path) {
    _searchController.clear();
    setState(() => _openFolderPath = path);
  }

  void _closeFolder() {
    _searchController.clear();
    setState(() => _openFolderPath = null);
  }

  bool _matches(String value) {
    final query = _searchController.text.trim().toLowerCase();
    return query.isEmpty || value.toLowerCase().contains(query);
  }

  List<String> get _visibleFolders {
    if (_openFolderPath != null) return const [];
    final value =
        _library.folderPaths
            .where((path) => _matches('$path ${p.basename(path)}'))
            .toList()
          ..sort(
            (a, b) => p
                .basename(a)
                .toLowerCase()
                .compareTo(p.basename(b).toLowerCase()),
          );
    return _sort == LibrarySort.nameDescending
        ? value.reversed.toList()
        : value;
  }

  List<String> get _visibleFiles {
    final source = _openFolderPath == null
        ? _library.filePaths.where((path) => !_insideAddedFolder(path))
        : (_folderFiles[_openFolderPath] ?? const <String>[]);
    final value = source
        .where((path) => _matches('$path ${p.basename(path)}'))
        .toList();
    switch (_sort) {
      case LibrarySort.nameAscending:
        value.sort(
          (a, b) => p
              .basename(a)
              .toLowerCase()
              .compareTo(p.basename(b).toLowerCase()),
        );
      case LibrarySort.nameDescending:
        value.sort(
          (a, b) => p
              .basename(b)
              .toLowerCase()
              .compareTo(p.basename(a).toLowerCase()),
        );
      case LibrarySort.newest:
        value.sort((a, b) => _modified(b).compareTo(_modified(a)));
    }
    return value;
  }

  DateTime _modified(String path) {
    try {
      return File(path).lastModifiedSync();
    } catch (_) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  Future<void> _play(String path) async {
    final prep = _prepStates[_key(path)];
    if (prep != null && !prep.isReady) {
      _toast(
        'Please wait — Step ${prep.currentStep}/${prep.totalSteps}: ${prep.stepLabel}',
      );
      return;
    }

    final originalFile = File(path);
    if (!originalFile.existsSync()) return _toast('File not found: $path');

    final base = path.replaceAll(RegExp(r'\.[^.]+$'), '');
    final ext = p.extension(path);
    final suffix = _library.newVideoSuffix.trim().isEmpty
        ? 'new'
        : _library.newVideoSuffix.trim();
    final newVideoFile = File('${base}_$suffix$ext');

    // Play the new dubbed video if it exists; otherwise fall back to original.
    final playFile = newVideoFile.existsSync() ? newVideoFile : originalFile;
    final playName = p.basename(playFile.path);

    File? subtitle;
    for (final extension in subtitleExtensions) {
      final candidate = File('$base.$extension');
      if (candidate.existsSync()) {
        subtitle = candidate;
        break;
      }
    }
    subtitle ??= _closestSubtitle(originalFile.parent.path, p.basename(base));

    final resume = _lastPlayed != null && _key(_lastPlayed!.path) == _key(path);
    if (!resume) {
      await LastPlayedStore.write(
        LastPlayed(path: path, name: p.basename(path)),
      );
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          videoFile: playFile,
          videoPath: playName,
          videoName: playName,
          subtitleFile: subtitle,
          subtitlePath: subtitle == null ? null : p.basename(subtitle.path),
          initialLyricIndex: resume ? _lastPlayed!.lyricIndex : null,
        ),
      ),
    );
    if (mounted) await _loadLastPlayed();
  }

  File? _closestSubtitle(String directoryPath, String base) {
    try {
      final matches = Directory(directoryPath)
          .listSync(followLinks: false)
          .whereType<File>()
          .where(
            (file) => subtitleExtensions.contains(
              p.extension(file.path).replaceFirst('.', '').toLowerCase(),
            ),
          )
          .toList();
      if (matches.length == 1) return matches.first;
      for (final file in matches) {
        final stem = p.basenameWithoutExtension(file.path).toLowerCase();
        if (stem == base.toLowerCase() || stem.startsWith(base.toLowerCase())) {
          return file;
        }
      }
    } catch (_) {}
    return null;
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final folders = _visibleFolders;
    final files = _visibleFiles;
    final openFolder = _openFolderPath;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Column(
        children: [
          CustomTitleBar(onClose: () async {}),
          Expanded(
            child: DropTarget(
              onDragEntered: (_) => setState(() => _dragging = true),
              onDragExited: (_) => setState(() => _dragging = false),
              onDragDone: (details) async {
                setState(() => _dragging = false);
                await _addFiles(details.files.map((file) => file.path));
              },
              child: Stack(
                children: [
                  const Positioned.fill(child: LibraryBackground()),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
                    child: Column(
                      children: [
                        LibraryHeader(
                          title: openFolder == null
                              ? 'ALL VIDEOS'
                              : p.basename(openFolder).toUpperCase(),
                          count: openFolder == null
                              ? _allFiles.length
                              : (_folderFiles[openFolder]?.length ?? 0),
                          folderView: openFolder != null,
                          onBack: openFolder == null ? null : _closeFolder,
                          onAddFolder: _addFolder,
                          onAddVideo: _addVideo,
                          onSettings: _showSettings,
                        ),
                        const SizedBox(height: 16),
                        LibraryToolbar(
                          controller: _searchController,
                          sort: _sort,
                          gridView: _gridView,
                          onSort: (value) => setState(() => _sort = value),
                          onView: (value) => setState(() => _gridView = value),
                        ),
                        const SizedBox(height: 16),
                        Expanded(
                          child: _loading
                              ? const Center(child: CircularProgressIndicator())
                              : LibraryItems(
                                  folders: folders,
                                  files: files,
                                  folderCounts: _folderFiles.map(
                                    (key, value) => MapEntry(key, value.length),
                                  ),
                                  prepStates: _prepStates,
                                  keyOf: _key,
                                  gridView: _gridView,
                                  hasQuery: _searchController.text
                                      .trim()
                                      .isNotEmpty,
                                  lastPlayed: _lastPlayed,
                                  isStandalone: (path) => _library.filePaths
                                      .any((item) => _key(item) == _key(path)),
                                  onPlay: _play,
                                  onRebuild: _rebuildPrep,
                                  onShowLog: _showLog,
                                  onRemoveFile: _removeFile,
                                  onRemoveFolder: _removeFolder,
                                  onOpenFolder: _openFolder,
                                  onAddVideo: _addVideo,
                                ),
                        ),
                      ],
                    ),
                  ),
                  if (_dragging) const LibraryDropOverlay(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showSettings() async {
    await showDialog<void>(
      context: context,
      builder: (_) => LibrarySettingsDialog(
        initialThemeMode: _library.themeMode,
        initialSort: _sort,
        initialConfig: _library,
        onThemeChanged: (value) async {
          AppThemeController.setMode(value);
          await _save(_library.copyWith(themeMode: value));
        },
        onSortChanged: (value) => setState(() => _sort = value),
        onSaveSettings:
            ({
              required newVideoSuffix,
              required ffmpegPath,
              required whisperCppApiUrl,
              required deeplApiKey,
              required ttsApiUrl,
            }) async {
              await _save(
                _library.copyWith(
                  newVideoSuffix: newVideoSuffix,
                  ffmpegPath: ffmpegPath,
                  whisperCppApiUrl: whisperCppApiUrl,
                  deeplApiKey: deeplApiKey,
                  ttsApiUrl: ttsApiUrl,
                ),
              );
            },
      ),
    );
  }
}