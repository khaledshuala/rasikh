import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import 'common.dart';

/// "About 3 minutes left".
String timeLeft(Duration d) {
  final m = (d.inSeconds / 60).ceil();
  if (d.inSeconds < 50) return tr('أقل من دقيقة');
  if (m < 60) return tr('بقي نحو {n} د', {'n': m});
  return tr('بقي نحو {h} س {m} د', {'h': m ~/ 60, 'm': m % 60});
}

String percent(double share) => '${(share * 100).floor().clamp(0, 100)}%';

/// A circle with the share that is done in its middle.
class PercentRing extends StatelessWidget {
  const PercentRing(this.share, {super.key, this.size = 84, this.color});
  final double share, size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Semantics(
        label: percent(share),
        excludeSemantics: true,
        child: Ring(
          value: share,
          size: size,
          stroke: size / 12,
          color: color,
          child: Text(percent(share),
              textDirection: TextDirection.ltr,
              // The circle does not grow with the text size of the phone.
              textScaler: TextScaler.noScaling,
              style: TextStyle(fontSize: size / 4.4, fontWeight: FontWeight.w700)),
        ),
      );
}

/// Builds its content again every second.
class EverySecond extends StatefulWidget {
  const EverySecond(this.builder, {super.key});
  final WidgetBuilder builder;
  @override
  State<EverySecond> createState() => _EverySecondState();
}

class _EverySecondState extends State<EverySecond> {
  late final Timer _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Shows that something is going on until the returned function is called, with a share of it when [share] holds one.
/// [onStop] adds a button that ends the work.
VoidCallback showBusy(BuildContext context, String text, [ValueNotifier<double?>? share, VoidCallback? onStop]) {
  final nav = Navigator.of(context, rootNavigator: true), watch = Stopwatch()..start();
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        actions: onStop == null ? null : [TextButton(onPressed: onStop, child: Text(tr('إيقاف')))],
        content: ValueListenableBuilder(
          valueListenable: share ?? ValueNotifier<double?>(null),
          builder: (_, v, _) => Row(children: [
            v == null ? const CircularProgressIndicator() : PercentRing(v),
            const SizedBox(width: 18),
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(text),
                // The first moments say nothing about the rest.
                if (v != null && v > .05 && watch.elapsedMilliseconds > 1500)
                  Text(timeLeft(watch.elapsed * ((1 - v) / v)), style: const TextStyle(fontSize: 13)),
              ]),
            ),
          ]),
        ),
      ),
    ),
  );
  nav.push(route);
  return () {
    if (route.isActive) nav.removeRoute(route);
  };
}
