/// The host side of `bare-stow`'s framing, which wraps the `bare-rpc` byte
/// stream between a host and its Bare worker: Tether's own
/// [`bare_stow_host`](https://pub.dev/packages/bare_stow_host), under the
/// names this package has used since 0.1.0.
///
/// Each frame is a uint32 little-endian length (tag included), a one-byte tag,
/// then the payload. Tag 0 carries JSON control messages (`configure`,
/// `ready`, `error`, `exit`, `terminate`); tag 1 carries user bytes, here the
/// `bare-rpc` stream. `QvacWorker` runs the whole lifecycle with
/// `bare_stow_host`'s `Ipc`; these are for code that frames bytes itself.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:bare_stow_host/bare_stow_host.dart' as stow;

abstract final class StowTag {
  static const int control = stow.controlTag;
  static const int user = stow.userTag;
}

Uint8List encodeStowFrame(int tag, List<int> payload) => stow.encodeFrame(tag, payload);

/// A control frame. Unlike `bare_stow_host`'s `encodeControl`, [fields] may
/// hold any JSON value, not only integers.
Uint8List encodeStowControl(String type, [Map<String, Object?> fields = const {}]) =>
    stow.encodeFrame(stow.controlTag, utf8.encode(jsonEncode({'type': type, ...fields})));

/// One decoded frame: its tag and payload.
typedef StowFrame = ({int tag, Uint8List payload});

class StowFrameDecoder {
  final stow.FrameDecoder _decoder = stow.FrameDecoder();

  List<StowFrame> add(List<int> chunk) => [
    for (final (tag, payload) in _decoder.feed(chunk)) (tag: tag, payload: payload),
  ];
}

/// Parses a control payload; null when it is not a JSON object.
Map<String, Object?>? decodeStowControl(List<int> payload) => stow.decodeControl(payload);
