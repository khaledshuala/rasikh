import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/result.dart';
import 'claude.dart';
import 'gemini.dart';
import 'open_ai.dart';

/// The AI services a user can connect with an account of their own.
enum AiService {
  gemini('Google Gemini', free: true, keyUrl: 'https://aistudio.google.com/apikey'),
  openRouter('OpenRouter', free: true, keyUrl: 'https://openrouter.ai/settings/keys'),
  claude('Claude', free: false, keyUrl: 'https://platform.claude.com/settings/keys'),
  openAi('ChatGPT (OpenAI)', free: false, keyUrl: 'https://platform.openai.com/api-keys'),
  other('OpenAI API', free: false, keyUrl: '');

  const AiService(this.label, {required this.free, required this.keyUrl});
  final String label;

  /// Works without paying when the model is chosen automatically.
  final bool free;
  final String keyUrl;
}

/// What a user entered for one service. An empty [model] lets the app choose.
class AiAccount {
  const AiAccount(this.service, this.key, {this.model = '', this.base = ''});
  final AiService service;
  final String key, model, base;
}

sealed class AiPart {
  const AiPart();
}

class AiText extends AiPart {
  const AiText(this.text);
  final String text;
}

class AiImage extends AiPart {
  const AiImage(this.bytes, this.mime);
  final List<int> bytes;
  final String mime;
}

/// The outcome of one request. A wrong key or an empty account is thrown instead.
sealed class AiAnswer {
  const AiAnswer();
}

class AiReply extends AiAnswer {
  const AiReply(this.text);
  final String text;
}

/// Cut off, refused or too long; a smaller part may work.
class AiCut extends AiAnswer {
  const AiCut(this.reason);
  final String reason;
}

/// Too many requests at the moment.
class AiWait extends AiAnswer {
  const AiWait([this.after = const Duration(seconds: 20)]);
  final Duration after;
}

/// This model cannot be used any more: its allowance is used up or it was retired.
class AiSpent extends AiAnswer {
  const AiSpent();
}

class AiFault extends AiAnswer {
  const AiFault(this.status);
  final int status;
}

/// The answer was cut off or refused; a smaller part of the material may work.
class TooMuch implements Exception {
  const TooMuch(this.reason);
  final String reason;
}

/// The user stopped the work.
class Halted implements Exception {
  const Halted();
}

/// One AI service with the key of the user. Requests go straight from the phone to that service.
abstract class AiClient {
  AiClient(this.apiKey, {this.model = ''});
  final String apiKey;

  /// The model the user chose; empty when the app chooses.
  final String model;

  AiService get service;
  String get name => service.label;

  /// False when using it may cost the user money.
  bool get free => service.free;

  static AiClient of(AiAccount a) => switch (a.service) {
        AiService.gemini => GeminiClient(apiKey: a.key, model: a.model),
        AiService.claude => ClaudeClient(a.key, model: a.model),
        AiService.openRouter || AiService.openAi || AiService.other =>
          OpenAiClient(a.service, a.key, model: a.model, base: a.base.isEmpty ? null : a.base),
      };

  /// Every model the user can choose from.
  Future<List<String>> choices();

  /// The models to use when the user chose none, best first.
  Future<List<String>> automatic({required bool images});

  Future<List<String>> models({required bool images}) async => model.isEmpty ? await automatic(images: images) : [model];

  /// Asks for a list of objects described by [item], a JSON schema of strings, numbers, booleans and lists.
  Future<AiAnswer> ask(String model, List<AiPart> parts, Map<String, Object?> item);

  Never wrongKey() => fail(ErrorCode.aiKey, 'مفتاح {ai} غير صحيح أو لا يملك الصلاحية.', {'ai': name});
  Never noMoney() => fail(ErrorCode.aiQuota, 'لا يوجد رصيد كافٍ في حسابك لدى {ai}.', {'ai': name});
  Never refused(int status, String why) => fail(ErrorCode.aiResponse, 'لم تقبل {ai} الطلب: {why}',
      {'ai': name, 'status': status, 'why': why.isEmpty ? '$status' : why.substring(0, why.length.clamp(0, 160))});

  static Map<String, Object?> listSchema(Map<String, Object?> item) => {
        'type': 'object',
        'properties': {'items': {'type': 'array', 'items': item}},
        'required': ['items'],
        'additionalProperties': false,
      };
}

typedef AiHttp = ({int status, Object? json, List<Map<String, Object?>> events, HttpHeaders headers});

/// Sends one request. A streamed answer arrives as its events, so long answers do not run into a timeout.
Future<AiHttp> aiHttp(String method, String url, Map<String, String> headers, [Object? body]) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.openUrl(method, Uri.parse(url));
    req.followRedirects = false; // the key must not travel to another address
    headers.forEach(req.headers.set);
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close().timeout(const Duration(minutes: 5));
    final text = res.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).timeout(const Duration(minutes: 5));
    if (res.headers.contentType?.mimeType == 'text/event-stream') {
      final events = <Map<String, Object?>>[];
      await for (final line in text.transform(const LineSplitter())) {
        if (!line.startsWith('data:')) continue;
        if (_json(line.substring(5)) case final Map<String, Object?> e) events.add(e);
      }
      return (status: res.statusCode, json: null, events: events, headers: res.headers);
    }
    return (status: res.statusCode, json: _json(await text.join()), events: const <Map<String, Object?>>[], headers: res.headers);
  } finally {
    client.close(force: true);
  }
}

Object? _json(String s) {
  try {
    return jsonDecode(s);
  } on FormatException {
    return null;
  }
}

