import 'generated/contract.g.dart' show qvacErrorCodes;

/// An error from QVAC: one the worker reported in its `{"type": "error"}`
/// envelope, or one this client raised (worker missing, failed to start).
///
/// [message] is written for people: what happened, then what to do next, in
/// plain words and with no codes. Apps branch on [code]; the raw data (the
/// worker's own words, HTTP status, exit code, ...) is in [details].
class QvacException implements Exception {
  const QvacException(this.message, {this.code, this.name, this.details = const {}});

  /// An error whose [message] is the plain sentence for [code] (see
  /// [plainErrorMessage]), or [fallback] when there is none.
  factory QvacException.plain(String code, {Map<String, Object?> details = const {}, String? fallback}) =>
      QvacException(plainErrorMessage(code) ?? fallback ?? _unknown, code: code, details: details);

  /// Rebuilds the worker's error envelope. [code] becomes the error's name in
  /// the contract (`MODEL_LOAD_FAILED`, not 52200) when it is known, and
  /// [message] its plain sentence; [details] keeps every field the worker sent,
  /// its own message included.
  factory QvacException.fromEnvelope(Map<String, Object?> envelope) {
    final raw = envelope['code'];
    final name = envelope['name'];
    final code = raw is num ? workerErrorName(raw.toInt()) ?? '$raw' : raw?.toString();
    final own = envelope['message'];
    return QvacException(
      plainErrorMessage(code) ?? (own is String && own.isNotEmpty ? 'QVAC could not finish this: $own' : _unknown),
      code: code,
      name: name is String ? name : null,
      details: envelope,
    );
  }

  final String message;

  /// What went wrong, for code to branch on: a name from
  /// `contract/<version>/error-codes.json` or one this client uses.
  final String? code;

  /// The worker's error class name, such as `ModelLoadFailedError`.
  final String? name;
  final Map<String, Object?> details;

  @override
  String toString() {
    final own = details['message'];
    return 'QvacException(${code ?? name ?? 'error'}): $message'
        '${own is String && own != message ? ' [worker: $own]' : ''}';
  }
}

/// The worker could not be started or stopped answering.
class QvacWorkerException extends QvacException {
  const QvacWorkerException(super.message, {super.code, super.details, this.exitCode, this.output = ''});

  /// An error whose [message] is the plain sentence for [code].
  factory QvacWorkerException.plain(
    String code, {
    Map<String, Object?> details = const {},
    int? exitCode,
    String output = '',
  }) => QvacWorkerException(
    plainErrorMessage(code) ?? _unknown,
    code: code,
    details: details,
    exitCode: exitCode,
    output: output,
  );

  final int? exitCode;

  /// The last lines the worker printed, for diagnosis.
  final String output;

  @override
  String toString() =>
      'QvacWorkerException(${code ?? 'worker'}${exitCode == null ? '' : ', exit $exitCode'}): $message'
      '${details.isEmpty ? '' : ' $details'}'
      '${output.isEmpty ? '' : '\n--- worker output ---\n$output'}';
}

const _unknown = 'QVAC could not finish this. Try again; if it keeps failing, restart the app.';

/// The name of the worker's numeric error [code], such as `MODEL_LOAD_FAILED`
/// for 52200, from the contract; null when unknown.
String? workerErrorName(int code) {
  for (final group in qvacErrorCodes.values) {
    for (final MapEntry(:key, :value) in group.entries) {
      if (value == code) return key;
    }
  }
  return null;
}

/// The plain sentence for an error [code]: what happened, then what to do
/// next. Null for a code with no sentence of its own.
String? plainErrorMessage(String? code) => _plain[code];

const _downloadFailed = 'The model download failed. Check the internet connection and try again.';
const _wrongModel = 'This model cannot do that. Load a model made for this task.';
const _tooBig = 'This model needs more memory than this device has free. Choose a smaller model or close other apps.';
const _unreadable =
    'QVAC sent an answer this app does not understand. Update the app or the QVAC runtime so their versions match.';
const _startStopped = 'On-device AI stopped while starting. Close the app fully, open it again and try again.';

