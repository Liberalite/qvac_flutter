/// Flutter integration for Tether's QVAC local AI. Unofficial, community-built.
///
/// - [connectQvac] checks this device with [QvacSupport] and runs QVAC here
///   when it can (macOS, Windows, Linux; Android 10+ on arm64 phones through
///   [QvacAndroidWorker]), or on a `qvac serve --openai` server otherwise,
///   the web included.
/// - Controllers hold UI state for each feature on either route:
///   [QvacChatController], [QvacVoiceInController] (speech to text),
///   [QvacVoiceOutController] (text to speech), [QvacSearchController]
///   (search by meaning).
library;

export 'package:qvac/qvac.dart';

export 'src/android_worker.dart';
export 'src/backend.dart';
export 'src/chat_controller.dart';
export 'src/connection.dart';
export 'src/feature_controller.dart';
export 'src/on_device_stub.dart' if (dart.library.io) 'src/on_device_io.dart';
export 'src/search_controller.dart';
export 'src/voice_in_controller.dart';
export 'src/voice_out_controller.dart';
