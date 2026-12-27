import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rasikh/core/result.dart';
import 'package:rasikh/data/models.dart';
import 'package:rasikh/io/ai.dart';
import 'package:rasikh/io/ai_cards.dart';
import 'package:rasikh/io/claude.dart';
import 'package:rasikh/io/gemini.dart';
import 'package:rasikh/io/open_ai.dart';

typedef Req = ({String path, HttpHeaders headers, Map<String, Object?> body});

const item = {
  'type': 'object',
  'properties': {'a': {'type': 'string'}},
  'required': ['a'],
  'additionalProperties': false,
};

/// A service whose answers the test decides.
class Fake extends AiClient {
  Fake(this.service, this.names, this.answer) : super('k');
  @override
  final AiService service;
  final List<String> names;
  final AiAnswer Function(String model) answer;
  final asked = <String>[];
  @override
  Future<List<String>> choices() async => names;
  @override
  Future<List<String>> automatic({required bool images}) async => names;
  @override
  Future<AiAnswer> ask(String model, List<AiPart> parts, Map<String, Object?> item) async {
    asked.add(model);
    return answer(model);
  }
}

void main() {
  late HttpServer server;
  late String base;
  final got = <Req>[];

  /// An answer is JSON, or a list of events when it is a [List].
  late (int, Object) Function(Req) reply;
  Map<String, String> extra = {};
  setUp(() async {
    got.clear();
    extra = {};
    server = await HttpServer.bind('127.0.0.1', 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((r) async {
      final body = await utf8.decodeStream(r);
      final q = (path: r.uri.path, headers: r.headers, body: body.isEmpty ? <String, Object?>{} : jsonDecode(body) as Map<String, Object?>);
      got.add(q);
      final (s, b) = reply(q);
      r.response.statusCode = s;
      extra.forEach(r.response.headers.set);
      if (b is List) {
        r.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
        for (final e in b) {
          r.response.write('data: ${e is String ? e : jsonEncode(e)}\n\n');
        }
      } else {
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode(b));
      }
      await r.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  const parts = [AiText('Prompt'), AiImage([1, 2, 3], 'image/jpeg')];
  Future<ErrorCode?> error(Future<Object?> Function() f) async => (await guard(ErrorCode.storage, '', f)).errorOrNull?.errorCode;
  String text(AiAnswer a) => (a as AiReply).text;

  group('Claude', () {
    ClaudeClient client() => ClaudeClient('secret', base: base);
    List<Object> stream(List<String> pieces, String stop) => [
          {'type': 'message_start', 'message': <String, Object?>{}},
          {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'thinking', 'thinking': ''}},
          {'type': 'content_block_stop', 'index': 0},
          {'type': 'content_block_start', 'index': 1, 'content_block': {'type': 'text', 'text': ''}},
          {'type': 'ping'},
          for (final p in pieces) {'type': 'content_block_delta', 'index': 1, 'delta': {'type': 'text_delta', 'text': p}},
          {'type': 'content_block_stop', 'index': 1},
          {'type': 'message_delta', 'delta': {'stop_reason': stop}},
          {'type': 'message_stop'},
        ];
    test('request and streamed answer', () async {
      reply = (_) => (200, stream(['{"items":[{"a":"ä', 'ع"}]}'], 'end_turn'));
      expect(parseItems(text(await client().ask('claude-opus-5-6', parts, item))), [{'a': 'äع'}]);
      final r = got.single;
      expect(r.path, '/messages');
      expect(r.headers.value('x-api-key'), 'secret');
      expect(r.headers.value('anthropic-version'), isNotNull);
      expect(r.headers.value('anthropic-beta'), startsWith('server-side-fallback'));
      expect(r.body['fallbacks'], 'default');
      expect(r.body.keys.toSet().intersection({'temperature', 'thinking', 'tool_choice'}), isEmpty);
      final format = (r.body['output_config'] as Map)['format'] as Map;
      expect((format['schema'] as Map)['additionalProperties'], false);
      final content = ((r.body['messages'] as List).single as Map)['content'] as List;
      expect(content.last, {'type': 'image', 'source': {'type': 'base64', 'media_type': 'image/jpeg', 'data': 'AQID'}});
      await client().ask('claude-haiku-5-5', parts, item);
      expect(got.last.body.containsKey('fallbacks'), isFalse);
      expect(got.last.headers.value('anthropic-beta'), isNull);
    });
    test('stops and failures', () async {
      for (final stop in ['max_tokens', 'refusal', 'schema_enforcement_failed']) {
        reply = (_) => (200, stream(['{"items":['], stop));
        expect((await client().ask('m', parts, item) as AiCut).reason, stop);
      }
      reply = (_) => (200, stream(['{"items":[]}'], 'end_turn').take(5).toList());
      expect(await client().ask('m', parts, item), isA<AiFault>(), reason: 'the connection broke');
      reply = (_) => (200, [{'type': 'error', 'error': {'type': 'overloaded_error'}}]);
      expect(await client().ask('m', parts, item), isA<AiFault>());
      extra = {'retry-after': '7'};
      reply = (_) => (429, {'error': {'type': 'rate_limit_error'}});
      expect((await client().ask('m', parts, item) as AiWait).after, const Duration(seconds: 8));
      reply = (_) => (404, <String, Object?>{});
      expect(await client().ask('m', parts, item), isA<AiSpent>());
      reply = (_) => (529, <String, Object?>{});
      expect(await client().ask('m', parts, item), isA<AiFault>());
      for (final (s, b, code) in <(int, Object, ErrorCode)>[
        (401, <String, Object?>{}, ErrorCode.aiKey),
        (402, <String, Object?>{}, ErrorCode.aiQuota),
        (429, {'error': {'details': {'error_code': 'enforced_spend_limit_reached'}}}, ErrorCode.aiQuota),
        (400, {'error': {'message': 'bad'}}, ErrorCode.aiResponse),
      ]) {
        reply = (_) => (s, b);
        expect(await error(() => client().ask('m', parts, item)), code, reason: '$s');
      }
    });
    test('models: only usable ones, the newest Opus and Sonnet by default', () async {
      Map<String, Object?> m(String id, [bool ok = true]) =>
          {'id': id, 'capabilities': {'structured_outputs': {'supported': ok}, 'effort': {'supported': ok}}};
      reply = (_) => (200, {'data': [m('claude-opus-5-5'), m('claude-opus-5-6'), m('claude-sonnet-5'), m('claude-sonnet-5-6'), m('claude-haiku-4-5', false), {'id': 'x', 'capabilities': null}]});
      final c = client();
      expect(await c.choices(), ['claude-opus-5-5', 'claude-opus-5-6', 'claude-sonnet-5', 'claude-sonnet-5-6']);
      expect(await c.models(images: false), ['claude-opus-5-6', 'claude-sonnet-5-6']);
      expect(got.length, 1);
      expect(await ClaudeClient('k', model: 'claude-sonnet-5', base: base).models(images: true), ['claude-sonnet-5']);
      expect(c.free, isFalse);
    });
  });

  group('OpenAI interface', () {
    OpenAiClient client([AiService s = AiService.openAi]) => OpenAiClient(s, 'secret', base: base);
    List<Object> stream(List<String> pieces, String? stop) => [
          for (final p in pieces) {'choices': [{'delta': {'content': p}, 'finish_reason': null}]},
          {'choices': [{'delta': <String, Object?>{}, 'finish_reason': stop}]},
          {'choices': <Object>[], 'usage': <String, Object?>{}},
          '[DONE]',
        ];
    test('request and answer, streamed or whole', () async {
      reply = (_) => (200, stream(['{"items":[{"a":', '"é"}]}'], 'stop'));
      expect(parseItems(text(await client().ask('gpt-6.2-sol', parts, item))), [{'a': 'é'}]);
      final r = got.single;
      expect(r.path, '/chat/completions');
      expect(r.headers.value('authorization'), 'Bearer secret');
      final f = r.body['response_format'] as Map;
      expect((f['json_schema'] as Map)['strict'], true);
      expect((((r.body['messages'] as List).single as Map)['content'] as List).last,
          {'type': 'image_url', 'image_url': {'url': 'data:image/jpeg;base64,AQID'}});
      reply = (_) => (200, {'choices': [{'message': {'content': '[{"a":"b"}]'}, 'finish_reason': 'stop'}]});
      expect(parseItems(text(await client(AiService.other).ask('m', parts, item))), [{'a': 'b'}]);
    });
    test('stops and failures', () async {
      reply = (_) => (200, stream(['{'], 'length'));
      expect((await client().ask('m', parts, item) as AiCut).reason, 'length');
      reply = (_) => (200, stream(['{'], null));
      expect(await client().ask('m', parts, item), isA<AiFault>());
      reply = (_) => (413, {'error': {'message': 'Request too large'}});
      expect(await client().ask('m', parts, item), isA<AiCut>());
      reply = (_) => (400, {'error': {'code': 'context_length_exceeded', 'message': 'x'}});
      expect(await client().ask('m', parts, item), isA<AiCut>());
      reply = (_) => (429, {'error': {'code': 'rate_limit_exceeded', 'message': 'slow'}});
      expect(await client().ask('m', parts, item), isA<AiWait>());
      reply = (_) => (429, {'error': {'message': 'Rate limit exceeded: free-models-per-day.'}});
      expect(await client().ask('m', parts, item), isA<AiSpent>());
      for (final (s, b, code) in <(int, Object, ErrorCode)>[
        (401, <String, Object?>{}, ErrorCode.aiKey),
        (402, <String, Object?>{}, ErrorCode.aiQuota),
        (429, {'error': {'code': 'credit_balance_exhausted', 'message': 'x'}}, ErrorCode.aiQuota),
        (400, {'error': {'message': 'bad'}}, ErrorCode.aiResponse),
        (302, <String, Object?>{}, ErrorCode.aiResponse),
      ]) {
        reply = (_) => (s, b);
        expect(await error(() => client().ask('m', parts, item)), code, reason: '$s');
      }
    });
    test('a model without schemas gets the schema as text', () async {
      reply = (q) => q.body.containsKey('response_format')
          ? (400, {'error': {'message': 'response_format is not supported'}})
          : (200, stream(['<think>[1]</think>Here: ```json\n{"items":[{"a":"b"}]}\n```'], 'stop'));
      final c = client(AiService.other);
      expect(parseItems(text(await c.ask('m', parts, item))), [{'a': 'b'}]);
      expect(jsonEncode(got.last.body), contains('fits this JSON schema'));
      await c.ask('m', parts, item);
      expect(got, hasLength(3), reason: 'it is remembered');
    });
    test('models of OpenAI', () async {
      reply = (_) => (200, {'data': [for (final m in ['gpt-6-luna', 'gpt-6.1-sol', 'gpt-6.2-sol', 'gpt-6.3-astra', 'gpt-5.6-sol', 'whisper-1', 'gpt-image-2', 'gpt-5.3-codex', 'gpt-6-2026-01-01']) {'id': m}]});
      expect(await client().models(images: true), ['gpt-6.2-sol', 'gpt-6.1-sol']);
      expect((await client().choices()).first, 'gpt-6.3-astra');
      expect(await client().choices(), isNot(contains('gpt-5.3-codex')));
    });
    test('OpenRouter: free, large enough, schema first; the key is really checked', () async {
      Map<String, Object?> m(String id, int created, {int context = 200000, bool strict = false, List<String> input = const ['text'], List<String> output = const ['text']}) =>
          {'id': id, 'created': created, 'context_length': context, 'architecture': {'input_modalities': input, 'output_modalities': output}, 'supported_parameters': [if (strict) 'structured_outputs']};
      reply = (q) => q.path == '/key'
          ? (200, <String, Object?>{})
          : (200, {'data': [
              m('a/loose:free', 9), m('a/old:free', 1, strict: true), m('a/new:free', 5, strict: true, input: ['text', 'image']), m('a/paid', 10, strict: true),
              m('l/lfm-3-1.7b:free', 8, strict: true), m('s/toolcall:free', 8, strict: true), m('a/short:free', 8, strict: true, context: 8000),
              m('g/music:free', 8, output: ['audio']), m('~a/new-latest:free', 8, strict: true), m('g/gemma-31b-it:free', 3),
            ]});
      final c = client(AiService.openRouter);
      expect(await c.models(images: false), ['a/new:free', 'a/old:free', 'a/loose:free', 'g/gemma-31b-it:free']);
      expect(await c.models(images: true), ['a/new:free']);
      expect(c.free, isTrue);
      expect(OpenAiClient(AiService.openRouter, 'k', model: 'a/paid').free, isFalse);
      reply = (q) => q.path == '/key' ? (401, <String, Object?>{}) : (200, {'data': <Object>[]});
      expect(await error(() => client(AiService.openRouter).choices()), ErrorCode.aiKey);
    });
    test('addresses', () {
      expect(OpenAiClient.address(' api.groq.com/openai/v1/ '), 'https://api.groq.com/openai/v1');
      expect(OpenAiClient.address('https://api.x.com/v1/chat/completions'), 'https://api.x.com/v1');
      for (final bad in ['http://api.x.com/v1', '', 'https://u:p@x.com', 'ftp://x.com', 'localhost']) {
        expect(OpenAiClient.address(bad), isNull, reason: bad);
      }
    });
  });

  group('Gemini', () {
    AiTeam team() => AiTeam(GeminiClient(apiKey: 'k', base: base), wait: (_) async {});
    Future<Result<List<Flash>>> cards() => createCards(team(), text: 'x', kind: AiKind.both, count: 5, language: 'Deutsch');
    final list = {'models': [for (final n in ['gemini-3-flash', 'gemini-4-flash', 'gemini-4-flash-lite', 'gemini-4-pro']) {'name': 'models/$n', 'supportedGenerationMethods': ['generateContent']}]};
    Object ok(Object cards) => {'candidates': [{'finishReason': 'STOP', 'content': {'parts': [{'text': 'hm', 'thought': true}, {'text': jsonEncode(cards)}]}}]};
    test('valid cards only; a retired model is replaced; own way of writing schemas', () async {
      reply = (q) => q.path == '/models' ? (200, list) : q.path.contains('gemini-4-flash:') ? (404, <String, Object?>{}) : (200, ok([
            {'kind': 'question', 'front': 'a', 'back': 'b'},
            {'kind': 'reading', 'front': 'h', 'back': 't'},
            {'kind': 'question', 'front': '', 'back': 'b'},
            7,
          ]));
      expect((await cards()).valueOrNull!.map((c) => c.type), [CardType.basic, CardType.reading]);
      expect(got.last.path, '/models/gemini-3-flash:streamGenerateContent');
      final schema = (got.last.body['generationConfig'] as Map)['responseSchema'] as Map;
      expect(schema['type'], 'ARRAY');
      expect(((schema['items'] as Map)['properties'] as Map)['kind'], {'type': 'STRING', 'enum': ['question', 'reading']});
      expect(jsonEncode(schema), isNot(contains('additionalProperties')));
    });
    test('failures', () async {
      for (final (s, b, code) in <(int, Object, ErrorCode)>[
        (429, <String, Object?>{}, ErrorCode.aiQuota),
        (403, <String, Object?>{}, ErrorCode.aiKey),
        (400, {'error': {'message': 'API_KEY_INVALID'}}, ErrorCode.aiKey),
        (500, <String, Object?>{}, ErrorCode.aiResponse),
        (200, ok('no list'), ErrorCode.aiResponse),
      ]) {
        reply = (q) => q.path == '/models' ? (200, list) : (s, b);
        expect((await cards()).errorOrNull?.errorCode, code, reason: '$s');
      }
      reply = (_) => (400, {'error': {'message': 'API_KEY_INVALID'}});
      expect((await cards()).errorOrNull?.errorCode, ErrorCode.aiKey);
    });
  });

  test('Gemini: a streamed answer is put together, a broken one is a fault', () async {
    String event(String text, [String? end]) => jsonEncode({'candidates': [{'content': {'parts': [{'text': text}]}, 'finishReason': ?end}]});
    var events = [event('[{"a":'), event('"b"}]'), event('', 'STOP')];
    final s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((r) async {
      expect(r.uri.queryParameters['alt'], 'sse');
      await r.drain<void>();
      r.response.headers.contentType = ContentType('text', 'event-stream');
      r.response.write([for (final e in events) 'data: $e\r\n\r\n'].join());
      await r.response.close();
    });
    final c = GeminiClient(apiKey: 'k', base: 'http://127.0.0.1:${s.port}');
    expect(parseItems((await c.ask('m', const [AiText('x')], item) as AiReply).text), [{'a': 'b'}]);
    events = events.sublist(0, 2);
    expect(await c.ask('m', const [AiText('x')], item), isA<AiFault>());
    await s.close(force: true);
  });

  group('patience', () {
    test('a broken connection is waited for only in long work', () async {
      var n = 0;
      AiAnswer flaky(String _) => n++ < 5 ? throw const SocketException('gone') : const AiReply('{"items":[]}');
      final waits = <int>[], seen = <bool>[];
      final t = AiTeam(Fake(AiService.gemini, ['g1'], flaky), wait: (d) async => waits.add(d.inSeconds))
        ..patient = true
        ..onWait = seen.add;
      expect(await t.ask(AiRole.write, const [], item), isEmpty);
      expect(waits, [5, 10, 20, 40, 60]);
      expect(seen, [for (var i = 0; i < 5; i++) ...[true, false]]);
      n = 0;
      await expectLater(AiTeam(Fake(AiService.gemini, ['g1'], flaky), wait: (_) async {}).ask(AiRole.write, const [], item),
          throwsA(isA<SocketException>()));
    });
    test('models that are asked too often rest and are asked again', () async {
      var n = 0;
      final f = Fake(AiService.gemini, ['g1', 'g2'], (_) => n++ < 12 ? const AiWait(Duration(seconds: 30)) : const AiReply('{"items":[]}'));
      final t = AiTeam(f, wait: (_) async {})..patient = true;
      expect(await t.ask(AiRole.write, const [], item), isEmpty);
    });
    test('stop ends a wait at once', () async {
      final t = AiTeam(Fake(AiService.gemini, ['g1'], (_) => const AiFault(503)), wait: (_) => Completer<void>().future)..patient = true;
      final r = expectLater(t.ask(AiRole.write, const [], item), throwsA(isA<Halted>()));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      t.halt();
      await r;
    });
  });

  group('two together', () {
    AiAnswer ok(String _) => const AiReply('{"items":[]}');
    AiAnswer spent(String _) => const AiSpent();
    AiTeam team(Fake a, [Fake? b]) => AiTeam(a, checker: b, wait: (_) async {});
    test('one writes, the other checks', () async {
      final a = Fake(AiService.gemini, ['g1', 'g2'], ok), b = Fake(AiService.claude, ['c1'], ok);
      final t = team(a, b);
      await t.ask(AiRole.write, const [], item);
      await t.ask(AiRole.check, const [], item);
      expect([a.asked, b.asked], [['g1'], ['c1']]);
    });
    test('alone: another model of the same service checks, a chosen single model checks itself', () async {
      final a = Fake(AiService.gemini, ['g1', 'g2'], ok);
      final t = team(a);
      await t.ask(AiRole.write, const [], item);
      await t.ask(AiRole.check, const [], item);
      expect(a.asked, ['g1', 'g2']);
      final one = Fake(AiService.claude, ['c1'], ok);
      final u = team(one);
      await u.ask(AiRole.write, const [], item);
      await u.ask(AiRole.check, const [], item);
      expect(one.asked, ['c1', 'c1']);
    });
    test('work moves to the other service only where that is free', () async {
      final free = Fake(AiService.gemini, ['g1'], spent), paid = Fake(AiService.claude, ['c1'], ok);
      expect(await error(() => team(free, paid).ask(AiRole.write, const [], item)), ErrorCode.aiQuota);
      expect(paid.asked, isEmpty, reason: 'nobody pays for what they did not choose');
      final p = Fake(AiService.claude, ['c1'], spent), f = Fake(AiService.gemini, ['g1'], ok);
      await team(p, f).ask(AiRole.write, const [], item);
      expect(f.asked, ['g1']);
    });
    test('a limit is waited for, a fault is tried elsewhere, both end', () async {
      var n = 0;
      final waits = <Duration>[];
      final a = Fake(AiService.gemini, ['g1'], (_) => n++ == 0 ? const AiWait(Duration(seconds: 5)) : ok(''));
      await AiTeam(a, wait: (d) async => waits.add(d)).ask(AiRole.write, const [], item);
      expect(waits, [const Duration(seconds: 5)]);
      final b = Fake(AiService.gemini, ['g1', 'g2'], (m) => m == 'g1' ? const AiFault(503) : ok(''));
      await team(b).ask(AiRole.write, const [], item);
      expect(b.asked, ['g1', 'g1', 'g2']);
      expect(await error(() => team(Fake(AiService.gemini, ['g1'], (_) => const AiWait())).ask(AiRole.write, const [], item)), ErrorCode.aiQuota);
      expect(await error(() => team(Fake(AiService.gemini, ['g1'], (_) => const AiFault(500))).ask(AiRole.write, const [], item)), ErrorCode.aiResponse);
    });
  });
}