const _plain = <String, String>{
  // Models: finding, downloading, loading.
  'MODEL_NOT_FOUND': 'That model is not in the QVAC model list. Check its name and try again.',
  'QVAC_MODEL_REGISTRY_MODEL_NOT_FOUND': 'That model is not in the QVAC model list. Check its name and try again.',
  'MODEL_FILE_NOT_FOUND': 'The model file was not found. Check the path, or download the model again.',
  'MODEL_FILE_NOT_FOUND_IN_DIR': 'The model file was not found. Check the path, or download the model again.',
  'MODEL_FILE_LOCATE_FAILED': 'The model file was not found. Check the path, or download the model again.',
  'FILE_NOT_FOUND': 'A file this needs was not found. Check the path and try again.',
  'MODEL_LOAD_FAILED':
      'The model could not be loaded. Check that the file is a model QVAC supports, or try a smaller one.',
  'MODEL_NOT_LOADED': 'No model is loaded for this. Load a model first.',
  'MODEL_TYPE_MISMATCH': _wrongModel,
  'MODEL_OPERATION_NOT_SUPPORTED': _wrongModel,
  'UNKNOWN_MODEL_TYPE': _wrongModel,
  'MODEL_FIT_REFUSED': _tooBig,
  'MODEL_FIT_REJECTED':
      'QVAC could not check whether this model fits in memory. Loading it may still work; '
      'to check it first, ask with the config it loads with.',
  'MODEL_DOES_NOT_FIT': _tooBig,
  'DOWNLOAD_FAILED': _downloadFailed,
  'REGISTRY_DOWNLOAD_FAILED': _downloadFailed,
  'HYPERDRIVE_DOWNLOAD_FAILED': _downloadFailed,
  'DOWNLOAD_ASSET_FAILED': _downloadFailed,
  'PARTIAL_DOWNLOAD_OFFLINE': 'The model download stopped because this device went offline. Connect and try again.',
  'CHECKSUM_VALIDATION_FAILED': 'The downloaded model was damaged, so it was not used. Download it again.',
  'REGISTRY_QUERY_FAILED': 'The QVAC model list could not be read. Check the internet connection and try again.',
  'QVAC_MODEL_REGISTRY_QUERY_FAILED':
      'The QVAC model list could not be read. Check the internet connection and try again.',
  'CONTEXT_OVERFLOW':
      'The conversation is too long for this model. Start a new chat, or load the model with more context.',
  // Speech and search.
  'VAD_MODEL_REQUIRED':
      'Live speech needs a voice detector. Load the speech model together with a voice detector model.',
  'TRANSCRIPTION_FAILED':
      'The speech could not be turned into text. Check that the audio is 16 kHz mono, then try again.',
  // Shared by speech and music models (measured 2026-12-10: ACE-Step sends it
  // for a WAV file's bytes), so the sentence names both.
  'INVALID_AUDIO_INPUT':
      'The model cannot read this audio in the form it was sent. Speech models take 16 kHz mono audio; '
      'music models take an audio file, or 48 kHz stereo samples.',
  'INVALID_AUDIO_CHUNK_TYPE': 'The speech model cannot read this audio. Send 16 kHz mono audio and try again.',
  'TEXT_TO_SPEECH_FAILED': 'The text could not be turned into speech. Try again, or load the voice model again.',
  'TEXT_TO_SPEECH_STREAM_FAILED': 'The text could not be turned into speech. Try again, or load the voice model again.',
  'TTS_REFERENCE_AUDIO_REQUIRED': 'This voice model needs a sample of the voice to copy. Add one and try again.',
  'TTS_FAILED': 'The text could not be turned into speech. Try again, or load the voice model again.',
  'TRANSLATION_FAILED': 'The text could not be translated. Check that a translation model is loaded and try again.',
  'OCR_FAILED': 'The text in the image could not be read. Try a clearer image.',
  'DIFFUSION_FAILED': 'The image could not be made. Try again, or ask for a smaller size.',
  'COMPLETION_FAILED': 'The model could not finish its answer. Try again.',
  'EMBED_FAILED': 'The text could not be prepared for search. Check that a search model is loaded and try again.',
  'CANCELLED': 'Stopped.',
  'INFERENCE_CANCELLED': 'Stopped.',
  'DOWNLOAD_CANCELLED': 'The download was stopped.',
  'CANCEL_FAILED': 'QVAC could not stop that request. It may have finished already.',
  'STREAM_ENDED': 'QVAC stopped answering before it finished. Try again.',
  'INVALID_REPLY': _unreadable,
  'BATCH_PROMPT_NOT_FOUND': 'No prompt in this batch has that id. Use one of the ids the batch reported.',
  'AUDIO_ENCODE_FAILED':
      'The audio was made but could not be saved in that file format. Choose wav, or a format this device supports.',
  'REQUEST_REJECTED_BY_POLICY': 'This model is busy with other requests. Wait for them to finish, then try again.',
  'DEADLINE_EXCEEDED': 'This took longer than allowed, so QVAC stopped it. Try a smaller request or allow more time.',
  // Sessions, the pause cycle and storage.
  'OWNER_ONLY': 'Only the app that started on-device AI can do this, not a session. Call it on the main connection.',
  'SESSION_NOT_OPEN': 'This session is not open. Open a new session and try again.',
  'SESSION_INVALIDATED': 'This session is closed. Open a new session and try again.',
  'SESSION_ID_CONFLICT': 'A session with this id is already open. Open a new session.',
  'SESSION_GRANT_INVALID': 'This session asked for a permission that does not exist. Check the permission names.',
  'CAPABILITY_NOT_GRANTED': 'This session is not allowed to do that. Open a session with that permission.',
  'MODEL_LEASED': 'Another session is still using this model. Wait until it is done, then try again.',
  'LIFECYCLE_OPERATION_BLOCKED': 'On-device AI is paused. Resume it, then try again.',
  'LIFECYCLE_SUSPEND_FAILED': 'On-device AI could not pause everything. Resume it, then try again.',
  'LIFECYCLE_RESUME_FAILED': 'On-device AI could not resume. Try resuming again.',
  'CLEANUP_STORAGE_FAILED':
      'The model storage could not be cleaned up. Close other apps that use on-device AI, then try again.',
  'DELETE_CACHE_FAILED': 'The saved cache could not be deleted. Wait until nothing is using it, then try again.',
  'INVALID_DELETE_CACHE_PARAMS': 'Say which cache to delete: all, the automatic ones, one by its key, or one model.',
  'RPC_SERVER_OPERATION_FAILED':
      'The compute-sharing server could not start or stop. Check the address and port, and that this QVAC runtime '
      'was built with compute sharing.',
  // Plugins.
  'PLUGIN_NOT_FOUND':
      'This kind of model is not available in this QVAC runtime. Update the runtime or use another model.',
  'PLUGIN_HANDLER_NOT_FOUND': 'This model has no action by that name. Check the action name.',
  'PLUGIN_HANDLER_TYPE_MISMATCH': 'This action answers in a different way. Call it as a stream, or as a single reply.',
  'PLUGIN_REQUEST_VALIDATION_FAILED': 'QVAC could not accept these settings. Check the values sent, then try again.',
  'REQUEST_VALIDATION_FAILED': 'QVAC could not accept these settings. Check the values sent, then try again.',
  // Starting the on-device worker.
  'RUNTIME_NOT_FOUND':
      'On-device AI is not installed in this app. Developers: install the QVAC runtime, then build the app again.',
  'WORKER_SPAWN_FAILED':
      'On-device AI could not start because its runtime would not run. Install the QVAC runtime again, then try again.',
  'WORKER_EXITED': _startStopped,
  'WORKER_CLOSED': _startStopped,
  'WORKER_ERROR': _startStopped,
  'WORKER_KILLED': _startStopped,
  'WORKER_TIMEOUT': 'On-device AI took too long to start. Close other apps to free memory, then try again.',
  'SET_CONFIG_FAILED': 'On-device AI did not accept its settings. Update the app, then try again.',
  'WORKER_UNCLEAN': 'On-device AI stopped unexpectedly earlier. Close the app fully and open it again to restart it.',
  'ALREADY_RUNNING': 'On-device AI is already running in this app. Use the connection you have, or close it first.',
  // While running (bare-rpc codes).
  'WORKER_CRASHED': 'On-device AI stopped unexpectedly. Close the app fully and open it again to restart it.',
  'CHANNEL_CLOSED': 'The connection to on-device AI is closed. Connect again to continue.',
  'TRANSPORT_ERROR': 'The connection to on-device AI broke. Connect again to continue.',
  'STREAM_DESTROYED': 'QVAC stopped this request before it finished. Try again.',
  'INVALID_MESSAGE': _unreadable,
  'FRAME_TOO_LARGE': _unreadable,
  'UNKNOWN_MESSAGE': _unreadable,
  'UNEXPECTED_STREAM': _unreadable,
  // A QVAC server.
  'SERVER_UNREACHABLE': 'The QVAC server could not be reached. Check that it is running and that its address is right.',
  'SERVER_EXITED': 'The QVAC server stopped while starting. Its output says why.',
  'SERVER_TIMEOUT': 'The QVAC server took too long to start. Try again.',
  'HTTP_400': 'The QVAC server could not read this request. Check the model name and the input, then try again.',
  'HTTP_401':
      'The QVAC server refused the request because its API key is missing or wrong. Check the key and try again.',
  'HTTP_403':
      'The QVAC server refused the request because its API key is missing or wrong. Check the key and try again.',
  'HTTP_404': 'The QVAC server does not have that model or feature. Check the model name and the server address.',
  'HTTP_408': 'The QVAC server took too long to answer. Try again.',
  'HTTP_413': 'The request is too big for the QVAC server. Send shorter text or a smaller file.',
  'HTTP_429': 'The QVAC server is busy. Wait a moment and try again.',
  'HTTP_504': 'The QVAC server took too long to answer. Try again.',
};
