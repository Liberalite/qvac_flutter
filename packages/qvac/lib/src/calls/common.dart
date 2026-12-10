// Helpers the typed calls share. Not exported.
import 'dart:convert';
import 'dart:typed_data';

import '../errors.dart';

double? asDouble(Object? v) => v is num ? v.toDouble() : null;
int? asInt(Object? v) => v is num ? v.toInt() : null;
String? asString(Object? v) => v is String ? v : null;
bool? asBool(Object? v) => v is bool ? v : null;
Map<String, Object?>? asMap(Object? v) => v is Map<String, Object?> ? v : null;
List<Object?> asList(Object? v) => v is List ? v.cast<Object?>() : const [];
List<String> asStrings(Object? v) => [for (final x in asList(v)) ?asString(x)];

/// [reply] when the worker answered with [type]; otherwise the versions of
/// this package and the worker disagree, said plainly.
Map<String, Object?> expectReply(Map<String, Object?> reply, String type) {
  if (reply['type'] != type) {
    throw QvacException.plain('INVALID_REPLY', details: {...reply, 'expected': type});
  }
  return reply;
}

/// Fails a run on a frame that reports an error in-band (`{"error": ...}`),
/// in plain words; the worker's own error stays in `details`.
void throwIfFrameError(Map<String, Object?> frame, String what, String code) {
  if (frame['error'] != null) throw QvacException.plain(code, details: {...frame, 'operation': what});
}

/// The bytes of a base64 field of a reply.
Uint8List decodeBase64Field(Object? value, String what) {
  if (value is! String) throw QvacException.plain('INVALID_REPLY', details: {'reason': '$what is missing'});
  try {
    return base64Decode(value);
  } on FormatException catch (e) {
    throw QvacException.plain('INVALID_REPLY', details: {'reason': '$what is not base64: ${e.message}'});
  }
}

/// Little-endian 16-bit samples of [bytes] (whole samples only).
Int16List int16Samples(Uint8List bytes, String what) {
  if (bytes.length.isOdd) {
    throw QvacException.plain(
      'INVALID_REPLY',
      details: {'reason': '$what has ${bytes.length} bytes, not whole samples'},
    );
  }
  final data = ByteData.sublistView(bytes);
  final samples = Int16List(bytes.length ~/ 2);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = data.getInt16(i * 2, Endian.little);
  }
  return samples;
}

/// A reply that does not have the shape the contract gives it.
QvacException invalidReply(String what, [Map<String, Object?> reply = const {}]) =>
    QvacException.plain('INVALID_REPLY', details: {...reply, 'reason': what});
