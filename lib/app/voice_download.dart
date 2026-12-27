import 'package:flutter/foundation.dart';

import '../core/result.dart';
import '../io/voice_pack.dart';

/// The one download of the natural voices; it goes on when the user leaves the screen.
class VoiceDownload extends ChangeNotifier {
  VoiceDownload(this.pack);
  final VoicePack pack;

  var _busy = false, _cancelled = false;
  double? _progress;
  AppError? _error;

  bool get busy => _busy;

  /// 0 to 1, or null while the files are unpacked.
  double? get progress => _progress;
  AppError? get error => _error;

  Future<void> start() async {
    if (_busy) return;
    _busy = true;
    _cancelled = false;
    _progress = 0;
    _error = null;
    notifyListeners();
    final r = await pack.install((p) {
      // A redraw for every hundredth is enough.
      if (p != null && _progress != null && p < 1 && p - _progress! < .01) return;
      _progress = p;
      notifyListeners();
    }, cancelled: () => _cancelled);
    _busy = false;
    _error = _cancelled ? null : r.errorOrNull;
    if (_error != null) debugPrint('$_error');
    notifyListeners();
  }

  void cancel() => _cancelled = true;

  Future<void> remove() async {
    if (_busy) return;
    await pack.remove();
    notifyListeners();
  }
}
