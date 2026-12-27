import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../data/models.dart';
import '../l10n/tr.dart';
import 'common.dart';
import 'markup.dart';
import 'source_view.dart';
import 'theme.dart';

/// Question or answer text of a card, as read aloud.
String sideText(Flash c, {required bool answer, required bool backFirst}) {
  switch (c.type) {
    case CardType.reading:
      return '${c.front}.\n${c.back}';
    case CardType.cloze:
      return answer ? plainText(c.front) : clozeText(c.front, c.clozeIndex, reveal: false).replaceAll('==', '');
    case CardType.occlusion:
      return answer ? c.back : c.front;
    case CardType.basic:
      return answer == backFirst ? c.front : c.back;
  }
}

/// One side of a card with text, images and sound.
class CardFace extends StatelessWidget {
  const CardFace(this.card, {super.key, required this.answer, this.backFirst = false});
  final Flash card;
  final bool answer;
  final bool backFirst;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = card;
    final question = t.headlineSmall!.copyWith(fontWeight: FontWeight.w500, height: 1.45);
    final body = t.titleMedium!.copyWith(fontWeight: FontWeight.w400, height: 1.55);
    final column = <Widget>[];
    switch (c.type) {
      case CardType.reading:
        return ReadingBody(c);
      case CardType.cloze:
        column.add(Markup(clozeText(c.front, c.clozeIndex, reveal: answer), style: question, center: true));
        if (answer && c.back.isNotEmpty) column.addAll([const SizedBox(height: 14), Markup(c.back, style: body, center: true)]);
        column.add(MediaImages(answer ? [...c.frontImages, ...c.backImages] : c.frontImages));
      case CardType.occlusion:
        if (c.front.isNotEmpty) column.add(Markup(c.front, style: body, center: true));
        if (c.frontImages.isNotEmpty) {
          column.add(OcclusionImage(
              file: App.I.store.mediaFile(c.frontImages.first), masks: c.masks, active: c.maskIndex, reveal: answer));
        }
        if (answer && c.back.isNotEmpty) column.add(Markup(c.back, style: question, center: true));
      case CardType.basic:
        final front = answer == backFirst;
        final text = front ? c.front : c.back;
        final long = text.length > 90 || text.contains('\n');
        if (text.isNotEmpty) column.add(Markup(text, style: long ? body : question, center: !long));
        column.add(MediaImages(front ? c.frontImages : c.backImages));
    }
    final audio = c.type != CardType.basic
        ? (answer ? c.backAudio : c.frontAudio)
        : (answer == backFirst ? c.frontAudio : c.backAudio);
    if (audio.isNotEmpty) column.add(AudioButton(App.I.store.mediaFile(audio)));
    if (answer && c.source != null) column.add(SourceChip(c.source!));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final w in column) Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: w)],
    );
  }
}

class ReadingBody extends StatelessWidget {
  const ReadingBody(this.card, {super.key});
  final Flash card;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Markup(card.front, style: t.headlineSmall!.copyWith(fontWeight: FontWeight.w700, height: 1.35)),
      const SizedBox(height: 14),
      Markup(card.back, style: t.bodyLarge!.copyWith(fontSize: 17, height: 1.6)),
      if (card.frontImages.isNotEmpty || card.backImages.isNotEmpty) ...[
        const SizedBox(height: 14),
        MediaImages([...card.frontImages, ...card.backImages], height: 240),
      ],
      if (card.frontAudio.isNotEmpty) AudioButton(App.I.store.mediaFile(card.frontAudio)),
      if (card.source != null) SourceChip(card.source!),
    ]);
  }
}

class OcclusionImage extends StatelessWidget {
  const OcclusionImage({super.key, required this.file, required this.masks, required this.active, required this.reveal});
  final File file;
  final List<Mask> masks;
  final int active;
  final bool reveal;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .5),
          child: InteractiveViewer(
            maxScale: 5,
            child: Stack(children: [
              mediaImage(file),
              Positioned.fill(
                child: CustomPaint(
                    painter: MaskPainter(masks, active: active, reveal: reveal, colors: RasikhColors.of(context))),
              ),
            ]),
          ),
        ),
      );
}

class MaskPainter extends CustomPainter {
  MaskPainter(this.masks, {required this.active, required this.reveal, required this.colors});
  final List<Mask> masks;
  final int active;
  final bool reveal;
  final RasikhColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (i, m) in masks.indexed) {
      final r = RRect.fromRectAndRadius(
          Rect.fromLTWH(m.x * size.width, m.y * size.height, m.w * size.width, m.h * size.height), const Radius.circular(4));
      if (i == active && reveal) {
        canvas.drawRRect(r, Paint()..color = colors.accent..style = PaintingStyle.stroke..strokeWidth = 3);
      } else {
        canvas.drawRRect(r, Paint()..color = i == active ? colors.accent : const Color(0xFF6C7A73));
      }
    }
  }

  @override
  bool shouldRepaint(MaskPainter o) => o.masks != masks || o.active != active || o.reveal != reveal;
}

class AudioButton extends StatefulWidget {
  const AudioButton(this.file, {super.key});
  final File file;
  @override
  State<AudioButton> createState() => _AudioButtonState();
}

class _AudioButtonState extends State<AudioButton> {
  final _p = AudioPlayer();
  @override
  void dispose() {
    _p.dispose();
    super.dispose();
  }

  Future<void> _play() async {
    try {
      await _p.stop();
      await _p.play(DeviceFileSource(widget.file.path));
    } catch (_) {
      if (mounted) toast(context, tr('تعذّر تشغيل الصوت.'));
    }
  }

  @override
  Widget build(BuildContext context) => Center(
      child: OutlinedButton.icon(onPressed: _play, icon: const Icon(Icons.volume_up), label: Text(tr('تشغيل الصوت'))));
}
