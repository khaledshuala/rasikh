import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../core/result.dart';
import '../l10n/tr.dart';

/// Loads data and reloads it whenever the store changes, keeping the old view meanwhile.
class Live<T> extends StatefulWidget {
  const Live({super.key, required this.load, required this.builder, this.listenable});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data) builder;
  final Listenable? listenable;
  @override
  State<Live<T>> createState() => LiveState<T>();
}

class LiveState<T> extends State<Live<T>> {
  T? _data;
  Object? _error;
  var _run = 0;
  Listenable get _source => widget.listenable ?? App.I.store;

  @override
  void initState() {
    super.initState();
    _source.addListener(reload);
    reload();
  }

  @override
  void dispose() {
    _source.removeListener(reload);
    super.dispose();
  }

  Future<void> reload() async {
    final run = ++_run;
    try {
      final d = await widget.load();
      if (mounted && run == _run) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      debugPrint('load: $e');
      if (mounted && run == _run) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d != null) return widget.builder(context, d);
    if (_error != null) return EmptyState(icon: Icons.error_outline, text: tr('تعذّر تحميل البيانات. أعد فتح التطبيق.'));
    return const Center(child: CircularProgressIndicator());
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
            if (action != null) ...[const SizedBox(height: 20), action!],
          ]),
        ),
      );
}

void toast(BuildContext context, String text, {String? undoLabel, VoidCallback? onUndo}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text),
      behavior: SnackBarBehavior.floating,
      action: onUndo == null ? null : SnackBarAction(label: undoLabel ?? tr('تراجع'), onPressed: onUndo),
    ));
}

/// What the user reads; the message may name the service that failed.
String errorText(AppError e) => tr(e.message, {for (final k in const ['ai', 'why']) k: e.debugContext[k] ?? ''});

void showError(BuildContext context, AppError e) {
  debugPrint(e.toString());
  toast(context, errorText(e));
}

Future<bool> confirm(BuildContext context, String title, String body, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('إلغاء'))),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(c).colorScheme.error, foregroundColor: Theme.of(c).colorScheme.onError),
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> askText(BuildContext context, String title, {String initial = '', String? hint}) =>
    showDialog<String>(context: context, builder: (c) => _TextDialog(title: title, initial: initial, hint: hint));

class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, required this.initial, this.hint});
  final String title, initial;
  final String? hint;
  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _c = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _done() {
    final t = _c.text.trim();
    if (t.isNotEmpty) Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
            controller: _c, autofocus: true, decoration: InputDecoration(hintText: widget.hint), onSubmitted: (_) => _done()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء'))),
          FilledButton(onPressed: _done, child: Text(tr('حفظ'))),
        ],
      );
}

/// Short wait: minutes, hours, days, months.
String waitLabel(Duration d) {
  if (d.inMinutes < 60) return tr('{n} د', {'n': d.inMinutes < 1 ? 1 : d.inMinutes});
  if (d.inHours < 24) return tr('{n} س', {'n': d.inHours});
  final days = (d.inHours / 24).round();
  if (days < 60) return tr('{n} يوم', {'n': days});
  if (days < 700) return tr('{n} شهر', {'n': (days / 30.4).round()});
  return tr('{n} سنة', {'n': (days / 365).toStringAsFixed(1)});
}

String dateLabel(DateTime d) {
  final l = d.toLocal();
  String two(int n) => '$n'.padLeft(2, '0');
  // Isolated so the order stays day.month.year inside right-to-left text.
  return '\u2066${two(l.day)}.${two(l.month)}.${l.year}\u2069';
}

String timeSpent(int ms) {
  final m = (ms / 60000).round();
  return m < 60 ? tr('{n} د', {'n': m}) : tr('{h} س {m} د', {'h': m ~/ 60, 'm': m % 60});
}

class Ring extends StatelessWidget {
  const Ring({super.key, required this.value, required this.size, this.stroke = 7, this.color, this.child});
  final double value, size, stroke;
  final Color? color;
  final Widget? child;
  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: Stack(alignment: Alignment.center, children: [
          SizedBox.square(
            dimension: size - stroke,
            child: CircularProgressIndicator(
              value: value.clamp(0, 1),
              strokeWidth: stroke,
              strokeCap: StrokeCap.round,
              color: color,
              backgroundColor: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: .4),
            ),
          ),
          ?child,
        ]),
      );
}

/// Images of a card side; tap to zoom.
class MediaImages extends StatelessWidget {
  const MediaImages(this.names, {super.key, this.height = 200});
  final List<String> names;
  final double height;
  @override
  Widget build(BuildContext context) => names.isEmpty
      ? const SizedBox.shrink()
      : Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
          for (final n in names)
            GestureDetector(
              onTap: () => openImage(context, App.I.store.mediaFile(n)),
              child: ClipRRect(borderRadius: BorderRadius.circular(12), child: mediaImage(App.I.store.mediaFile(n), height: height)),
            ),
        ]);
}

Widget mediaImage(File f, {double? height, BoxFit fit = BoxFit.contain}) => Image.file(
      f,
      height: height,
      fit: fit,
      errorBuilder: (c, _, _) => SizedBox(
          height: height == null ? 80 : height.clamp(48, 80), width: 80, child: const Icon(Icons.broken_image_outlined)),
    );

void openImage(BuildContext context, File f) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: InteractiveViewer(maxScale: 8, child: SizedBox.expand(child: mediaImage(f))),
      ),
    ));

Future<T?> push<T>(BuildContext context, Widget page) =>
    Navigator.push<T>(context, MaterialPageRoute(builder: (_) => page));

/// Centres content on tablets.
class Narrow extends StatelessWidget {
  const Narrow({super.key, required this.child, this.width = 720});
  final Widget child;
  final double width;
  @override
  Widget build(BuildContext context) =>
      Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child));
}

Widget heading(BuildContext c, String t, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
      child: Row(children: [
        Expanded(child: Text(t, style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
        ?trailing,
      ]),
    );
