// Golden vectors for the wire format. Every hex string below was produced by
// Holepunch's own JS libraries (compact-encoding 3.7.1, bare-rpc 2.2.0) with
// tool/golden_vectors.mjs, or by bare-stow-protocol as quoted in Tether's
// bare_stow_host 0.1.0 tests, so these tests prove byte compatibility with
// the worker, not just round-tripping our own encoder.
import 'dart:convert';
import 'dart:typed_data';

import 'package:qvac/io.dart';
import 'package:test/test.dart';

Uint8List hex(String s) =>
    Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
String toHex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

const err = RpcRemoteException('boom', 'E_X', -5);

void main() {
  group('compact-encoding', () {
    const uints = {
      0: '00',
      1: '01',
      252: 'fc',
      253: 'fdfd00',
      65535: 'fdffff',
      65536: 'fe00000100',
      4294967295: 'feffffffff',
      4294967296: 'ff0000000001000000',
    };
    uints.forEach((n, expected) {
      test('uint $n', () {
        expect(toHex((CompactWriter()..uint(n)).takeBytes()), expected);
        expect(CompactReader(hex(expected)).uint(), n);
      });
    });

    const ints = {0: '00', 1: '02', 1000: 'fdd007', -1: '01', -5: '09', -1000: 'fdcf07'};
    ints.forEach((n, expected) {
      test('int $n', () {
        expect(toHex((CompactWriter()..int_(n)).takeBytes()), expected);
        expect(CompactReader(hex(expected)).int_(), n);
      });
    });

    test('utf8', () {
      expect(toHex((CompactWriter()..utf8String('héllo')).takeBytes()), '0668c3a96c6c6f');
      expect(CompactReader(hex('0668c3a96c6c6f')).utf8String(), 'héllo');
    });

    test('reading past the end throws', () {
      expect(() => CompactReader(hex('fd01')).uint(), throwsA(isA<OutOfBoundsException>()));
    });
  });

  group('bare-rpc frames match the JS library', () {
    final cases = <String, (Uint8List, String)>{
      'request': (
        encodeRequest(1, 0, data: utf8.encode('{"type":"heartbeat"}')),
        '1900000001010000147b2274797065223a22686561727462656174227d',
      ),
      'request, 3-byte id': (encodeRequest(300, 0, data: utf8.encode('x')), '0800000001fd2c0100000178'),
      'response': (encodeResponse(1, data: utf8.encode('ok')), '0700000002010000026f6b'),
      'error response': (encodeErrorResponse(7, err), '0e0000000207010004626f6f6d03455f5809'),
      'response opening a stream': (encodeResponse(2, stream: StreamFlag.open), '0400000002020001'),
      'stream open': (encodeStream(2, StreamFlag.response | StreamFlag.open), '050000000302fd0102'),
      'stream data': (
        encodeStream(2, StreamFlag.response | StreamFlag.data, data: utf8.encode('chunk\n')),
        '0c0000000302fd1002066368756e6b0a',
      ),
      'stream end': (encodeStream(2, StreamFlag.response | StreamFlag.end), '050000000302fd2002'),
      'stream close with error': (
        encodeStream(2, StreamFlag.response | StreamFlag.close | StreamFlag.error, error: err),
        '0f0000000302fd820204626f6f6d03455f5809',
      ),
      'stream destroy': (encodeStream(2, StreamFlag.response | StreamFlag.destroy), '050000000302fd4002'),
      'cancel': (encodeCancel(3, err), '0c000000040304626f6f6d03455f5809'),
    };
    cases.forEach((name, c) {
      test('encodes $name', () => expect(toHex(c.$1), c.$2));
    });

    test('decodes every frame type', () {
      final req = decodeFrame(hex(cases['request']!.$2)) as RequestMessage;
      expect((req.id, req.command, req.stream, utf8.decode(req.data!)), (1, 0, 0, '{"type":"heartbeat"}'));

      final bad = decodeFrame(hex(cases['error response']!.$2)) as ResponseMessage;
      expect(bad.error, err);

      final data = decodeFrame(hex(cases['stream data']!.$2)) as StreamMessage;
      expect(data.flags, StreamFlag.response | StreamFlag.data);
      expect(utf8.decode(data.data!), 'chunk\n');

      final closed = decodeFrame(hex(cases['stream close with error']!.$2)) as StreamMessage;
      expect(closed.error, err);

      expect((decodeFrame(hex(cases['cancel']!.$2)) as CancelMessage).error, err);
    });

    test('splits frames across arbitrary chunk boundaries', () {
      final stream = BytesBuilder()
        ..add(hex(cases['response']!.$2))
        ..add(hex(cases['stream data']!.$2))
        ..add(hex(cases['stream end']!.$2));
      final bytes = stream.takeBytes();
      final splitter = FrameSplitter();
      final frames = <Uint8List>[];
      for (var i = 0; i < bytes.length; i += 3) {
        frames.addAll(splitter.add(bytes.sublist(i, i + 3 > bytes.length ? bytes.length : i + 3)));
      }
      expect(frames.map(toHex), [cases['response']!.$2, cases['stream data']!.$2, cases['stream end']!.$2]);
    });

    test('rejects an oversized frame', () {
      expect(() => FrameSplitter(maxFrameSize: 8).add(hex('ff000000')), throwsA(isA<RpcException>()));
    });
  });

  group('bare-stow framing', () {
    test('matches the JS bare-stow-protocol', () {
      expect(
        toHex(encodeStowControl('configure', {'grace': 5000})),
        '22000000007b2274797065223a22636f6e666967757265222c226772616365223a353030307d',
      );
      expect(toHex(encodeStowControl('ready')), '11000000007b2274797065223a227265616479227d');
      expect(toHex(encodeStowFrame(StowTag.user, utf8.encode('hello'))), '060000000168656c6c6f');
    });

    test('control frame layout', () {
      final frame = encodeStowControl('configure', {'grace': 10000});
      final body = utf8.encode('{"type":"configure","grace":10000}');
      expect(ByteData.sublistView(frame).getUint32(0, Endian.little), body.length + 1);
      expect(frame[4], StowTag.control);
      expect(frame.sublist(5), body);
    });

    test('decoder handles split and joined frames', () {
      final a = encodeStowControl('ready');
      final b = encodeStowFrame(StowTag.user, [1, 2, 3]);
      final joined = [...a, ...b];
      final decoder = StowFrameDecoder();
      final out = [...decoder.add(joined.sublist(0, 7)), ...decoder.add(joined.sublist(7))];
      expect(out.length, 2);
      expect(decodeStowControl(out[0].payload)?['type'], 'ready');
      expect(out[1].tag, StowTag.user);
      expect(out[1].payload, [1, 2, 3]);
    });
  });
}
