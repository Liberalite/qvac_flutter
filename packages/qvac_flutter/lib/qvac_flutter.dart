/// Flutter integration for Tether's QVAC local AI. Unofficial, community-built.
///
/// - Desktop (macOS, Windows, Linux): [startOnDevice] runs the QVAC worker on
///   the user's computer, with no server and no Node.js.
/// - Every platform, the web included: [ServerChatBackend] talks to a
///   `qvac serve --openai` server.
/// - [QvacChatController] holds chat UI state for either one.
library;

export 'package:qvac/qvac.dart';

export 'src/backend.dart';
export 'src/chat_controller.dart';
export 'src/on_device_stub.dart' if (dart.library.io) 'src/on_device_io.dart';
