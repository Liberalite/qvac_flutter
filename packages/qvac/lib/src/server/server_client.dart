import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../errors.dart';
import '../models.dart';
import '../results.dart';

/// A client for `qvac serve --openai`: QVAC's OpenAI-compatible HTTP server.
///
/// This is the route for the web, which cannot run the worker in a browser,
/// and for any device that talks to a QVAC server on another machine. It has
/// no `dart:io` import.
class QvacServerClient {
  QvacServerClient(Uri baseUrl, {this.apiKey, http.Client? httpClient})
    : baseUrl = baseUrl.path.endsWith('/') ? baseUrl : baseUrl.replace(path: '${baseUrl.path}/'),
      _http = _PlainErrors(httpClient ?? http.Client());

  /// The server's `/v1/` root, such as `http://127.0.0.1:11435/v1/`.
  final Uri baseUrl;

  /// Sent as a bearer token when set (`qvac serve --api-key-file`).
  final String? apiKey;
  final http.Client _http;

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (apiKey != null) 'Authorization': 'Bearer $apiKey',
  };

  /// The model aliases the server's `qvac.config.json` declares.
  Future<List<String>> models() async {
    final json = await _getJson('models');
    final data = json['data'];
    return [
      if (data is List)
        for (final m in data)
          if (m is Map && m['id'] is String) m['id'] as String,
    ];
  }

  /// Streams a chat completion's deltas from `/v1/chat/completions`.
  Stream<ServerChatDelta> chatStream({
    required String model,
    required List<ChatMessage> messages,
    List<Map<String, Object?>>? tools,
    double? temperature,
    int? maxTokens,
  }) async* {
    final request = http.Request('POST', baseUrl.resolve('chat/completions'))
      ..headers.addAll(_headers)
      ..body = jsonEncode({
        'model': model,
        'messages': [for (final m in messages) m.toJson()],
        'stream': true,
        'tools': ?tools,
        'temperature': ?temperature,
        'max_tokens': ?maxTokens,
      });
    final response = await _http.send(request);
    if (response.statusCode != 200) {
      throw _httpError(response.statusCode, await response.stream.bytesToString());
    }
    final lines = response.stream.transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data == '[DONE]') return;
      if (data.isEmpty) continue;
      final chunk = jsonDecode(data);
      if (chunk is Map<String, Object?>) yield ServerChatDelta.fromChunk(chunk);
    }
  }

  /// A whole (non-streamed) chat completion, as the OpenAI JSON object.
  Future<Map<String, Object?>> chat({
    required String model,
    required List<ChatMessage> messages,
    List<Map<String, Object?>>? tools,
    double? temperature,
    int? maxTokens,
  }) => _postJson('chat/completions', {
    'model': model,
    'messages': [for (final m in messages) m.toJson()],
    'tools': ?tools,
    'temperature': ?temperature,
    'max_tokens': ?maxTokens,
  });

  /// One embedding vector per input string, from `/v1/embeddings`.
  Future<List<List<double>>> embeddings({required String model, required List<String> input}) async {
    final json = await _postJson('embeddings', {'model': model, 'input': input});
    final data = json['data'];
    if (data is! List) throw QvacException('Embeddings reply had no data', code: 'INVALID_REPLY', details: json);
    return [
      for (final item in data) [for (final x in (item as Map)['embedding'] as List) (x as num).toDouble()],
    ];
  }

  /// Transcribes a recording (WAV, MP3, FLAC, ... as the server's model
  /// takes it) with `/v1/audio/transcriptions`; returns the text.
  Future<String> transcriptions({
    required String model,
    required List<int> audio,
    String filename = 'audio.wav',
    String? prompt,
  }) async {
    final request = http.MultipartRequest('POST', baseUrl.resolve('audio/transcriptions'))
      ..fields['model'] = model
      ..fields['response_format'] = 'json'
      ..files.add(http.MultipartFile.fromBytes('file', audio, filename: filename));
    if (prompt != null) request.fields['prompt'] = prompt;
    if (apiKey != null) request.headers['Authorization'] = 'Bearer $apiKey';
    final json = _decode(await http.Response.fromStream(await _http.send(request)));
    final text = json['text'];
    if (text is! String) throw QvacException('Transcription reply had no text', code: 'INVALID_REPLY', details: json);
    return text;
  }

  /// Speaks [input] with `/v1/audio/speech` and returns the audio as 16-bit
  /// mono PCM with its sample rate (the server's `pcm` format and its
  /// `X-Audio-Sample-Rate` header). [voice] is required unless the server
  /// configures a default voice.
  Future<Speech> speech({required String model, required String input, String? voice}) async {
    final response = await _http.post(
      baseUrl.resolve('audio/speech'),
      headers: _headers,
      body: jsonEncode({'model': model, 'input': input, 'voice': ?voice, 'response_format': 'pcm'}),
    );
    if (response.statusCode != 200) throw _httpError(response.statusCode, response.body);
    final bytes = response.bodyBytes;
    if (bytes.length.isOdd) {
      throw QvacException('Speech reply has ${bytes.length} bytes, not whole samples', code: 'INVALID_REPLY');
    }
    final data = ByteData.sublistView(bytes);
    final samples = Int16List(bytes.length ~/ 2);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = data.getInt16(i * 2, Endian.little);
    }
    return Speech(samples: samples, sampleRate: int.tryParse(response.headers['x-audio-sample-rate'] ?? ''));
  }

  void close() => _http.close();

  Future<Map<String, Object?>> _getJson(String path) async {
    final response = await _http.get(baseUrl.resolve(path), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, Object?>> _postJson(String path, Map<String, Object?> body) async {
    final response = await _http.post(baseUrl.resolve(path), headers: _headers, body: jsonEncode(body));
    return _decode(response);
  }

  Map<String, Object?> _decode(http.Response response) {
    if (response.statusCode != 200) throw _httpError(response.statusCode, response.body);
    final json = jsonDecode(response.body);
    if (json is! Map<String, Object?>) {
      throw QvacException.plain('INVALID_REPLY', details: {'body': response.body});
    }
    return json;
  }

  QvacException _httpError(int status, String body) {
    Object? parsed;
    try {
      parsed = jsonDecode(body);
    } on FormatException {
      parsed = null;
    }
    final error = parsed is Map ? parsed['error'] : null;
    final message = error is Map ? error['message'] : null;
    final code = error is Map ? error['code'] : null;
    final plain =
        plainErrorMessage('HTTP_$status') ??
        (status >= 500
            ? 'The QVAC server failed while answering. Try again; if it keeps failing, check the server.'
            : 'The QVAC server could not do this. Check the request and try again.');
    return QvacException(
      plain,
      code: code is String ? code : 'HTTP_$status',
      details: {'status': status, 'serverMessage': ?message, 'body': body},
    );
  }
}

/// Turns a failed connection (`ClientException`: refused, no route, DNS)
/// into a plain `SERVER_UNREACHABLE` [QvacException] for every request.
class _PlainErrors extends http.BaseClient {
  _PlainErrors(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      return await _inner.send(request);
    } on http.ClientException catch (e) {
      throw QvacException.plain('SERVER_UNREACHABLE', details: {'url': request.url.origin, 'reason': e.message});
    }
  }

  @override
  void close() => _inner.close();
}

/// One streamed chunk of `/v1/chat/completions`.
class ServerChatDelta {
  const ServerChatDelta({this.text = '', this.toolCalls = const [], this.finishReason, this.usage});

  factory ServerChatDelta.fromChunk(Map<String, Object?> chunk) {
    final choices = chunk['choices'];
    final choice = choices is List && choices.isNotEmpty ? choices.first as Map<String, Object?> : const {};
    final delta = choice['delta'] is Map<String, Object?> ? choice['delta'] as Map<String, Object?> : const {};
    final calls = delta['tool_calls'];
    return ServerChatDelta(
      text: delta['content'] as String? ?? '',
      toolCalls: [
        if (calls is List)
          for (final c in calls)
            if (c is Map<String, Object?>) c,
      ],
      finishReason: choice['finish_reason'] as String?,
      usage: chunk['usage'] as Map<String, Object?>?,
    );
  }

  final String text;
  final List<Map<String, Object?>> toolCalls;
  final String? finishReason;
  final Map<String, Object?>? usage;
}