/// Seconds the service asks to wait, null when it names none.
Duration? retryAfter(HttpHeaders h) {
  final s = double.tryParse(h.value('retry-after') ?? '');
  return s == null ? null : Duration(seconds: s.ceil() + 1);
}

/// The objects in an answer: a bare list or `{"items": [...]}`, also between other text.
List<Map<String, Object?>>? parseItems(String text) {
  final s = text.replaceAll(RegExp(r'<think>.*?</think>', dotAll: true), '');
  final a = s.indexOf(RegExp(r'[\[{]')), b = s.lastIndexOf(RegExp(r'[\]}]'));
  if (a < 0 || b < a) return null;
  var v = _json(s.substring(a, b + 1));
  if (v case {'items': final List<Object?> items}) v = items;
  return v is List ? v.whereType<Map<String, Object?>>().toList() : null;
}

enum AiRole { write, check }

/// One or two services working together: one writes, the other checks. With a single service
/// a second model of it checks, when there is one.
class AiTeam {
  AiTeam(this.writer, {this.checker, this.wait = Future<void>.delayed});
  final AiClient writer;
  final AiClient? checker;
  final Future<void> Function(Duration) wait;

  final _used = <(AiClient, String)>{};
  (AiClient, String)? _wrote;

  /// The services of a role in the order they are tried. Work moves to the other service
  /// only where that is free: nobody pays for something they did not choose.
  Future<List<(AiClient, String)>> _line(AiRole role, {required bool images}) async {
    final first = role == AiRole.check ? checker ?? writer : writer;
    final second = identical(first, writer) ? checker : writer;
    final all = [
      for (final m in await first.models(images: images)) (first, m),
      if (second != null && second.free)
        for (final m in await second.models(images: images)) (second, m),
    ];
    // Whoever wrote should not check, as long as there is somebody else.
    if (role == AiRole.check && all.remove(_wrote)) all.add(_wrote!);
    return all;
  }

  /// For long work that nobody watches: a broken connection or a busy service is waited for, up to about ten minutes.
  /// Otherwise the user sees the problem soon.
  var patient = false;

  /// Models that were asked too often and may be asked again after a pause.
  final _tired = <(AiClient, String)>{};
  final _halt = Completer<Never>()..future.ignore();

  /// Told true while the team waits for the connection or for a busy service, and false when it goes on.
  void Function(bool waiting)? onWait;

  /// Ends the running request and every wait at once with [Halted].
  void halt() {
    if (!_halt.isCompleted) _halt.completeError(const Halted());
  }

  Future<T> _orHalt<T>(Future<T> f) => Future.any([f, _halt.future]);

  Future<void> _pause(Duration d) async {
    onWait?.call(true);
    try {
      await _orHalt(wait(d));
    } finally {
      onWait?.call(false);
    }
  }

  /// 5, 10, 20, 40 and then 60 seconds.
  static Duration _delay(int n) => Duration(seconds: n > 4 ? 60 : 5 << (n - 1));

  /// Runs [f] again while the connection is broken.
  Future<T> _connected<T>(Future<T> Function() f) async {
    for (var n = 1;; n++) {
      try {
        return await _orHalt(f());
      } on IOException {
        if (n > (patient ? 12 : 1)) rethrow;
      } on TimeoutException {
        if (n > (patient ? 3 : 0)) rethrow;
      }
      await _pause(_delay(n));
    }
  }

  Future<List<Map<String, Object?>>> ask(AiRole role, List<AiPart> parts, Map<String, Object?> item) async {
    final images = parts.any((p) => p is AiImage);
    var line = await _connected(() => _line(role, images: images));
    final first = role == AiRole.check ? checker ?? writer : writer;
    if (line.isEmpty) fail(ErrorCode.aiResponse, images ? 'لا يوجد لدى {ai} نموذج يقرأ الصور.' : 'لا يوجد لدى {ai} نموذج مناسب الآن.', {'ai': first.name});
    final all = List.of(line);
    var waits = 0, faults = 0, rests = 0;
    while (true) {
      line.removeWhere((m) => _used.contains(m) || _tired.contains(m));
      if (line.isEmpty) {
        line = all.where((m) => !_used.contains(m)).toList();
        if (line.isEmpty || ++rests > (patient ? 5 : 0)) {
          fail(ErrorCode.aiQuota, 'انتهت حصتك لدى {ai} الآن. أكمل لاحقاً من حيث توقفت.', {'ai': first.name});
        }
        await _pause(const Duration(seconds: 60));
        _tired.clear();
      }
      final now = line.first;
      switch (await _connected(() => now.$1.ask(now.$2, parts, item))) {
        case AiReply(:final text):
          if (role == AiRole.write) _wrote = now;
          return parseItems(text) ?? (throw const TooMuch('FORMAT'));
        case AiCut(:final reason):
          throw TooMuch(reason);
        case AiWait(:final after):
          if (after > const Duration(minutes: 10)) {
            _used.add(now);
          } else if (after > const Duration(seconds: 90) || waits >= 3) {
            _tired.add(now);
            waits = 0;
          } else {
            waits++;
            await _pause(after);
          }
        case AiSpent():
          _used.add(now);
        case AiFault(:final status):
          if (++faults > (patient ? 9 : 3)) fail(ErrorCode.aiResponse, 'خدمة {ai} لا تستجيب الآن. حاول لاحقاً.', {'ai': now.$1.name, 'status': status});
          if (faults.isEven && line.length > 1) line.add(line.removeAt(0));
          await _pause(_delay(faults));
      }
    }
  }
}
