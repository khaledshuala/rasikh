import 'package:flutter/services.dart';

/// Small Android helpers implemented in MainActivity.kt.
class Native {
  static const _c = MethodChannel('rasikh/native');

  /// Text another app shared with us; delivered once.
  static Future<String?> takeSharedText() => _call<String>('takeSharedText');

  static void listen({required void Function() sharedText, required void Function() stopReading, required void Function() stopBook}) =>
      _c.setMethodCallHandler((c) async {
        if (c.method == 'sharedText') sharedText();
        if (c.method == 'stopReading') stopReading();
        if (c.method == 'stopBook') stopBook();
      });

  /// While something is read aloud the screen stays on, and the reading goes on when the phone is locked.
  static Future<void> reading(bool on, {required String title, required String stop}) =>
      _call('reading', {'on': on, 'title': title, 'stop': stop});

  /// While a book is worked through, the work goes on in the background.
  static Future<void> book(bool on, {required String title, required String stop}) =>
      _call('book', {'on': on, 'title': title, 'stop': stop});

  /// Shows [percent] and [text] in the notification of the running book work.
  static Future<void> bookProgress(int percent, String text) => _call('bookProgress', {'percent': percent, 'text': text});

  static Future<void> keepScreenOn(bool on) => _call('keepScreenOn', on);

  static Future<void> updateWidget({required String count, required String label}) =>
      _call('updateWidget', {'count': count, 'label': label});

  static Future<bool> canInstall() async => await _call<bool>('canInstall') ?? false;
  static Future<void> openInstallPermission() => _call('openInstallPermission');
  static Future<void> installApk(String path) => _call('installApk', path);
  static Future<void> openUrl(String url) => _call('openUrl', url);

  static Future<T?> _call<T>(String m, [Object? a]) async {
    try {
      return await _c.invokeMethod<T>(m, a);
    } on MissingPluginException {
      return null; // tests
    }
  }
}
