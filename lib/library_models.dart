const mediaExtensions = [
  'mp3',
  'aac',
  'wav',
  'mp4',
  'm4v',
  'mkv',
  'webm',
  'mov',
  'avi',
  'wmv',
];

const subtitleExtensions = ['srt', 'vtt', 'ass', 'ssa'];

enum LibrarySort { nameAscending, nameDescending, newest }

enum PrepStatus { processing, ready, failed }

class MediaPrepState {
  const MediaPrepState({
    required this.status,
    required this.currentStep,
    required this.totalSteps,
    required this.stepLabel,
  });

  final PrepStatus status;
  final int currentStep; // 1-based while processing
  final int totalSteps;
  final String stepLabel;

  bool get isReady => status == PrepStatus.ready;
}

const prepStepLabels = [
  'Converting video to WAV (ffmpeg)...',
  'Extracting VTT subtitles (Whisper.cpp)...',
  'Translating subtitles (DeepL ZH -> EN)...',
  'Generating English TTS (Kokoro)...',
  'Time-stretching TTS to VTT durations (atempo)...',
  'Replacing audio track with TTS (ffmpeg)...',
];