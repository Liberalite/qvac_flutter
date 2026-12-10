/// Flutter integration for Tether's QVAC local AI. Unofficial, community-built.
///
/// - [connectQvac] checks this device with [QvacSupport] and runs QVAC here
///   (macOS, Windows, Linux; Android 10+ on arm64 phones and iOS 17+ iPhones
///   and iPads through [QvacMobileWorker]). Where QVAC cannot run it throws
///   [QvacNotSupportedException] with the reason; it never switches to a
///   server. [connectQvacServer] is the app's explicit opt-in to a
///   `qvac serve --openai` server, and the web's only route.
/// - Controllers hold UI state for each feature: [QvacChatController],
///   [QvacVoiceInController] (speech to text), [QvacVoiceOutController]
///   (text to speech) and [QvacSearchController] (search by meaning) on
///   either route; on this device only: [QvacImageController],
///   [QvacUpscaleController], [QvacOcrController], [QvacClassifyController],
///   [QvacTranslateController], [QvacMusicController],
///   [QvacVideoController], [QvacWorldController], the worker's status
///   ([QvacRuntimeController]) and model downloads ([QvacModelsController]).
/// - Ready-made Material 3 screens for each: [QvacImageView],
///   [QvacUpscaleView], [QvacOcrView], [QvacClassifyView],
///   [QvacTranslateView], [QvacMusicView], [QvacVideoView], [QvacWorldView],
///   [QvacRuntimeView], [QvacModelCatalogView], and [QvacModelLoader] for any
///   controller.
/// - [QvacFilePicker] opens a model or other file from anywhere the user
///   picks, in a sandboxed macOS or iOS app, and keeps access across
///   launches.
library;

export 'package:qvac/qvac.dart';

export 'src/backend.dart';
export 'src/chat_controller.dart';
export 'src/connection.dart';
export 'src/desktop_stub.dart'
    if (dart.library.io) 'package:qvac_sdk_desktop/qvac_sdk_desktop.dart'
    show QvacSdkDesktop;
export 'src/feature_controller.dart';
export 'src/file_picker.dart';
export 'src/image_controller.dart';
export 'src/mobile_worker.dart';
export 'src/models_controller.dart';
export 'src/music_controller.dart';
export 'src/on_device_stub.dart' if (dart.library.io) 'src/on_device_io.dart';
export 'src/runtime_controller.dart';
export 'src/search_controller.dart';
export 'src/translate_controller.dart';
export 'src/video_controller.dart';
export 'src/vision_controller.dart';
export 'src/voice_in_controller.dart';
export 'src/voice_out_controller.dart';
export 'src/widgets/common.dart';
export 'src/widgets/image_views.dart';
export 'src/widgets/media_views.dart';
export 'src/widgets/runtime_views.dart';
