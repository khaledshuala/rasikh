import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../ui/markup.dart';

/// Best guess of the language of [text] for the phone's reader.
String guessLanguage(String text) {
  final arabic = RegExp('[\u0600-\u06FF]').allMatches(text).length;
  final latin = RegExp('[A-Za-zÄÖÜäöüß]').allMatches(text).length;
  if (arabic >= latin && arabic > 0) return 'ar';
  final n = ' ${text.toLowerCase().replaceAll(RegExp(r'[^a-zäöüß]+'), ' ')} ';
  final de = RegExp(r'[äöüß]| (?:der|die|das|und|nicht|ist|mit|bei|von|ein|eine|wie|welche|was|nach|oder|im|zu)(?= )')
      .allMatches(n)
      .length;
  final en = RegExp(r' (?:the|and|is|with|for|you|of|what|which|how|to|in|a|an)(?= )').allMatches(n).length;
  return de > en ? 'de-DE' : 'en-US';
}

/// Reads aloud and listens with the services of the phone.
class Speech {
  final _tts = FlutterTts();
  final _stt = SpeechToText();
  var _ready = false;

  Future<void> speak(String text, {String lang = '', double rate = 0.5}) async {
    final plain = plainText(text);
    if (plain.isEmpty) return;
    if (!_ready) {
      await _tts.awaitSpeakCompletion(true);
      _ready = true;
    }
    await _tts.stop();
    await _tts.setLanguage(lang.isEmpty ? guessLanguage(plain) : lang);
    await _tts.setSpeechRate(rate);
    // Android refuses longer texts in one go.
    await _tts.speak(plain.length > 3900 ? plain.substring(0, 3900) : plain);
  }

  Future<void> stop() => _tts.stop();

  /// Listens once. Returns false when the phone has no speech service or permission is denied.
  Future<bool> listen({required String lang, required void Function(String text, bool done) onText}) async {
    try {
      if (!await _stt.initialize(onStatus: (_) {}, onError: (_) => onText('', true))) return false;
      final want = lang.split('-').first;
      final locales = await _stt.locales();
      final match = locales.where((l) => l.localeId.replaceAll('_', '-').split('-').first == want).firstOrNull;
      await _stt.listen(
        onResult: (r) => onText(r.recognizedWords, r.finalResult),
        listenOptions: SpeechListenOptions(
          localeId: match?.localeId,
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 4),
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopListening() => _stt.stop();
}
