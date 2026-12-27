import 'dart:convert';

import 'ai.dart';

/// Claude through the Anthropic API.
class ClaudeClient extends AiClient {
  ClaudeClient(super.apiKey, {super.model, this.base = 'https://api.anthropic.com/v1'});
  final String base;

  @override
  AiService get service => AiService.claude;

  Map<String, String> get _headers => {'x-api-key': apiKey, 'anthropic-version': '2026-10-21'};

  List<String>? _names;

  /// Models that keep to a schema and let the effort be set, newest first.
  @override
  Future<List<String>> choices() async {
    if (_names != null) return _names!;
    final r = await aiHttp('GET', '$base/models?limit=1000', _headers);
    if (r.status == 401 || r.status == 403) wrongKey();
    if (r.status != 200) refused(r.status, _message(r.json));
    bool can(Object? caps, String what) => switch (caps) { {'capabilities': final Map<String, Object?> c} => switch (c[what]) { {'supported': true} => true, _ => false }, _ => false };
    return _names = [
      if (r.json case {'data': final List<Object?> data})
        for (final m in data)
          if (m case {'id': final String id} when can(m, 'structured_outputs') && can(m, 'effort')) id
    ];
  }

  /// The newest Opus writes, the newest Sonnet checks.
  @override
  Future<List<String>> automatic({required bool images}) async {
    final all = await choices();
    String? newest(String family) {
      final found = [for (final n in all) if (RegExp('^claude-$family-\\d+(-\\d)?\$').hasMatch(n)) n];
      double v(String n) => double.parse(RegExp(r'\d+(-\d)?$').stringMatch(n)!.replaceAll('-', '.'));
      return found.isEmpty ? null : found.reduce((a, b) => v(b) > v(a) ? b : a);
    }

    return [?newest('opus'), ?newest('sonnet')];
  }

  @override
  Future<AiAnswer> ask(String model, List<AiPart> parts, Map<String, Object?> item) async {
    // Where the safety check of these models declines a harmless medical text, another model answers.
    final fallback = RegExp(r'^claude-(opus-5|sonnet-5-[5-9]|fable-5)').hasMatch(model);
    final r = await aiHttp('POST', '$base/messages', {
      ..._headers,
      if (fallback) 'anthropic-beta': 'server-side-fallback-2026-07-01',
    }, {
      'model': model,
      'max_tokens': 64000,
      'stream': true,
      if (fallback) 'fallbacks': 'default',
      'output_config': {
        'effort': 'medium',
        'format': {'type': 'json_schema', 'schema': AiClient.listSchema(item)},
      },
      'messages': [
        {
          'role': 'user',
          'content': [
            for (final p in parts)
              switch (p) {
                AiText(:final text) => {'type': 'text', 'text': text},
                AiImage(:final bytes, :final mime) => {
                    'type': 'image',
                    'source': {'type': 'base64', 'media_type': mime, 'data': base64Encode(bytes)}
                  },
              }
          ],
        }
      ],
    });
    final why = _message(r.json);
    switch (r.status) {
      case 200:
        return _read(r.events);
      case 401 || 403:
        wrongKey();
      case 402:
        noMoney();
      case 404:
        return const AiSpent();
      case 413:
        return const AiCut('413');
      case 429:
        if (r.json case {'error': {'details': {'error_code': 'enforced_spend_limit_reached'}}}) noMoney();
        return AiWait(retryAfter(r.headers) ?? const Duration(seconds: 20));
      case >= 500:
        return AiFault(r.status);
      default:
        refused(r.status, why);
    }
  }

  static String _message(Object? json) => switch (json) { {'error': {'message': final String m}} => m, _ => '' };

  /// The last text block holds the JSON.
  static AiAnswer _read(List<Map<String, Object?>> events) {
    var text = '', stop = '';
    for (final e in events) {
      switch (e) {
        case {'type': 'content_block_start', 'content_block': {'type': 'text'}}:
          text = '';
        case {'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': final String t}}:
          text += t;
        case {'type': 'message_delta', 'delta': {'stop_reason': final String s}}:
          stop = s;
        case {'type': 'error'}:
          return const AiFault(500);
      }
    }
    if (stop.isEmpty) return const AiFault(500); // the connection ended early
    return stop == 'end_turn' ? AiReply(text) : AiCut(stop);
  }
}
