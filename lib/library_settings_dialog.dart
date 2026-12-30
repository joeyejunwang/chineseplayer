import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'library_models.dart';
import 'media_library_store.dart';

class LibrarySettingsDialog extends StatefulWidget {
  const LibrarySettingsDialog({
    super.key,
    required this.initialThemeMode,
    required this.initialSort,
    required this.initialConfig,
    required this.onThemeChanged,
    required this.onSortChanged,
    required this.onSaveSettings,
  });

  final String initialThemeMode;
  final LibrarySort initialSort;
  final MediaLibrary initialConfig;
  final Future<void> Function(String value) onThemeChanged;
  final ValueChanged<LibrarySort> onSortChanged;
  final Future<void> Function({
    required String newVideoSuffix,
    required String ffmpegPath,
    required String whisperCppApiUrl,
    required String deeplApiKey,
    required String ttsApiUrl,
  })
  onSaveSettings;

  @override
  State<LibrarySettingsDialog> createState() => _LibrarySettingsDialogState();
}

class _LibrarySettingsDialogState extends State<LibrarySettingsDialog> {
  final _formKey = GlobalKey<FormState>();
  late String _themeMode;
  late LibrarySort _sort;
  late final TextEditingController _suffixController;
  late final TextEditingController _ffmpegController;
  late final TextEditingController _whisperUrlController;
  late final TextEditingController _deeplKeyController;
  late final TextEditingController _ttsUrlController;

  bool _saving = false;
  bool _showDeeplKey = false;

  bool _testingFfmpeg = false;
  String? _ffmpegStatus;
  bool _ffmpegOk = false;

  bool _testingWhisper = false;
  String? _whisperStatus;
  bool _whisperOk = false;

  bool _testingDeepl = false;
  String? _deeplStatus;
  bool _deeplOk = false;

