import 'dart:convert';

import '../core/result.dart';
import 'ai.dart';

/// OpenAI, OpenRouter and every other service with the same interface.
class OpenAiClient extends AiClient {
  OpenAiClient(this.service, super.apiKey, {super.model, String? base})
      : base = base ??
            switch (service) {
              AiService.openRouter => 'https://openrouter.ai/api/v1',
              AiService.openAi => 'https://api.openai.com/v1',
              _ => fail(ErrorCode.aiResponse, 'اكتب عنوان الخدمة أولاً.'),
            };
  @override
  final AiService service;
  final String base;

  @override
  String get name => service == AiService.other ? Uri.parse(base).host : service.label;

  @override
  bool get free => service == AiService.openRouter && (model.isEmpty || model.endsWith(':free'));

  /// An address as a user types it, without a path that the app adds itself. Null when it is unusable.
  static String? address(String typed) {
    var s = typed.trim().replaceAll(RegExp(r'/+$'), '').replaceAll(RegExp(r'/(chat/completions|models)$'), '');
    if (!s.contains('://')) s = 'https://$s';
    final u = Uri.tryParse(s);
    return u != null && u.scheme == 'https' && u.host.contains('.') && u.userInfo.isEmpty && !u.hasQuery ? s : null;
  }

  Map<String, String> get _headers => {'authorization': 'Bearer $apiKey'};

  /// Models that refused a schema; they get it as text instead.
  final _loose = <String>{};
  List<Map<String, Object?>>? _list;

  Future<List<Map<String, Object?>>> _models() async {
    if (_list != null) return _list!;
    // The model list of OpenRouter is public, so it says nothing about the key.
    if (service == AiService.openRouter) {
      final k = await aiHttp('GET', '$base/key', _headers);
      if (k.status == 401 || k.status == 403) wrongKey();
    }
    final r = await aiHttp('GET', '$base/models', _headers);
    if (r.status == 401 || r.status == 403) wrongKey();
    if (r.status != 200) refused(r.status, _error(r.json).message);
    return _list = [
      if (r.json case {'data': final List<Object?> data})
        for (final m in data)
          if (m case {'id': String _}) m as Map<String, Object?>
    ];
  }

  static List<Object?> _in(Object? m, String outer, String inner) =>
      switch (m) { Map<String, Object?>() => switch (m[outer]) { final Map<String, Object?> o => switch (o[inner]) { final List<Object?> l => l, _ => const [] }, _ => const [] }, _ => const [] };

  @override
  Future<List<String>> choices() async {
    final all = await _models();
    final ids = [
      for (final m in all)
        if (service != AiService.openRouter || '${_in(m, 'architecture', 'output_modalities')}' == '[text]') m['id']! as String
    ];
    if (service == AiService.openAi) {
      ids.removeWhere((n) => !RegExp(r'^gpt-\d+(\.\d+)?(-[a-z]+)?$').hasMatch(n) || RegExp('codex|cyber|image|audio|live').hasMatch(n));
    }
    return ids..sort((a, b) => service == AiService.openRouter
        ? (a.endsWith(':free') ? 0 : 1) != (b.endsWith(':free') ? 0 : 1) ? (a.endsWith(':free') ? -1 : 1) : a.compareTo(b)
        : -_byVersion(a, b));
  }

  static int _byVersion(String a, String b) {
    double v(String n) => double.tryParse(RegExp(r'\d+(\.\d+)?').stringMatch(n) ?? '') ?? 0;
    final c = v(a).compareTo(v(b));
    return c != 0 ? c : -a.compareTo(b);
  }

