import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode, TimeOfDay;
import 'package:shared_preferences/shared_preferences.dart';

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

  /// The user agreed to send book text to Google.
  bool get bookConsent => _p.getBool('bookConsent') ?? false;
  set bookConsent(bool v) => _set('bookConsent', v);

  /// Encrypted with a key in the Android keystore.
  Future<String> geminiKey() async {
    try {
      return await _secret.read(key: 'gemini') ?? '';
    } catch (_) {
      return ''; // The keystore key is gone, e.g. after moving to a new phone.
    }
  }

  Future<void> setGeminiKey(String v) async {
    await (v.trim().isEmpty ? _secret.delete(key: 'gemini') : _secret.write(key: 'gemini', value: v.trim()));
    notifyListeners();
  }
}