  bool _testingTts = false;
  String? _ttsStatus;
  bool _ttsOk = false;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.initialThemeMode;
    _sort = widget.initialSort;
    _suffixController = TextEditingController(
      text: widget.initialConfig.newVideoSuffix.isEmpty
          ? 'new'
          : widget.initialConfig.newVideoSuffix,
    );
    _ffmpegController = TextEditingController(
      text: widget.initialConfig.ffmpegPath,
    );
    _whisperUrlController = TextEditingController(
      text: widget.initialConfig.whisperCppApiUrl,
    );
    _deeplKeyController = TextEditingController(
      text: widget.initialConfig.deeplApiKey,
    );
    _ttsUrlController = TextEditingController(
      text: widget.initialConfig.ttsApiUrl,
    );
  }

  @override
  void dispose() {
    _suffixController.dispose();
    _ffmpegController.dispose();
    _whisperUrlController.dispose();
    _deeplKeyController.dispose();
    _ttsUrlController.dispose();
    super.dispose();
  }

  Future<void> _testFfmpeg() async {
    final path = _ffmpegController.text.trim();
    if (path.isEmpty) {
      setState(() {
        _ffmpegOk = false;
        _ffmpegStatus = 'Enter an ffmpeg path first (e.g. ffmpeg).';
      });
      return;
    }
    setState(() {
      _testingFfmpeg = true;
      _ffmpegStatus = null;
    });
    try {
      final result = await Process.run(path, ['-version']);
      final firstLine = (result.stdout as String)
          .split(RegExp(r'\r?\n'))
          .firstWhere((line) => line.trim().isNotEmpty, orElse: () => '');
      if (!mounted) return;
      setState(() {
        _ffmpegOk = result.exitCode == 0;
        _ffmpegStatus = result.exitCode == 0
            ? (firstLine.isNotEmpty ? firstLine : 'FFmpeg is working.')
            : 'Exited with code ${result.exitCode}.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ffmpegOk = false;
        _ffmpegStatus = 'Failed to run ffmpeg: $e';
      });
    } finally {
      if (mounted) setState(() => _testingFfmpeg = false);
    }
  }

  Future<void> _testWhisper() async {
    final rawUrl = _whisperUrlController.text.trim();
    final uri = Uri.tryParse(rawUrl);
    if (rawUrl.isEmpty || uri == null || !uri.hasScheme || !uri.hasAuthority) {
      setState(() {
        _whisperOk = false;
        _whisperStatus = 'Enter a valid HTTP/HTTPS Whisper.cpp API URL.';
      });
      return;
    }
    setState(() {
      _testingWhisper = true;
      _whisperStatus = null;
    });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      await response.drain<void>();
      if (!mounted) return;
      final ok = response.statusCode >= 200 && response.statusCode < 400;
      setState(() {
        _whisperOk = ok;
        _whisperStatus = ok
            ? 'Connected (HTTP ${response.statusCode}).'
            : 'Server responded with HTTP ${response.statusCode}.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _whisperOk = false;
        _whisperStatus = 'Connection failed: $e';
      });
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _testingWhisper = false);
    }
  }

  Future<void> _testDeepl() async {
    final key = _deeplKeyController.text.trim();
    if (key.isEmpty) {
      setState(() {
        _deeplOk = false;
        _deeplStatus = 'Enter a DeepL API key first.';
      });
      return;
    }
    setState(() {
      _testingDeepl = true;
      _deeplStatus = null;
    });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final host = key.endsWith(':fx')
          ? 'api-free.deepl.com'
          : 'api.deepl.com';
      final request = await client.getUrl(Uri.https(host, '/v2/usage'));
      request.headers.set('Authorization', 'DeepL-Auth-Key $key');
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      await response.drain<void>();
      if (!mounted) return;
      setState(() {
        _deeplOk = response.statusCode == 200;
        _deeplStatus = response.statusCode == 200
            ? 'DeepL API key is valid.'
            : 'HTTP ${response.statusCode}: Check your API key.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _deeplOk = false;
        _deeplStatus = 'Connection failed: $e';
      });
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _testingDeepl = false);
    }
  }

  Future<void> _testTts() async {
    final rawUrl = _ttsUrlController.text.trim();
    final uri = Uri.tryParse(rawUrl);
    if (rawUrl.isEmpty || uri == null || !uri.hasScheme || !uri.hasAuthority) {
      setState(() {
        _ttsOk = false;
        _ttsStatus = 'Enter a valid HTTP/HTTPS TTS API URL.';
      });
      return;
    }
    setState(() {
      _testingTts = true;
      _ttsStatus = null;
    });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode({
          'model': 'kokoro',
          'input': 'Hello from Kokoro running on Ubuntu ARM.',
          'voice': 'af_bella',
          'response_format': 'wav',
        }),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final bytes = await response.fold<List<int>>(
        <int>[],
        (prev, chunk) => prev..addAll(chunk),
      );
      if (!mounted) return;
      final ok = response.statusCode == 200 && bytes.isNotEmpty;
      setState(() {
        _ttsOk = ok;
        _ttsStatus = ok
            ? 'TTS OK (HTTP 200, ${bytes.length} bytes received).'
            : 'Server responded with HTTP ${response.statusCode}.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ttsOk = false;
        _ttsStatus = 'Connection failed: $e';
      });
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _testingTts = false);
    }
  }

  Future<void> _saveSettings() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    final suffix = _suffixController.text.trim();
    await widget.onSaveSettings(
      newVideoSuffix: suffix.isEmpty ? 'new' : suffix,
      ffmpegPath: _ffmpegController.text.trim(),
      whisperCppApiUrl: _whisperUrlController.text.trim(),
      deeplApiKey: _deeplKeyController.text.trim(),
      ttsApiUrl: _ttsUrlController.text.trim(),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop();
  }

  Widget _statusLine(String? message, bool ok) {
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        message,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          color: ok
              ? const Color(0xFF4CAF50)
              : Theme.of(context).colorScheme.error,
        ),
      ),
    );
  }

  Widget _testButton({required bool loading, required VoidCallback onPressed}) {
    return SizedBox(
      height: 40,
      child: OutlinedButton(
        onPressed: loading ? null : onPressed,
        child: loading
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Test'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.settings_rounded, size: 22),
          SizedBox(width: 10),
          Text('Settings'),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Appearance',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'light',
                        icon: Icon(Icons.light_mode_rounded),
                        label: Text('Light'),
                      ),
                      ButtonSegment(
                        value: 'dark',
                        icon: Icon(Icons.dark_mode_rounded),
                        label: Text('Dark'),
                      ),
                    ],
                    selected: {_themeMode},
                    onSelectionChanged: (selection) {
                      final value = selection.first;
                      setState(() => _themeMode = value);
                      widget.onThemeChanged(value);
                    },
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<LibrarySort>(
                  initialValue: _sort,
                  decoration: const InputDecoration(
                    labelText: 'Sort order',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: LibrarySort.nameAscending,
                      child: Text('Name (A–Z)'),
                    ),
                    DropdownMenuItem(
                      value: LibrarySort.nameDescending,
                      child: Text('Name (Z–A)'),
                    ),
                    DropdownMenuItem(
                      value: LibrarySort.newest,
                      child: Text('Newest first'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _sort = value);
                    widget.onSortChanged(value);
                  },
                ),
                const SizedBox(height: 24),
                Text(
                  'Processing & APIs',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _suffixController,
                  decoration: const InputDecoration(
                    labelText: 'New video name suffix',
                    hintText: 'new',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _ffmpegController,
                        decoration: const InputDecoration(
                          labelText: 'FFmpeg path',
                          hintText: 'ffmpeg or C:\\path\\to\\ffmpeg.exe',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _testButton(
                      loading: _testingFfmpeg,
                      onPressed: _testFfmpeg,
                    ),
                  ],
                ),
                _statusLine(_ffmpegStatus, _ffmpegOk),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _whisperUrlController,
                        decoration: const InputDecoration(
                          labelText: 'Whisper.cpp API URL',
                          hintText: 'http://192.168.1.81:8011/health',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _testButton(
                      loading: _testingWhisper,
                      onPressed: _testWhisper,
                    ),
                  ],
                ),
                _statusLine(_whisperStatus, _whisperOk),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _deeplKeyController,
                        obscureText: !_showDeeplKey,
                        decoration: InputDecoration(
                          labelText: 'DeepL API key',
                          border: const OutlineInputBorder(),
                          isDense: true,
                          suffixIcon: IconButton(
                            tooltip: _showDeeplKey
                                ? 'Hide API key'
                                : 'Show API key',
                            onPressed: () =>
                                setState(() => _showDeeplKey = !_showDeeplKey),
                            icon: Icon(
                              _showDeeplKey
                                  ? Icons.visibility_off_rounded
                                  : Icons.visibility_rounded,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _testButton(loading: _testingDeepl, onPressed: _testDeepl),
                  ],
                ),
                _statusLine(_deeplStatus, _deeplOk),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _ttsUrlController,
                        decoration: const InputDecoration(
                          labelText: 'TTS API URL',
                          hintText: 'https://kokoro.yejun.wang/v1/audio/speech',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _testButton(loading: _testingTts, onPressed: _testTts),
                  ],
                ),
                _statusLine(_ttsStatus, _ttsOk),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _saveSettings,
          child: _saving
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}