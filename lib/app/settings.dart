import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode, TimeOfDay;
import 'package:shared_preferences/shared_preferences.dart';

import '../io/ai.dart';

/// The voices with the clearest pronunciation in Arabic, German and English, best first.
const naturalVoices = [(id: 0, female: true), (id: 5, female: false), (id: 4, female: true), (id: 9, female: false)];

class Settings extends ChangeNotifier {
  Settings(this._p, [this._secret = const FlutterSecureStorage()]);
  final SharedPreferences _p;
  final FlutterSecureStorage _secret;

  static Future<Settings> load() async => Settings(await SharedPreferences.getInstance());

  void _set(String k, Object v) {
    switch (v) {
      case bool b:
        _p.setBool(k, b);
      case int i:
        _p.setInt(k, i);
      case double d:
        _p.setDouble(k, d);
      case String s:
        _p.setString(k, s);
    }
    notifyListeners();
  }

  /// `system`, `ar`, `en` or `de`.
  String get language => _p.getString('language') ?? 'system';
  set language(String v) => _set('language', v);

  ThemeMode get theme => ThemeMode.values[(_p.getInt('theme') ?? 0).clamp(0, 2)];
  set theme(ThemeMode v) => _set('theme', v.index);

  double get textScale => _p.getDouble('textScale') ?? 1.0;
  set textScale(double v) => _set('textScale', v);

  double get retention => _p.getDouble('retention') ?? 0.9;
  set retention(double v) => _set('retention', v);

  int get dailyGoal => _p.getInt('dailyGoal') ?? 30;
  set dailyGoal(int v) => _set('dailyGoal', v);

  bool get reminder => _p.getBool('reminder') ?? false;
  set reminder(bool v) => _set('reminder', v);

  TimeOfDay get reminderTime {
    final m = _p.getInt('reminderMinutes') ?? 19 * 60;
    return TimeOfDay(hour: m ~/ 60, minute: m % 60);
  }

  set reminderTime(TimeOfDay t) => _set('reminderMinutes', t.hour * 60 + t.minute);

  bool get autoSpeak => _p.getBool('autoSpeak') ?? false;
  set autoSpeak(bool v) => _set('autoSpeak', v);

  /// Number of the natural voice, or -1 for the voice of the phone.
  int get voice => _p.getInt('voice') ?? naturalVoices.first.id;
  set voice(int v) => _set('voice', v);

  /// Whether the natural voice was offered once.
  bool get voiceOffered => _p.getBool('voiceOffered') ?? false;
  set voiceOffered(bool v) => _set('voiceOffered', v);

  /// What the reader learnt about this phone; no screen depends on it.
  double? get voiceLoad => _p.getDouble('voiceLoad');
  DateTime? get readAloudAt => DateTime.tryParse(_p.getString('readAloudAt') ?? '');
  void keepReading(double? load, DateTime? at) {
    if (load != null && ((voiceLoad ?? 0) - load).abs() > load * .1) _p.setDouble('voiceLoad', load);
    if (at != null && at.difference(readAloudAt ?? DateTime(2000)).inHours > 0) _p.setString('readAloudAt', at.toIso8601String());
  }

  /// Seconds the AI needs for a page of a book.
  double? get bookPace => _p.getDouble('bookPace');
  void keepBookPace(double v) => _p.setDouble('bookPace', v);

  double get speechRate => _p.getDouble('speechRate') ?? 0.5;
  set speechRate(double v) => _set('speechRate', v);

  bool get welcomed => _p.getBool('welcomed') ?? false;
  set welcomed(bool v) => _set('welcomed', v);

  /// Language of generated cards.
  String get aiLanguage => _p.getString('aiLanguage') ?? 'العربية';
  set aiLanguage(String v) => _set('aiLanguage', v);

  /// Language of cards made from books; empty keeps the language of the book.
  String get bookLanguage => _p.getString('bookLanguage') ?? '';
  set bookLanguage(String v) => _set('bookLanguage', v);

  /// The services the user agreed to send texts to.
  bool aiConsent(AiService s) => _p.getBool('aiConsent_${s.name}') ?? (s == AiService.gemini && (_p.getBool('bookConsent') ?? false));
  void agreeTo(AiService s) => _set('aiConsent_${s.name}', true);

  /// The model the user chose for a service; empty lets the app choose.
  String aiModel(AiService s) => _p.getString('aiModel_${s.name}') ?? '';
  void setAiModel(AiService s, String model) => _set('aiModel_${s.name}', model);

  /// Address of the service the user added.
  String get aiBase => _p.getString('aiBase') ?? '';

  /// Another address is another recipient, so the user is asked again.
  void newAiBase(String v) {
    _set('aiBase', v);
    _set('aiConsent_other', false);
  }

  AiService? _service(String key) => AiService.values.asNameMap()[_p.getString(key)];

  /// Writes the cards.
  AiService? get aiWriter => _service('aiWriter');
  set aiWriter(AiService? v) => _set('aiWriter', v?.name ?? '');

  /// Checks what the first one wrote; null leaves that to another model of the same service.
  AiService? get aiChecker => _service('aiChecker');
  set aiChecker(AiService? v) => _set('aiChecker', v?.name ?? '');

  /// Encrypted with a key in the Android keystore; never part of a backup.
  Future<String> aiKey(AiService s) async {
    try {
      return await _secret.read(key: s.name) ?? '';
    } catch (_) {
      return ''; // The keystore key is gone, e.g. after moving to a new phone.
    }
  }

  Future<void> setAiKey(AiService s, String v) async {
    await (v.trim().isEmpty ? _secret.delete(key: s.name) : _secret.write(key: s.name, value: v.trim()));
    if (v.trim().isEmpty) {
      if (aiWriter == s) aiWriter = null;
      if (aiChecker == s) aiChecker = null;
    }
    notifyListeners();
  }

  /// The connected services.
  Future<List<AiAccount>> aiAccounts() async => [
        for (final s in AiService.values)
          if (await aiKey(s) case final key when key.isNotEmpty)
            AiAccount(s, key, model: aiModel(s), base: s == AiService.other ? aiBase : '')
      ];

  /// The service that writes and, when the user chose a second one, the service that checks.
  /// Empty while no service is connected.
  Future<List<AiAccount>> aiTeam() async {
    final all = await aiAccounts();
    if (all.isEmpty) return const [];
    final writer = all.where((a) => a.service == aiWriter).firstOrNull ?? all.first;
    final checker = all.where((a) => a.service == aiChecker && a != writer).firstOrNull;
    return [writer, ?checker];
  }
}