  @override
  Future<List<String>> automatic({required bool images}) async {
    if (service == AiService.openAi) {
      final all = await choices(); // newest first
      final sol = all.where((n) => n.endsWith('-sol')).take(2).toList();
      return sol.isNotEmpty ? sol : all.where((n) => !n.endsWith('-pro')).take(2).toList();
    }
    if (service == AiService.other) return (await choices()).take(1).toList();
    // The free models that are large enough for this work, those that keep to a schema first.
    final small = RegExp(r'toolcall|decider|decision|guard|code|nano|[-/]([1-9]|1\d)(\.\d+)?b\b');
    final good = [
      for (final m in await _models())
        if ((m['id']! as String).endsWith(':free') &&
            !(m['id']! as String).startsWith('~') &&
            !small.hasMatch(m['id']! as String) &&
            (m['context_length'] as num? ?? 0) >= 60000 &&
            '${_in(m, 'architecture', 'output_modalities')}' == '[text]' &&
            (!images || _in(m, 'architecture', 'input_modalities').contains('image')))
          m
    ];
    int rank(Map<String, Object?> m) => _strict(m) ? 0 : 1;
    good.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : (b['created'] as num? ?? 0).compareTo(a['created'] as num? ?? 0));
    return [for (final m in good.take(6)) m['id']! as String];
  }

  static bool _strict(Map<String, Object?> m) => switch (m['supported_parameters']) { final List<Object?> l => l.contains('structured_outputs'), _ => false };

  @override
  Future<AiAnswer> ask(String model, List<AiPart> parts, Map<String, Object?> item) async {
    if (service == AiService.openRouter && !(await _models()).any((m) => m['id'] == model && _strict(m))) _loose.add(model);
    final loose = _loose.contains(model);
    final r = await aiHttp('POST', '$base/chat/completions', _headers, {
      'model': model,
      'stream': true,
      if (!loose)
        'response_format': {
          'type': 'json_schema',
          'json_schema': {'name': 'cards', 'strict': true, 'schema': AiClient.listSchema(item)},
        },
      if (service == AiService.openAi) 'reasoning_effort': 'medium',
      'messages': [
        {
          'role': 'user',
          'content': [
            for (final p in parts)
              switch (p) {
                AiText(:final text) => {'type': 'text', 'text': text},
                AiImage(:final bytes, :final mime) => {
                    'type': 'image_url',
                    'image_url': {'url': 'data:$mime;base64,${base64Encode(bytes)}'}
                  },
              },
            if (loose)
              {
                'type': 'text',
                'text': 'Answer with one JSON object that fits this JSON schema and with nothing else:\n${jsonEncode(AiClient.listSchema(item))}'
              },
          ],
        }
      ],
    });
    final e = _error(r.json);
    final all = '${e.code} ${e.message}'.toLowerCase();
    switch (r.status) {
      case 200:
        return _read(r.events, r.json);
      case 401:
        wrongKey();
      case 402:
        noMoney();
      case 403:
        refused(403, e.message);
      case 404:
        return const AiSpent();
      case 413:
        return const AiCut('413');
      case 429:
        if (all.contains('per-day') || all.contains('per day')) return const AiSpent();
        if (RegExp('credit|billing|spend|usage_limit|quota').hasMatch(all)) noMoney();
        return AiWait(retryAfter(r.headers) ?? const Duration(seconds: 20));
      case >= 500:
        return AiFault(r.status);
      default:
        if (RegExp('context_length|too long|maximum context|too large').hasMatch(all)) return const AiCut('LENGTH');
        if (!loose && RegExp('response_format|json_schema|structured|schema').hasMatch(all)) {
          _loose.add(model);
          return ask(model, parts, item);
        }
        refused(r.status, e.message);
    }
  }

  static ({String code, String message}) _error(Object? json) => switch (json) {
        {'error': final Map<String, Object?> e} => (code: '${e['code'] ?? ''}', message: '${e['message'] ?? ''}'),
        {'error': final String m} || {'message': final String m} => (code: '', message: m),
        _ => (code: '', message: ''),
      };

  static AiAnswer _read(List<Map<String, Object?>> events, Object? whole) {
    final text = StringBuffer();
    String? stop;
    // Services that ignore "stream" send the whole message at once.
    for (final e in [...events, if (whole is Map<String, Object?>) whole]) {
      if (e['error'] != null) return const AiFault(500);
      if (e case {'choices': [final Map<String, Object?> c, ...]}) {
        if (c['finish_reason'] case final String s) stop = s;
        if (c['delta'] ?? c['message'] case {'content': final String t}) text.write(t);
        if (c['delta'] ?? c['message'] case {'refusal': final String t} when t.isNotEmpty) return const AiCut('refusal');
      }
    }
    if (stop == null) return const AiFault(500);
    return stop == 'stop' ? AiReply('$text') : AiCut(stop);
  }
}
