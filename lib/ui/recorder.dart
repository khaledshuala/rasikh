import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import '../app/app.dart';
import '../l10n/tr.dart';
import 'common.dart';

/// Records from the microphone into a temporary file and hands it over.
class RecordButton extends StatefulWidget {
  const RecordButton({super.key, required this.onDone, required this.label});
  final void Function(File file) onDone;
  final String label;
  @override
  State<RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends State<RecordButton> {
  final _r = AudioRecorder();
  Timer? _tick;
  var _seconds = 0;

  bool get _on => _tick != null;

  @override
  void dispose() {
    _tick?.cancel();
    _r.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_on) {
      _tick!.cancel();
      _tick = null;
      final path = await _r.stop();
      if (mounted) setState(() {});
      if (path != null) widget.onDone(File(path));
      return;
    }
    if (!await _r.hasPermission()) {
      if (mounted) toast(context, tr('اسمح باستخدام الميكروفون للتسجيل.'));
      return;
    }
    try {
      await _r.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, numChannels: 1),
          path: p.join(App.I.temp.path, 'rec_${DateTime.now().millisecondsSinceEpoch}.m4a'));
    } catch (_) {
      if (mounted) toast(context, tr('تعذّر بدء التسجيل.'));
      return;
    }
    if (!mounted) return;
    setState(() {
      _seconds = 0;
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _seconds++));
    });
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: _toggle,
        icon: Icon(_on ? Icons.stop : Icons.mic_none, color: _on ? Theme.of(context).colorScheme.error : null),
        label: Text(_on ? '${_seconds ~/ 60}:${'${_seconds % 60}'.padLeft(2, '0')}' : widget.label),
      );
}
