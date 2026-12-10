/// Dart client for Tether's QVAC local-AI worker. Unofficial, community-built.
///
/// This library has no `dart:io` import and runs everywhere Dart does,
/// including the web: the wire codec, the typed client and the HTTP client
/// for a `qvac serve` server. `package:qvac/io.dart` adds the desktop worker
/// host.
library;

export 'src/calls/audio.dart';
export 'src/calls/runtime.dart';
export 'src/calls/text.dart';
export 'src/calls/vision.dart';
export 'src/client.dart';
export 'src/codec/compact_encoding.dart';
export 'src/errors.dart';
export 'src/generated/api.g.dart';
export 'src/generated/contract.g.dart';
export 'src/generated/models.g.dart';
export 'src/model_catalog.dart';
export 'src/models.dart';
export 'src/results.dart';
export 'src/rpc/frames.dart';
export 'src/rpc/rpc_client.dart';
export 'src/rpc/stow.dart';
export 'src/run.dart';
export 'src/server/server_client.dart';
export 'src/session.dart';
export 'src/support.dart';
export 'src/transport.dart';
export 'src/vector_index.dart';
