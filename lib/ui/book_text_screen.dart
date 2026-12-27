import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../app/app.dart';
import '../app/books.dart';
import '../core/result.dart';
import '../io/book_ai.dart';
import '../l10n/tr.dart';
import '../logic/book_text.dart';
import 'ai_screen.dart';
import 'common.dart';
import 'deck_screen.dart' show safeFileName;
import 'markup.dart';
import 'progress.dart';

/// Reads the text of a book and shows it.
Future<void> openBookText(BuildContext context, Book book) async {
  final pages = await _read(context, book);
  if (pages != null && context.mounted) await push<void>(context, BookTextScreen(book, pages));
}

Future<List<String>?> _read(BuildContext context, Book book) async {
  final share = ValueNotifier<double?>(0);
  final close = showBusy(context, tr('يستخرج النص من الكتاب…'), share);
  final r = await App.I.books.text(book, onProgress: (v) => share.value = v);
  close();
  switch (r) {
    case Ok(:final value):
      return value;
    case Err(:final error):
      if (context.mounted) showError(context, error);
      return null;
  }
}

/// The whole text of a book, to copy it or to use it in another app.
class BookTextScreen extends StatefulWidget {
  const BookTextScreen(this.book, this.pages, {super.key});
  final Book book;
  final List<String> pages;
  @override
  State<BookTextScreen> createState() => _BookTextScreenState();
}

class _BookTextScreenState extends State<BookTextScreen> {
  late var _pages = widget.pages;

  /// Android refuses more than about half a million characters on the clipboard and then the app would close.
  static const _clipboard = 200000;

  String get _all => _pages.where((t) => t.isNotEmpty).join('\n\n');
  String get _name => '${safeFileName(widget.book.title)}.txt';

  /// Pages the AI has already looked at stay as they are.
  final _tried = <int>{};

  List<int> get _pictures => [for (final (i, t) in _pages.indexed) if (!isReadable(t) && !_tried.contains(i + 1)) i + 1];

  Future<void> _copy(String text) async {
    if (text.length > _clipboard) {
      toast(context, tr('النص أطول مما تتسع له الحافظة، فيُشارك ملفاً نصياً.'));
      return _share();
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) toast(context, tr('نُسخ النص.'));
  }

  Future<void> _share() async {
    final f = File(p.join(App.I.temp.path, _name));
    // The mark at the start lets other programs read Arabic and umlauts correctly.
    await f.writeAsString('\uFEFF$_all', flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'text/plain')]));
  }

  Future<void> _save() async {
    final uri = await FilePicker.saveFile(fileName: _name, bytes: utf8.encode('\uFEFF$_all'), mimeType: 'text/plain');
    if (uri != null && mounted) toast(context, tr('حُفظ الملف.'));
  }

  Future<void> _readPictures() async {
    final team = await aiTeam(context);
    if (team == null || !mounted) return;
    var stop = false;
    final share = ValueNotifier<double?>(0);
    final close = showBusy(context, tr('يقرأ الصفحات المصوّرة…'), share, () {
      stop = true;
      team.halt();
    });
    final pages = _pictures;
    final r = await App.I.books
        .readPictures(widget.book, pages, ai: BookAi(team), stop: () => stop, onProgress: (v) => share.value = v);
    close();
    if (!mounted) return;
    switch (r) {
      case Ok():
        if (!stop) _tried.addAll(pages);
      case Err(:final error):
        if (!stop) showError(context, error);
    }
    final text = await _read(context, widget.book);
    if (text != null && mounted) setState(() => _pages = text);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme, pictures = _pictures, empty = _all.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('نص الكتاب'), style: t.titleMedium),
        actions: [
          IconButton(tooltip: tr('مشاركة ملف نصي'), icon: const Icon(Icons.share_outlined), onPressed: empty ? null : _share),
          IconButton(tooltip: tr('حفظ ملف نصي'), icon: const Icon(Icons.save_alt), onPressed: empty ? null : _save),
        ],
      ),
      floatingActionButton: empty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _copy(_all), icon: const Icon(Icons.copy_all_outlined), label: Text(tr('نسخ النص كله'))),
      body: SafeArea(
        child: Narrow(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
            itemCount: _pages.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return pictures.isEmpty
                    ? const SizedBox.shrink()
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text(tr('{n} صفحة بلا نص: صور أو صفحات فارغة. يستطيع الذكاء الاصطناعي قراءتها.', {'n': pictures.length})),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                            // The same pages must not be read twice at a time.
                            onPressed: App.I.books.job == null ? _readPictures : null,
                            icon: const Icon(Icons.document_scanner_outlined),
                            label: Text(tr('اقرأ الصفحات المصوّرة'))),
                      ]);
              }
              final text = _pages[i - 1];
              if (text.isEmpty) return const SizedBox.shrink();
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text(tr('صفحة {n}', {'n': i}), style: t.labelLarge)),
                  IconButton(
                      tooltip: tr('نسخ هذه الصفحة'), icon: const Icon(Icons.copy_outlined, size: 20), onPressed: () => _copy(text)),
                ]),
                SelectableText(text, textDirection: directionOf(text), style: t.bodyMedium?.copyWith(height: 1.6)),
                const Divider(height: 28),
              ]);
            },
          ),
        ),
      ),
    );
  }
}
