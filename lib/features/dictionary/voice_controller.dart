import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// The voice UI states ported from Kuber's `QuickAddVoiceController`.
enum VoiceState { idle, listening, processing, error, micOff, micBlocked }

enum MicPermission { granted, denied, permanentlyDenied }

/// Owns the on-device speech engine and exposes granular [ValueNotifier]s so
/// the waveform, transcript and overlay rebuild independently.
class VoiceSearchController {
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _initialized = false;

  final ValueNotifier<VoiceState> state = ValueNotifier<VoiceState>(VoiceState.idle);
  final ValueNotifier<double> amplitude = ValueNotifier<double>(0);
  final ValueNotifier<String> transcript = ValueNotifier<String>('');
  final ValueNotifier<String?> errorMessage = ValueNotifier<String?>(null);

  Future<MicPermission> checkPermission() => _map(Permission.microphone.status);

  Future<MicPermission> requestPermission() => _map(Permission.microphone.request());

  Future<MicPermission> _map(Future<PermissionStatus> future) async {
    final PermissionStatus status = await future;
    if (status.isGranted || status.isLimited) return MicPermission.granted;
    if (status.isPermanentlyDenied || status.isRestricted) {
      return MicPermission.permanentlyDenied;
    }
    return MicPermission.denied;
  }

  void showPermission(MicPermission perm) {
    if (perm == MicPermission.granted) return;
    state.value = perm == MicPermission.permanentlyDenied
        ? VoiceState.micBlocked
        : VoiceState.micOff;
  }

  bool get isUnavailable => errorMessage.value == 'unavailable';

  Future<bool> start({required void Function(String text) onTranscript}) async {
    if (!_initialized) {
      _initialized = await _speech.initialize(
        onStatus: _onStatus,
        onError: (e) {
          errorMessage.value = e.errorMsg;
          state.value = VoiceState.error;
        },
        debugLogging: false,
      );
    }
    if (!_initialized) {
      errorMessage.value = 'unavailable';
      state.value = VoiceState.error;
      return false;
    }

    transcript.value = '';
    errorMessage.value = null;
    amplitude.value = 0;
    state.value = VoiceState.listening;

    await _speech.listen(
      onResult: (r) {
        transcript.value = r.recognizedWords;
        onTranscript(r.recognizedWords);
      },
      onSoundLevelChange: (double level) {
        amplitude.value = ((level + 2) / 12).clamp(0.0, 1.0);
      },
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        listenMode: stt.ListenMode.search,
        pauseFor: const Duration(milliseconds: 2200),
        listenFor: const Duration(seconds: 20),
      ),
    );
    return true;
  }

  void _onStatus(String status) {
    switch (status) {
      case 'notListening':
        if (state.value == VoiceState.listening) {
          state.value = VoiceState.processing;
        }
      case 'done':
        if (state.value == VoiceState.error) return;
        if (transcript.value.trim().isEmpty) {
          errorMessage.value = 'no_speech';
          state.value = VoiceState.error;
        } else {
          amplitude.value = 0;
          state.value = VoiceState.idle;
        }
    }
  }

  Future<void> stop() async {
    if (state.value == VoiceState.listening) {
      state.value = VoiceState.processing;
    }
    await _speech.stop();
  }

  Future<void> cancel() async {
    await _speech.cancel();
    reset();
  }

  void reset() {
    state.value = VoiceState.idle;
    transcript.value = '';
    amplitude.value = 0;
    errorMessage.value = null;
  }

  void dispose() {
    _speech.cancel();
    state.dispose();
    amplitude.dispose();
    transcript.dispose();
    errorMessage.dispose();
  }
}
