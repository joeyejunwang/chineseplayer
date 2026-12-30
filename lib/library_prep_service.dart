import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'library_models.dart';
import 'media_library_store.dart';

class _VttCue {
  _VttCue({required this.header, required this.lines});

  final List<String> header; // optional cue number + timestamp line
  final List<String> lines; // subtitle text lines

  static int _parseTimeMs(String raw) {
    final match = RegExp(r'(\d{2}):(\d{2}):(\d{2})[.,](\d{3})').firstMatch(raw);
    if (match == null) return 0;
    final h = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);
    final s = int.parse(match.group(3)!);
    final ms = int.parse(match.group(4)!);
    return (((h * 60) + m) * 60 + s) * 1000 + ms;
  }

  String get _tsLine =>
      header.firstWhere((line) => line.contains('-->'), orElse: () => '');

  int get startMs {
    final parts = _tsLine.split('-->');
    if (parts.isEmpty) return 0;
    return _parseTimeMs(parts[0]);
  }

  int get endMs {
    final parts = _tsLine.split('-->');
    if (parts.length < 2) return startMs;
    return _parseTimeMs(parts[1]);
  }

  int get durationMs {
    final diff = endMs - startMs;
    return diff > 0 ? diff : 0;
  }
}

class LibraryPrepService {
  LibraryPrepService._();

