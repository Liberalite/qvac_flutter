/// A minimal port of Holepunch's `compact-encoding` primitives: exactly the
/// ones `bare-rpc` frames use (uint, uint32, int, bool, buffer, utf8).
///
/// Byte-for-byte compatible with `compact-encoding` 3.x; the golden vectors in
/// `test/compact_encoding_test.dart` were produced by the JS library itself.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Thrown when a decode runs past the end of its input.
class OutOfBoundsException extends FormatException {
  const OutOfBoundsException([super.message = 'Out of bounds']);
}

/// Appends compact-encoded values to a growing buffer.
class CompactWriter {
  final BytesBuilder _out = BytesBuilder(copy: false);

  /// Variable-length unsigned integer: 1, 3, 5 or 9 bytes.
  void uint(int n) {
    if (n < 0) throw ArgumentError.value(n, 'n', 'must be >= 0');
    if (n < 0xfd) {
      _out.addByte(n);
    } else if (n <= 0xffff) {
      _out.addByte(0xfd);
      _le(n, 2);
    } else if (n <= 0xffffffff) {
      _out.addByte(0xfe);
      _le(n, 4);
    } else {
      _out.addByte(0xff);
      _le(n, 8);
    }
  }

  /// Fixed 4-byte little-endian unsigned integer.
  void uint32(int n) {
    if (n < 0 || n > 0xffffffff) throw ArgumentError.value(n, 'n', 'out of uint32 range');
    _le(n, 4);
  }

  void uint8(int n) => _out.addByte(n & 0xff);

  /// Zig-zag signed integer, as `compact-encoding`'s `int`.
  void int_(int n) => uint(n < 0 ? (2 * -n) - 1 : 2 * n);

  void boolean(bool value) => _out.addByte(value ? 1 : 0);

  /// Length-prefixed bytes; null encodes as an empty buffer.
  void buffer(List<int>? bytes) {
    final data = bytes ?? const <int>[];
    uint(data.length);
    _out.add(data);
  }

  /// Length-prefixed UTF-8 string.
  void utf8String(String value) => buffer(utf8.encode(value));

  /// Raw bytes with no length prefix.
  void raw(List<int> bytes) => _out.add(bytes);

  int get length => _out.length;

  Uint8List takeBytes() => _out.takeBytes();

  void _le(int n, int bytes) {
    var v = n;
    for (var i = 0; i < bytes; i++) {
      _out.addByte(v & 0xff);
      v = v >> 8;
    }
  }
}

/// Reads compact-encoded values from a byte range.
class CompactReader {
  CompactReader(this._bytes, {int start = 0, int? end}) : _pos = start, _end = end ?? _bytes.length;

  final Uint8List _bytes;
  int _pos;
  int _end;

  int get position => _pos;
  int get remaining => _end - _pos;

  /// Narrows the readable range to [length] bytes from the current position.
  void limit(int length) {
    if (length > remaining) throw const OutOfBoundsException('Frame is shorter than its length');
    _end = _pos + length;
  }

  int uint() {
    final first = _byte();
    if (first < 0xfd) return first;
    if (first == 0xfd) return _le(2);
    if (first == 0xfe) return _le(4);
    return _le(8);
  }

  int uint32() => _le(4);

  int uint8() => _byte();

  int int_() {
    final n = uint();
    return n & 1 == 1 ? -((n + 1) ~/ 2) : n ~/ 2;
  }

  bool boolean() {
    final value = _byte();
    if (value > 1) throw FormatException('Invalid boolean $value');
    return value == 1;
  }

  Uint8List buffer() {
    final length = uint();
    if (length > remaining) throw const OutOfBoundsException();
    final out = Uint8List.sublistView(_bytes, _pos, _pos + length);
    _pos += length;
    return out;
  }

  String utf8String() => utf8.decode(buffer(), allowMalformed: true);

  int _byte() {
    if (_pos >= _end) throw const OutOfBoundsException();
    return _bytes[_pos++];
  }

  int _le(int bytes) {
    if (_pos + bytes > _end) throw const OutOfBoundsException();
    var v = 0;
    for (var i = bytes - 1; i >= 0; i--) {
      v = (v << 8) | _bytes[_pos + i];
    }
    _pos += bytes;
    return v;
  }
}
