import 'dart:async';
import 'dart:typed_data';

import 'package:qvac/qvac.dart';

import 'connection.dart';
import 'feature_controller.dart';

/// Text to speech, on this device or on a QVAC server. The audio ends up in
/// [speech]; [wav] is that audio as a WAV file for any audio player.
class QvacVoiceOutController extends QvacFeatureController {
  QvacVoiceOutController(super.connection, {this.voice});

  /// The voice: a baked voice such as Supertonic's `F1` on device, or a voice
  /// name the server knows. Null keeps the model's (or server's) default.
  String? voice;

  @override
  String get modelType => ModelType.tts;

  /// The last finished speech.
  Speech? speech;
  bool speaking = false;

  /// Seconds of audio made so far by the current [speak] call, on device.
  double secondsSoFar = 0;
  StreamSubscription<SpeechChunk>? _sub;

  /// Speaks [text]. On device the audio is made in pieces ([secondsSoFar]
  /// grows); through a server it arrives whole.
  Future<void> speak(String text) async {
    final id = modelId;
    if (id == null || speaking || busy || text.trim().isEmpty) return;
    error = null;
    speech = null;
    secondsSoFar = 0;
    speaking = true;
    notifyListeners();
    try {
      switch (connection) {
        case OnDeviceConnection(:final client):
          final run = client.textToSpeech(modelId: id, text: text, voice: voice);
          _sub = run.listen((chunk) {
            final rate = chunk.sampleRate;
            if (rate != null && rate > 0) secondsSoFar += chunk.samples.length / rate;
            notifyListeners();
          }, onError: (Object _) {}); // the result carries the same error
          speech = await run.result;
        case ServerConnection(:final server):
          speech = await server.speech(model: id, input: text, voice: voice);
      }
    } on Object catch (e) {
      if (!isCancelled(e)) error = plainError(e);
    } finally {
      _sub = null;
      speaking = false;
      notifyListeners();
    }
  }

  /// Stops speech being made on device; what was made is dropped.
  @override
  Future<void> stop() async {
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }

  /// [speech] as a 16-bit mono WAV file.
  Uint8List? get wav => speech?.toWav();

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
