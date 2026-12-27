import 'package:flutter/services.dart';

/// Small Android helpers implemented in MainActivity.kt.
class Native {
  static const _c = MethodChannel('rasikh/native');

  /// Text another app shared with us; delivered once.
  static Future<String?> takeSharedText() => _call<String>('takeSharedText');

  static void onSharedText(void Function() f) => _c.setMethodCallHandler((c) async {
        if (c.method == 'sharedText') f();
      });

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
