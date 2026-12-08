/// The host side of `bare-stow`'s framing, which wraps the `bare-rpc` byte
/// stream between a host and its Bare worker.
///
/// Each frame is a uint32 little-endian length (tag included), a one-byte tag,
/// then the payload. Tag 0 carries JSON control messages (`configure`,
/// `ready`, `error`, `exit`, `terminate`); tag 1 carries user bytes, here the
/// `bare-rpc` stream. Mirrors `bare-stow-host-python`'s `protocol.py`.
library;

import 'dart:convert';
import 'dart:typed_data';

abstract final class StowTag {
  static const int control = 0x00;
  static const int user = 0x01;
}

Uint8List encodeStowFrame(int tag, List<int> payload) {
  final out = Uint8List(5 + payload.length);
  ByteData.sublistView(out).setUint32(0, payload.length + 1, Endian.little);
  out[4] = tag;
  out.setRange(5, out.length, payload);
  return out;
}

Uint8List encodeStowControl(String type, [Map<String, Object?> fields = const {}]) =>
    encodeStowFrame(StowTag.control, utf8.encode(jsonEncode({'type': type, ...fields})));

/// One decoded frame: its tag and payload.
typedef StowFrame = ({int tag, Uint8List payload});

class StowFrameDecoder {
  final BytesBuilder _pending = BytesBuilder(copy: true);

  List<StowFrame> add(List<int> chunk) {
    _pending.add(chunk);
    final bytes = _pending.takeBytes();
    final frames = <StowFrame>[];
    var offset = 0;
    while (bytes.length - offset >= 4) {
      final length = ByteData.sublistView(bytes, offset, offset + 4).getUint32(0, Endian.little);
      final end = offset + 4 + length;
      if (bytes.length < end) break;
      if (length > 0) {
        frames.add((tag: bytes[offset + 4], payload: Uint8List.sublistView(bytes, offset + 5, end)));
      }
      offset = end;
    }
    if (offset < bytes.length) _pending.add(Uint8List.sublistView(bytes, offset));
    return frames;
  }
}

/// Parses a control payload; null when it is not a JSON object.
Map<String, Object?>? decodeStowControl(List<int> payload) {
  try {
    final value = jsonDecode(utf8.decode(payload));
    return value is Map<String, Object?> ? value : null;
  } on FormatException {
    return null;
  }
}
