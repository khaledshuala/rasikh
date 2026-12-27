import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import 'common.dart';
import 'theme.dart';

List<String> confidenceLabels({bool reading = false}) => reading
    ? [tr('لم أفهم'), tr('قليلاً'), tr('فهمت'), tr('جيداً'), tr('تماماً')]
    : [tr('لا أعرف'), tr('بصعوبة'), tr('عرفت'), tr('بسهولة'), tr('راسخة')];

/// Five answer buttons, always from 1 (left) to 5 (right) like the digits on a keyboard.
class RatingBar extends StatelessWidget {
  const RatingBar({super.key, required this.onRate, this.waits, this.reading = false});
  final void Function(int confidence) onRate;
  final List<Duration>? waits;
  final bool reading;

  @override
  Widget build(BuildContext context) {
    final colors = RasikhColors.of(context).confidence;
    final labels = confidenceLabels(reading: reading);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(children: [
        for (var i = 0; i < 5; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Material(
                color: colors[i],
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onRate(i + 1);
                  },
                  child: Semantics(
                    button: true,
                    label: '${i + 1}, ${labels[i]}',
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text('${i + 1}',
                            style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700, height: 1.2)),
                        FittedBox(child: Text(labels[i], style: const TextStyle(color: Colors.white, fontSize: 12.5))),
                        if (waits != null)
                          FittedBox(
                              child: Text(waitLabel(waits![i]),
                                  style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w500))),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}
