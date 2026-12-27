import 'dart:async';
import 'dart:convert';

import 'ai.dart';

/// Google Gemini. Each flash model has a free allowance of its own.
class GeminiClient extends AiClient {
  GeminiClient({required String apiKey, String model = '', this.base = 'https://generativelanguage.googleapis.com/v1beta'})
      : super(apiKey, model: model);
  final String base;

  @override
  AiService get service => AiService.gemini;

  Object? _list;

  Future<List<String>> _names() async {
    if (_list == null) {
      final (status, reply) = await send('GET', '/models?pageSize=200', null);
      if (status == 400 || status == 401 || status == 403) wrongKey();
      if (status == 200) _list = reply;
    }
    final reply = _list;
    if (reply is! Map || reply['models'] is! List) return const [];
    final names = [
      for (final m in reply['models'] as List)
        if (m case {'name': final String n, 'supportedGenerationMethods': final List<Object?> can}
            when can.contains('generateContent') && RegExp(r'^models/gemini-[\d.]+-').hasMatch(n))
          n.substring('models/'.length)
    ];
    double version(String n) => double.tryParse(RegExp(r'\d+(\.\d+)?').stringMatch(n) ?? '') ?? 0;
    return names..sort((a, b) => version(b).compareTo(version(a)));
  }

  @override
  Future<List<String>> choices() async =>
      [for (final n in await _names()) if (!RegExp('image|tts|audio|live|embedding|computer').hasMatch(n)) n];

  @override
  Future<List<String>> automatic({required bool images}) => flashModels();

  Future<List<String>> flashModels() async {
    final all = await _names();
    return [...all.where((n) => n.endsWith('-flash')), ...all.where((n) => n.endsWith('-flash-lite'))];
  }

  @override
  Future<AiAnswer> ask(String model, List<AiPart> parts, Map<String, Object?> item) async {
    final (status, reply) = await send('POST', '/models/$model:streamGenerateContent?alt=sse', {
      'contents': [
        {
          'role': 'user',
          'parts': [
            for (final p in parts)
              switch (p) {
                AiText(:final text) => {'text': text},
                AiImage(:final bytes, :final mime) => {'inline_data': {'mime_type': mime, 'data': base64Encode(bytes)}},
              }
          ],
        }
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'responseSchema': _schema({'type': 'array', 'items': item}),
      },
    });
    return switch (status) {
      200 => _read(reply),
      404 => const AiSpent(),
      429 => _limit('$reply'),
      400 when '$reply'.contains('API_KEY') => wrongKey(),
      401 || 403 => wrongKey(),
      >= 500 => AiFault(status),
      _ => refused(status, switch (reply) { {'error': {'message': final String m}} => m, _ => '' }),
    };
  }

  /// Gemini writes the types in capitals and knows no `additionalProperties`.
  static Object? _schema(Object? s) => switch (s) {
        Map<String, Object?>() => {
            for (final e in s.entries)
              if (e.key != 'additionalProperties')
                e.key: e.key == 'type' && e.value is String ? (e.value! as String).toUpperCase() : _schema(e.value)
          },
        _ => s,
      };

  static AiAnswer _limit(String reply) {
    final m = RegExp(r'retryDelay: (\d+)').firstMatch(reply);
    return reply.contains('PerDay') || m == null ? const AiSpent() : AiWait(Duration(seconds: int.parse(m[1]!) + 1));
  }

  static AiAnswer _read(Object? reply) {
    final c = reply is Map && reply['candidates'] is List ? (reply['candidates'] as List).firstOrNull : null;
    final reason = c is Map ? c['finishReason'] : 'BLOCKED';
    if (reason == 'BROKEN') return const AiFault(500);
    if (reason != null && reason != 'STOP') return AiCut('$reason');
    final parts = switch (c) { {'content': {'parts': final List<Object?> p}} => p, _ => const <Object?>[] };
    return AiReply([
      for (final p in parts)
        if (p case {'text': final String t} when p['thought'] != true) t
    ].join());
  }

  Future<(int, Object?)> send(String method, String path, Object? body) async {
    final r = await aiHttp(method, '$base$path', {'x-goog-api-key': apiKey}, body);
    return (r.status, r.events.isEmpty ? r.json : _whole(r.events));
  }

  /// The pieces of a streamed answer as one. Streaming keeps the connection alive while the model works.
  static Object? _whole(List<Map<String, Object?>> events) {
    final parts = <Object?>[];
    Object? reason;
    var any = false;
    for (final e in events) {
      if (e case {'candidates': [final Map<String, Object?> c, ...]}) {
        any = true;
        reason = c['finishReason'] ?? reason;
        if (c case {'content': {'parts': final List<Object?> p}}) parts.addAll(p);
      }
    }
    // A stream that ends without a reason was broken off.
    return any
        ? {'candidates': [{'finishReason': reason ?? 'BROKEN', 'content': {'parts': parts}}]}
        : events.last;
  }
}
