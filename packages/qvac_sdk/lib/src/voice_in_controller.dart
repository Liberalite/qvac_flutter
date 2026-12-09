import 'dart:async';
import 'dart:typed_data';

import 'package:qvac/qvac.dart';

import 'connection.dart';
import 'feature_controller.dart';

/// Speech to text: live from a microphone, or from a recording, on this
/// device or on a QVAC server.
///
/// [listen] takes 16-bit mono PCM at [sampleRate], the format microphone
/// plugins such as `record` give. On device the text arrives while the audio
/// flows. Through a server the audio is sent as one WAV file when the audio
/// stream ends, since `qvac serve` transcribes whole files.
class QvacVoiceInController extends QvacFeatureController {
  QvacVoiceInController(super.connection, {this.sampleRate = 16000});

  /// Samples per second of the PCM [listen] takes. Whisper wants 16000.
  final int sampleRate;

  @override
  String get modelType => ModelType.whisper;

  /// [listen]'s format, and the voice detector live Whisper needs to cut the
  /// audio into speech (`VAD_SILERO_5_1_2`, 0.9 MB, fetched on first load).
  @override
  Map<String, Object?> get defaultModelConfig => {
    'audioFormat': 's16le',
    'vadModelSrc': QvacModels.VAD_SILERO_5_1_2.src,
  };

  /// Everything heard so far.
  String transcript = '';
  bool listening = false;
  StreamSubscription<Object?>? _sub;

  /// Streams [audio] to the model and appends what it hears to [transcript]
  /// until the audio ends or [stop] is called.
  Future<void> listen(Stream<List<int>> audio) async {
    final id = modelId;
    if (id == null || listening || busy) return;
    error = null;
    listening = true;
    notifyListeners();
    final done = Completer<void>();
    void finish([Object? e]) {
      if (e != null && !isCancelled(e)) error = plainError(e);
      if (!done.isCompleted) done.complete();
    }

    void heard(String text) {
      transcript += text;
      notifyListeners();
    }

    switch (connection) {
      case OnDeviceConnection(:final client):
        _sub = client.transcribeStream(modelId: id, audio: audio).listen(heard, onError: finish, onDone: finish);
      case ServerConnection(:final server):
        final pcm = BytesBuilder(copy: false);
        _sub = audio.listen(
          pcm.add,
          onError: finish,
          onDone: () async {
            try {
              heard(await server.transcriptions(model: id, audio: wavBytes(_samples(pcm.takeBytes()), sampleRate)));
              finish();
            } on Object catch (e) {
              finish(e);
            }
          },
        );
    }
    await done.future;
    _sub = null;
    listening = false;
    notifyListeners();
  }

  /// Stops listening. On device the worker stops at once; through a server
  /// the audio gathered so far is dropped.
  @override
  Future<void> stop() async {
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
    if (listening) {
      listening = false;
      notifyListeners();
    }
  }

  /// Transcribes one recording ([audio] is a WAV file's bytes) and appends
  /// the text to [transcript].
  Future<void> transcribeRecording(List<int> audio) => run(() async {
    final id = modelId;
    if (id == null) throw const QvacException('Load a speech model first.', code: 'NO_MODEL');
    final text = switch (connection) {
      OnDeviceConnection(:final client) => (await client.transcribe(
        modelId: id,
        audioChunk: QvacMedia.bytes(audio),
      )).text,
      ServerConnection(:final server) => await server.transcriptions(model: id, audio: audio),
    };
    transcript += text;
  });

  void clear() {
    transcript = '';
    error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  static Int16List _samples(Uint8List bytes) =>
      Int16List.sublistView(Uint8List.fromList(bytes.sublist(0, bytes.length - bytes.length % 2)));
}
