/// Flutter integration for Tether's QVAC local AI. Unofficial, community-built.
///
/// - [connectQvac] checks this device with [QvacSupport] and runs QVAC here
///   (macOS, Windows, Linux; Android 10+ on arm64 phones and iOS 17+ iPhones
///   and iPads through [QvacMobileWorker]). Where QVAC cannot run it throws
///   [QvacNotSupportedException] with the reason; it never switches to a
///   server. [connectQvacServer] is the app's explicit opt-in to a
///   `qvac serve --openai` server, and the web's only route.
/// - Controllers hold UI state for each feature on either route:
///   [QvacChatController], [QvacVoiceInController] (speech to text),
///   [QvacVoiceOutController] (text to speech), [QvacSearchController]
///   (search by meaning).
library;

export 'package:qvac/qvac.dart';

export 'src/backend.dart';
export 'src/chat_controller.dart';
export 'src/connection.dart';
export 'src/desktop.dart';
export 'src/feature_controller.dart';
export 'src/mobile_worker.dart';
export 'src/on_device_stub.dart' if (dart.library.io) 'src/on_device_io.dart';
export 'src/search_controller.dart';
export 'src/voice_in_controller.dart';
export 'src/voice_out_controller.dart';