  static String timestamp() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
  }

  static Uri? whisperInferenceUri(String rawUrl) {
    final raw = rawUrl.trim();
    if (raw.isEmpty) return null;
    final parsed = Uri.tryParse(raw);
    if (parsed == null || !parsed.hasScheme || !parsed.hasAuthority) {
      return null;
    }
    final path = parsed.path;
    if (path.endsWith('/inference')) return parsed;
    if (path.endsWith('/health')) {
      return parsed.replace(
        path: '${path.substring(0, path.length - '/health'.length)}/inference',
      );
    }
    final normalized = path.endsWith('/') ? path : '$path/';
    return parsed.replace(path: '${normalized}inference');
  }

  static List<_VttCue> _parseVtt(String content) {
    final normalized = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final blocks = normalized.split(RegExp(r'\n\s*\n'));
    final cues = <_VttCue>[];

    for (final rawBlock in blocks) {
      final block = rawBlock.trim();
      if (block.isEmpty || block.startsWith('WEBVTT')) continue;
      final lines = block.split('\n');
      final tsIndex = lines.indexWhere((line) => line.contains('-->'));
      if (tsIndex == -1) continue;

      final header = lines.sublist(0, tsIndex + 1);
      final textLines = lines
          .sublist(tsIndex + 1)
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (textLines.isEmpty) continue;

      cues.add(_VttCue(header: header, lines: textLines));
    }
    return cues;
  }

  /// Chains FFmpeg `atempo` filters (each strictly in [0.5, 2.0]) to achieve
  /// any positive [tempo] ratio without altering pitch.
  static String _buildAtempoFilter(double tempo) {
    final parts = <String>[];
    var remaining = tempo;
    while (remaining > 2.0) {
      parts.add('atempo=2.0');
      remaining /= 2.0;
    }
    while (remaining < 0.5) {
      parts.add('atempo=0.5');
      remaining /= 0.5;
    }
    parts.add('atempo=${remaining.toStringAsFixed(4)}');
    return parts.join(',');
  }

  /// Reads the duration (in seconds) of an audio file via `ffprobe` derived
  /// from [ffmpegPath]. Falls back to parsing `ffmpeg -i` stderr if needed.
  static Future<double?> _getAudioDurationSeconds({
    required String ffmpegPath,
    required String filePath,
  }) async {
    final ffprobe = ffmpegPath.replaceAll(
      RegExp(r'ffmpeg(\.exe)?$', caseSensitive: false),
      'ffprobe',
    );
    try {
      final res = await Process.run(ffprobe, [
        '-v', 'error',
        '-show_entries', 'format=duration',
        '-of', 'default=noprint_wrappers=1:nokey=1',
        filePath,
      ]);
      if (res.exitCode == 0) {
        final val = double.tryParse((res.stdout as String).trim());
        if (val != null && val > 0) return val;
      }
    } catch (_) {}

    // Fallback: parse "Duration: HH:MM:SS.xx" from ffmpeg -i
    try {
      final res = await Process.run(ffmpegPath, ['-i', filePath]);
      final match = RegExp(
        r'Duration:\s*(\d{2}):(\d{2}):(\d{2}(?:\.\d+)?)',
      ).firstMatch(res.stderr as String);
      if (match != null) {
        final h = int.parse(match.group(1)!);
        final m = int.parse(match.group(2)!);
        final s = double.parse(match.group(3)!);
        return h * 3600 + m * 60 + s;
      }
    } catch (_) {}
    return null;
  }

  static Future<List<String>> _translateBatchWithDeepL({
    required HttpClient client,
    required String apiKey,
    required List<String> texts,
  }) async {
    final host = apiKey.endsWith(':fx') ? 'api-free.deepl.com' : 'api.deepl.com';
    final uri = Uri.https(host, '/v2/translate');
    final request = await client.postUrl(uri);
    request.headers.set('Authorization', 'DeepL-Auth-Key $apiKey');
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'text': texts,
        'source_lang': 'ZH',
        'target_lang': 'EN',
      }),
    );

    final response = await request.close().timeout(
      const Duration(seconds: 30),
    );
    final body = await utf8.decoder.bind(response).join();

    if (response.statusCode != 200) {
      throw HttpException(
        'DeepL HTTP ${response.statusCode}: $body',
        uri: uri,
      );
    }

    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final translations = decoded['translations'] as List<dynamic>;
    return translations
        .map((item) => (item as Map<String, dynamic>)['text'] as String)
        .toList();
  }

  static Future<List<int>> _synthesizeWithKokoro({
    required HttpClient client,
    required Uri uri,
    required String text,
    String voice = 'af_bella',
    double speed = 1.0,
  }) async {
    final request = await client.postUrl(uri);
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'model': 'kokoro',
        'input': text,
        'voice': voice,
        'speed': speed,
        'response_format': 'wav',
      }),
    );

    final response = await request.close().timeout(
      const Duration(seconds: 45),
    );
    final bytes = await response.fold<List<int>>(
      <int>[],
      (prev, chunk) => prev..addAll(chunk),
    );

    if (response.statusCode != 200 || bytes.isEmpty) {
      throw HttpException(
        'Kokoro TTS HTTP ${response.statusCode} (${bytes.length} bytes)',
        uri: uri,
      );
    }
    return bytes;
  }

  static Future<void> runPipeline({
    required String path,
    required MediaLibrary config,
    required void Function(String message) onLog,
    required void Function(MediaPrepState state) onState,
    int? onlyStep,
  }) async {
    final total = prepStepLabels.length;
    bool shouldRun(int step) => onlyStep == null || onlyStep == step;

    onLog(
      onlyStep == null
          ? 'Pipeline started (All 6 steps) for: $path'
          : 'Pipeline started (Step $onlyStep only) for: $path',
    );

    final ffmpeg = config.ffmpegPath.trim().isEmpty
        ? 'ffmpeg'
        : config.ffmpegPath.trim();
    final basePath = path.replaceAll(RegExp(r'\.[^.]+$'), '');
    final ext = p.extension(path);
    final videoStem = p.basename(basePath);

    // Put all intermediate files inside <videoDir>/tmp/<videoStem>/
    final tmpDir = Directory(p.join(p.dirname(path), 'tmp', videoStem));
    if (!await tmpDir.exists()) {
      await tmpDir.create(recursive: true);
    }

    final wavPath = p.join(tmpDir.path, '$videoStem.wav');
    final vttPath = p.join(tmpDir.path, '$videoStem.vtt');
    final enVttPath = p.join(tmpDir.path, '$videoStem.en.vtt');
    final finalEnVttPath = '$basePath.en.vtt';
    final ttsDir = Directory(p.join(tmpDir.path, 'tts'));
    final ttsFitDir = Directory(p.join(tmpDir.path, 'tts_fit'));

    // ── Step 1: Convert video to 16 kHz mono WAV via ffmpeg ──
    if (shouldRun(1)) {
      onState(
        MediaPrepState(
          status: PrepStatus.processing,
          currentStep: 1,
          totalSteps: total,
          stepLabel: prepStepLabels[0],
        ),
      );

      final args = [
        '-y',
        '-i', path,
        '-ar', '16000',
        '-ac', '1',
        '-c:a', 'pcm_s16le',
        wavPath,
      ];
      onLog('Step 1/$total: $ffmpeg ${args.join(' ')}');

      try {
        final result = await Process.run(ffmpeg, args);
        final stderrText = (result.stderr as String).trim();
        if (stderrText.isNotEmpty) {
          final lines = stderrText.split(RegExp(r'\r?\n'));
          final tail = lines.length > 20
              ? lines.sublist(lines.length - 20)
              : lines;
          onLog(tail.join('\n'));
        }
        if (result.exitCode != 0) {
          onLog('ERROR: ffmpeg exited with code ${result.exitCode}');
          onState(
            MediaPrepState(
              status: PrepStatus.failed,
              currentStep: 1,
              totalSteps: total,
              stepLabel: 'FFmpeg failed (code ${result.exitCode})',
            ),
          );
          return;
        }
        onLog('Step 1/$total done -> $wavPath');
      } catch (e) {
        onLog('ERROR: Failed to launch ffmpeg: $e');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 1,
            totalSteps: total,
            stepLabel: 'FFmpeg error (see Log)',
          ),
        );
        return;
      }
    }

    // ── Step 2: Upload WAV to Whisper.cpp API and save .vtt ──
    String? vttContent;
    if (shouldRun(2)) {
      onState(
        MediaPrepState(
          status: PrepStatus.processing,
          currentStep: 2,
          totalSteps: total,
          stepLabel: prepStepLabels[1],
        ),
      );

      final whisperUri = whisperInferenceUri(config.whisperCppApiUrl);
      if (whisperUri == null) {
        onLog(
          'ERROR: Whisper.cpp API URL is not configured or invalid in Settings.',
        );
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 2,
            totalSteps: total,
            stepLabel: 'Whisper URL not set (see Log)',
          ),
        );
        return;
      }

      if (!await File(wavPath).exists()) {
        onLog('ERROR: Missing WAV file ($wavPath). Run Step 1 first.');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 2,
            totalSteps: total,
            stepLabel: 'Missing WAV (run Step 1)',
          ),
        );
        return;
      }

      onLog('Step 2/$total: POST $whisperUri -> $vttPath');

      final whisperClient = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final wavBytes = await File(wavPath).readAsBytes();
        final boundary =
            '----CamelliaBoundary${DateTime.now().millisecondsSinceEpoch}';
        final body = BytesBuilder(copy: false);

        void addField(String name, String value) {
          body
            ..add(utf8.encode('--$boundary\r\n'))
            ..add(
              utf8.encode('Content-Disposition: form-data; name="$name"\r\n\r\n'),
            )
            ..add(utf8.encode('$value\r\n'));
        }

        addField('language', 'zh');
        addField('response_format', 'vtt');

        body
          ..add(utf8.encode('--$boundary\r\n'))
          ..add(
            utf8.encode(
              'Content-Disposition: form-data; name="file"; '
              'filename="${p.basename(wavPath)}"\r\n'
              'Content-Type: audio/wav\r\n\r\n',
            ),
          )
          ..add(wavBytes)
          ..add(utf8.encode('\r\n--$boundary--\r\n'));

        final payload = body.takeBytes();
        final request = await whisperClient.postUrl(whisperUri);
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'multipart/form-data; boundary=$boundary',
        );
        request.contentLength = payload.length;
        request.add(payload);

        final response = await request.close().timeout(
          const Duration(minutes: 15),
        );
        vttContent = await utf8.decoder.bind(response).join();

        if (response.statusCode != 200) {
          onLog(
            'ERROR: Whisper API returned HTTP ${response.statusCode}: $vttContent',
          );
          onState(
            MediaPrepState(
              status: PrepStatus.failed,
              currentStep: 2,
              totalSteps: total,
              stepLabel: 'Whisper HTTP ${response.statusCode}',
            ),
          );
          return;
        }

        await File(vttPath).writeAsString(vttContent, encoding: utf8);
        onLog('Step 2/$total done -> $vttPath (${vttContent.length} chars)');
      } catch (e) {
        onLog('ERROR: Whisper API request failed: $e');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 2,
            totalSteps: total,
            stepLabel: 'Whisper error (see Log)',
          ),
        );
        return;
      } finally {
        whisperClient.close(force: true);
      }
    }

    // ── Step 3: Translate Chinese .vtt to English via DeepL ──
    List<_VttCue>? enCues;
    if (shouldRun(3)) {
      onState(
        MediaPrepState(
          status: PrepStatus.processing,
          currentStep: 3,
          totalSteps: total,
          stepLabel: prepStepLabels[2],
        ),
      );

      final deeplKey = config.deeplApiKey.trim();
      if (deeplKey.isEmpty) {
        onLog('ERROR: DeepL API key is not configured in Settings.');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 3,
            totalSteps: total,
            stepLabel: 'DeepL API key not set (see Log)',
          ),
        );
        return;
      }

      if (vttContent == null) {
        final vttFile = File(vttPath);
        if (!await vttFile.exists()) {
          onLog('ERROR: Missing VTT file ($vttPath). Run Step 2 first.');
          onState(
            MediaPrepState(
              status: PrepStatus.failed,
              currentStep: 3,
              totalSteps: total,
              stepLabel: 'Missing VTT (run Step 2)',
            ),
          );
          return;
        }
        vttContent = await vttFile.readAsString(encoding: utf8);
      }

      final cues = _parseVtt(vttContent);
      if (cues.isEmpty) {
        onLog('ERROR: No subtitle cues found in $vttPath');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 3,
            totalSteps: total,
            stepLabel: 'No cues in VTT (see Log)',
          ),
        );
        return;
      }

      onLog(
        'Step 3/$total: Translating ${cues.length} cues via DeepL -> $enVttPath',
      );

      final deeplClient = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      final translatedTexts = <String>[];
      try {
        const batchSize = 50;
        final sourceTexts = cues.map((c) => c.lines.join(' ')).toList();

        for (var i = 0; i < sourceTexts.length; i += batchSize) {
          final end = (i + batchSize < sourceTexts.length)
              ? i + batchSize
              : sourceTexts.length;
          final batch = sourceTexts.sublist(i, end);
          onLog('  DeepL batch ${i + 1}-$end / ${sourceTexts.length}');
          final result = await _translateBatchWithDeepL(
            client: deeplClient,
            apiKey: deeplKey,
            texts: batch,
          );
          translatedTexts.addAll(result);
        }

        final buffer = StringBuffer('WEBVTT\n\n');
        final builtCues = <_VttCue>[];
        for (var i = 0; i < cues.length; i++) {
          for (final headerLine in cues[i].header) {
            buffer.writeln(headerLine);
          }
          buffer.writeln(translatedTexts[i]);
          buffer.writeln();
          builtCues.add(
            _VttCue(header: cues[i].header, lines: [translatedTexts[i]]),
          );
        }

        await File(enVttPath).writeAsString(buffer.toString(), encoding: utf8);
        enCues = builtCues;
        onLog('Step 3/$total done -> $enVttPath (${cues.length} cues)');
      } catch (e) {
        onLog('ERROR: DeepL translation failed: $e');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 3,
            totalSteps: total,
            stepLabel: 'DeepL error (see Log)',
          ),
        );
        return;
      } finally {
        deeplClient.close(force: true);
      }
    }

    // Load translated cues from disk if needed by Step 4, 5, or 6
    if (enCues == null && (shouldRun(4) || shouldRun(5) || shouldRun(6))) {
      final enFile = File(enVttPath);
      if (!await enFile.exists()) {
        onLog('ERROR: Missing English VTT ($enVttPath). Run Step 3 first.');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: onlyStep ?? 4,
            totalSteps: total,
            stepLabel: 'Missing .en.vtt (run Step 3)',
          ),
        );
        return;
      }
      enCues = _parseVtt(await enFile.readAsString(encoding: utf8));
    }

    // ── Step 4: Generate English TTS audio via Kokoro API ──
    if (shouldRun(4)) {
      final ttsRawUrl = config.ttsApiUrl.trim();
      final ttsUri = Uri.tryParse(ttsRawUrl);
      if (ttsRawUrl.isEmpty ||
          ttsUri == null ||
          !ttsUri.hasScheme ||
          !ttsUri.hasAuthority) {
        onLog('ERROR: TTS API URL is not configured or invalid in Settings.');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 4,
            totalSteps: total,
            stepLabel: 'TTS URL not set (see Log)',
          ),
        );
        return;
      }

      onLog('Step 4/$total: POST $ttsUri -> ${ttsDir.path}');
      final ttsClient = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        if (!await ttsDir.exists()) {
          await ttsDir.create(recursive: true);
        }

        final cues = enCues!;
        for (var i = 0; i < cues.length; i++) {
          final text = cues[i].lines.join(' ').trim();
          if (text.isEmpty) continue;

          final indexLabel = '${i + 1}'.padLeft(4, '0');
          final outFile = File(p.join(ttsDir.path, '$indexLabel.wav'));

          onState(
            MediaPrepState(
              status: PrepStatus.processing,
              currentStep: 4,
              totalSteps: total,
              stepLabel: 'Generating TTS ${i + 1}/${cues.length} (Kokoro)...',
            ),
          );

          final wavBytes = await _synthesizeWithKokoro(
            client: ttsClient,
            uri: ttsUri,
            text: text,
          );
          await outFile.writeAsBytes(wavBytes, flush: true);
          onLog(
            '  TTS [$indexLabel] ${wavBytes.length} bytes -> ${outFile.path}',
          );
        }

        onLog('Step 4/$total done -> ${ttsDir.path} (${cues.length} clips)');
      } catch (e) {
        onLog('ERROR: Kokoro TTS generation failed: $e');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 4,
            totalSteps: total,
            stepLabel: 'TTS error (see Log)',
          ),
        );
        return;
      } finally {
        ttsClient.close(force: true);
      }
    }

    // ── Step 5: Generate speed=0.9 WAV & stretch/compress via ffmpeg atempo ──
    if (shouldRun(5)) {
      final ttsRawUrl = config.ttsApiUrl.trim();
      final ttsUri = Uri.tryParse(ttsRawUrl);
      if (ttsRawUrl.isEmpty ||
          ttsUri == null ||
          !ttsUri.hasScheme ||
          !ttsUri.hasAuthority) {
        onLog('ERROR: TTS API URL is not configured or invalid in Settings.');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 5,
            totalSteps: total,
            stepLabel: 'TTS URL not set (see Log)',
          ),
        );
        return;
      }

      onLog(
        'Step 5/$total: Generating speed=0.9 WAV & fitting to VTT durations via atempo -> ${ttsFitDir.path}',
      );
      final ttsClient = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        if (!await ttsDir.exists()) {
          await ttsDir.create(recursive: true);
        }
        if (!await ttsFitDir.exists()) {
          await ttsFitDir.create(recursive: true);
        }

        final cues = enCues!;
        for (var i = 0; i < cues.length; i++) {
          final text = cues[i].lines.join(' ').trim();
          if (text.isEmpty) continue;

          final indexLabel = '${i + 1}'.padLeft(4, '0');
          final rawWav = File(p.join(ttsDir.path, '${indexLabel}_s09.wav'));
          final fitWav = File(p.join(ttsFitDir.path, '$indexLabel.wav'));
          final targetSec = cues[i].durationMs / 1000.0;

          onState(
            MediaPrepState(
              status: PrepStatus.processing,
              currentStep: 5,
              totalSteps: total,
              stepLabel:
                  'Fitting TTS ${i + 1}/${cues.length} (speed=0.9 + atempo)...',
            ),
          );

          // 1. Generate WAV at speed=0.9
          final wavBytes = await _synthesizeWithKokoro(
            client: ttsClient,
            uri: ttsUri,
            text: text,
            speed: 0.9,
          );
          await rawWav.writeAsBytes(wavBytes, flush: true);

          // 2. Measure actual WAV duration and compute atempo ratio
          final actualSec = await _getAudioDurationSeconds(
            ffmpegPath: ffmpeg,
            filePath: rawWav.path,
          );

          if (actualSec == null || actualSec <= 0 || targetSec <= 0) {
            await rawWav.copy(fitWav.path);
            onLog(
              '  Fit [$indexLabel] copied as-is (actual=$actualSec, target=$targetSec)',
            );
            continue;
          }

          final tempo = actualSec / targetSec;
          final filter = _buildAtempoFilter(tempo);
          onLog(
            '  Fit [$indexLabel] actual=${actualSec.toStringAsFixed(2)}s '
            '-> target=${targetSec.toStringAsFixed(2)}s ($filter)',
          );

          final fitArgs = [
            '-y',
            '-i', rawWav.path,
            '-filter:a', filter,
            '-ar', '24000',
            '-ac', '1',
            fitWav.path,
          ];
          final fitResult = await Process.run(ffmpeg, fitArgs);
          if (fitResult.exitCode != 0) {
            throw Exception(
              'ffmpeg atempo failed for $indexLabel (code ${fitResult.exitCode}): '
              '${fitResult.stderr}',
            );
          }
        }

        onLog('Step 5/$total done -> ${ttsFitDir.path}');
      } catch (e) {
        onLog('ERROR: Step 5 (speed=0.9 + atempo) failed: $e');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 5,
            totalSteps: total,
            stepLabel: 'Step 5 error (see Log)',
          ),
        );
        return;
      } finally {
        ttsClient.close(force: true);
      }
    }

    // ── Step 6: Replace audio track with fitted TTS clips via ffmpeg ──
    if (shouldRun(6)) {
      onState(
        MediaPrepState(
          status: PrepStatus.processing,
          currentStep: 6,
          totalSteps: total,
          stepLabel: prepStepLabels[5],
        ),
      );

      final cues = enCues!;
      final ttsClips = <({File file, int startMs})>[];
      for (var i = 0; i < cues.length; i++) {
        final indexLabel = '${i + 1}'.padLeft(4, '0');
        // Prefer Step 5 time-fitted clips; fall back to Step 4 raw clips.
        final fitFile = File(p.join(ttsFitDir.path, '$indexLabel.wav'));
        final rawFile = File(p.join(ttsDir.path, '$indexLabel.wav'));
        final chosen = await fitFile.exists() ? fitFile : rawFile;
        if (await chosen.exists()) {
          ttsClips.add((file: chosen, startMs: cues[i].startMs));
        }
      }

      if (ttsClips.isEmpty) {
        onLog('ERROR: No TTS WAV clips found in ${ttsFitDir.path} or ${ttsDir.path}.');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 6,
            totalSteps: total,
            stepLabel: 'No TTS clips (run Step 4/5)',
          ),
        );
        return;
      }

      final suffix = config.newVideoSuffix.trim().isEmpty
          ? 'new'
          : config.newVideoSuffix.trim();
      final outVideoPath = '${basePath}_$suffix$ext';
      onLog(
        'Step 6/$total: Replacing audio with ${ttsClips.length} TTS clips -> $outVideoPath',
      );

      try {
        final mergeArgs = <String>['-y', '-i', path];
        for (final clip in ttsClips) {
          mergeArgs.addAll(['-i', clip.file.path]);
        }

        // Build ONLY the new TTS audio track (drops original audio track)
        final filterParts = <String>[];
        final mixLabels = <String>[];
        for (var i = 0; i < ttsClips.length; i++) {
          final inputIndex = i + 1;
          final delayMs = ttsClips[i].startMs;
          final label = '[t$i]';
          filterParts.add('[$inputIndex:a]adelay=$delayMs|$delayMs$label');
          mixLabels.add(label);
        }

        if (mixLabels.length == 1) {
          filterParts.add('${mixLabels.first}anull[aout]');
        } else {
          filterParts.add(
            '${mixLabels.join()}amix=inputs=${mixLabels.length}:duration=longest:normalize=0[aout]',
          );
        }

        mergeArgs.addAll([
          '-filter_complex', filterParts.join(';'),
          '-map', '0:v:0', // keep video from original file
          '-map', '[aout]', // use ONLY the new TTS audio
          '-c:v', 'copy',
          '-c:a', 'aac',
          '-b:a', '192k',
          '-shortest', // stop at the end of the video
          outVideoPath,
        ]);

        final result = await Process.run(ffmpeg, mergeArgs);
        final stderrText = (result.stderr as String).trim();
        if (stderrText.isNotEmpty) {
          final lines = stderrText.split(RegExp(r'\r?\n'));
          final tail = lines.length > 20
              ? lines.sublist(lines.length - 20)
              : lines;
          onLog(tail.join('\n'));
        }
        if (result.exitCode != 0) {
          onLog('ERROR: ffmpeg merge exited with code ${result.exitCode}');
          onState(
            MediaPrepState(
              status: PrepStatus.failed,
              currentStep: 6,
              totalSteps: total,
              stepLabel: 'FFmpeg merge failed (code ${result.exitCode})',
            ),
          );
          return;
        }
        onLog('Step 6/$total done -> $outVideoPath');

        // Preserve the final .en.vtt next to the video for playback
        final tmpEnVtt = File(enVttPath);
        if (await tmpEnVtt.exists()) {
          await tmpEnVtt.copy(finalEnVttPath);
          onLog('Saved English subtitles -> $finalEnVttPath');
        }

        // Delete all intermediate files after a full pipeline run
        if (onlyStep == null && await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
          onLog('Cleaned up intermediate folder: ${tmpDir.path}');
        }
      } catch (e) {
        onLog('ERROR: Failed to merge TTS audio: $e');
        onState(
          MediaPrepState(
            status: PrepStatus.failed,
            currentStep: 6,
            totalSteps: total,
            stepLabel: 'Merge error (see Log)',
          ),
        );
        return;
      }
    }

    onLog(
      onlyStep == null
          ? 'All 6 steps finished. Ready to play.'
          : 'Step $onlyStep finished.',
    );
    onState(
      MediaPrepState(
        status: PrepStatus.ready,
        currentStep: onlyStep ?? total,
        totalSteps: total,
        stepLabel: 'Ready',
      ),
    );
  }

  static Future<void> showLogDialog(
    BuildContext context, {
    required String path,
    required List<String> logs,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Log — ${p.basename(path)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        content: SizedBox(
          width: 560,
          height: 360,
          child: logs.isEmpty
              ? const Center(child: Text('No log entries yet.'))
              : SingleChildScrollView(
                  child: SelectableText(
                    logs.join('\n'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}