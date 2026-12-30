import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// The folders and individual media files shown on the desktop home screen.
class MediaLibrary {
  const MediaLibrary({
    this.folderPaths = const [],
    this.filePaths = const [],
    this.themeMode = 'dark',
    this.newVideoSuffix = 'new',
    this.ffmpegPath = '',
    this.whisperCppApiUrl = '',
    this.deeplApiKey = '',
    this.ttsApiUrl = '',
  });

  final List<String> folderPaths;
  final List<String> filePaths;
  final String themeMode;
  final String newVideoSuffix;
  final String ffmpegPath;
  final String whisperCppApiUrl;
  final String deeplApiKey;
  final String ttsApiUrl;

  Map<String, dynamic> toJson() => {
    'folders': folderPaths,
    'files': filePaths,
    'theme_mode': themeMode,
    'new_video_suffix': newVideoSuffix,
    'ffmpeg_path': ffmpegPath,
    'whisper_cpp_api_url': whisperCppApiUrl,
    'deepl_api_key': deeplApiKey,
    'tts_api_url': ttsApiUrl,
  };

  factory MediaLibrary.fromJson(Map<String, dynamic> json) {
    final suffix = _string(json['new_video_suffix']);
    return MediaLibrary(
      folderPaths: _stringList(json['folders']),
      filePaths: _stringList(json['files']),
      themeMode: _themeMode(json['theme_mode']),
      newVideoSuffix: suffix.isEmpty ? 'new' : suffix,
      ffmpegPath: _string(json['ffmpeg_path']),
      whisperCppApiUrl: _string(json['whisper_cpp_api_url']),
      deeplApiKey: _setting(json, 'deepl_api_key', 'DEEPL_API_KEY'),
      ttsApiUrl: _string(json['tts_api_url']),
    );
  }

  MediaLibrary copyWith({
    List<String>? folderPaths,
    List<String>? filePaths,
    String? themeMode,
    String? newVideoSuffix,
    String? ffmpegPath,
    String? whisperCppApiUrl,
    String? deeplApiKey,
    String? ttsApiUrl,
  }) => MediaLibrary(
    folderPaths: folderPaths ?? this.folderPaths,
    filePaths: filePaths ?? this.filePaths,
    themeMode: themeMode ?? this.themeMode,
    newVideoSuffix: newVideoSuffix ?? this.newVideoSuffix,
    ffmpegPath: ffmpegPath ?? this.ffmpegPath,
    whisperCppApiUrl: whisperCppApiUrl ?? this.whisperCppApiUrl,
    deeplApiKey: deeplApiKey ?? this.deeplApiKey,
    ttsApiUrl: ttsApiUrl ?? this.ttsApiUrl,
  );

  static List<String> _stringList(Object? value) {
    if (value is! List) return const [];
    return value.whereType<String>().toList(growable: false);
  }

  static String _string(Object? value) => value is String ? value.trim() : '';

  static String _themeMode(Object? value) =>
      _string(value) == 'light' ? 'light' : 'dark';

  static String _setting(
    Map<String, dynamic> json,
    String jsonKey,
    String environmentKey,
  ) {
    final stored = _string(json[jsonKey]);
    if (stored.isNotEmpty) return stored;
    return Platform.environment[environmentKey]?.trim() ?? '';
  }
}

/// Persists the library selection in the platform application-support folder.
class MediaLibraryStore {
  MediaLibraryStore._();

  static Future<File> get _file async {
    final directory = await getApplicationSupportDirectory();
    if (!await directory.exists()) await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}media_library.json');
  }

  static Future<MediaLibrary> read() async {
    try {
      final file = await _file;
      if (!await file.exists()) return const MediaLibrary();
      final contents = await file.readAsString();
      if (contents.trim().isEmpty) return const MediaLibrary();
      return MediaLibrary.fromJson(
        jsonDecode(contents) as Map<String, dynamic>,
      );
    } catch (_) {
      return const MediaLibrary();
    }
  }

  static Future<void> write(MediaLibrary library) async {
    try {
      final file = await _file;
      await file.writeAsString(jsonEncode(library.toJson()));
    } catch (_) {
      // The library is a convenience index; media playback still works when
      // persistence is unavailable.
    }
  }
}