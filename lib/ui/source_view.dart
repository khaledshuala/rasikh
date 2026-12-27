import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../app/app.dart';
import '../data/models.dart';
import '../l10n/tr.dart';
import '../logic/book_text.dart';
import 'common.dart';
import 'markup.dart';
import 'theme.dart';

/// Leads from a card to the passages of the book that prove it.
class SourceChip extends StatelessWidget {
  const SourceChip(this.source, {super.key});
  final Source source;

  @override
  Widget build(BuildContext context) {
    final pages = {for (final x in source.passages) x.page}.toList()..sort();
    if (pages.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ActionChip(
          avatar: const Icon(Icons.menu_book_outlined, size: 18),
          label: Text(tr('المصدر: صفحة {n}', {'n': isolate(pages.join(', '))})),
          onPressed: () => _open(context),
        ),
        if (source.important) _label(context, tr('مهم')),
        if (source.asked) _label(context, tr('من أسئلة الكتاب')),
      ]),
    );
  }

  Widget _label(BuildContext context, String t) =>
      Text(t, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.primary));

  void _open(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (s) {
          final here = App.I.books.list.any((b) => b.id == source.book);
          final t = Theme.of(s).textTheme;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                Text(isolate(source.title), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(here ? tr('المس الاقتباس لتفتح صفحته في الكتاب.') : tr('ملف الكتاب ليس على هذا الهاتف.'), style: t.bodySmall),
                for (final x in source.passages)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        title: Text('«${isolate(x.quote)}»', style: t.bodyLarge),
                        subtitle: Text(tr('صفحة {n}', {'n': x.page})),
                        trailing: here ? const Icon(Icons.chevron_right) : null,
                        onTap: here
                            ? () {
                                Navigator.pop(s);
                                push<void>(
                                    context, BookPages(id: source.book, title: source.title, page: x.page, quote: x.quote));
                              }
                            : null,
                      ),
                    ),
                  ),
              ]),
            ),
          );
        },
      );
}

/// The original pages; [quote] is marked on [page].
class BookPages extends StatefulWidget {
  const BookPages({super.key, required this.id, required this.title, this.page = 1, this.quote = ''});
  final String id, title;
  final int page;
  final String quote;
  @override
  State<BookPages> createState() => _BookPagesState();
}

class _BookPagesState extends State<BookPages> {
  final _view = PdfViewerController();
  List<PdfRect> _marks = const [];
  late int _page = widget.page;
  var _count = 0;

  Future<void> _ready(PdfDocument doc, PdfViewerController _) async {
    if (!mounted) return;
    setState(() => _count = doc.pages.length);
    if (widget.quote.isEmpty || widget.page > doc.pages.length) return;
    final text = await (await doc.pages[widget.page - 1].ensureLoaded()).loadText();
    if (text == null || !mounted) return;
    final marks = <PdfRect>[];
    for (final (a, b) in findQuote(text.fullText, widget.quote)) {
      for (var i = a; i < b && i < text.charRects.length; i++) {
        final r = text.charRects[i];
        if (r.right > r.left && r.top > r.bottom) marks.add(r);
      }
    }
    if (marks.isEmpty) return;
    setState(() => _marks = marks);
    _view.invalidate();
  }

  void _paint(Canvas canvas, Rect pageRect, PdfPage page) {
    if (page.pageNumber != widget.page) return;
    final paint = Paint()
      ..color = const Color(0x66FFD54F)
      ..blendMode = BlendMode.multiply;
    // One path, so that neighbouring letters do not darken each other.
    final path = Path();
    for (final r in _marks) {
      path.addRect(r.toRectInDocument(page: page, pageRect: pageRect));
    }
    canvas.drawPath(path, paint);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(isolate(widget.title), style: Theme.of(context).textTheme.titleMedium, overflow: TextOverflow.ellipsis),
          actions: [
            if (_count > 0)
              Center(
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Text('$_page/$_count', textDirection: TextDirection.ltr))),
          ],
        ),
        // Shown as text too: in pictures of pages nothing can be marked.
        bottomNavigationBar: widget.quote.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Text('${tr('صفحة {n}', {'n': widget.page})}: «${isolate(widget.quote)}»',
                      maxLines: 4, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium),
                ),
              ),
        body: PdfViewer.file(
          App.I.books.pdf(widget.id).path,
          controller: _view,
          initialPageNumber: widget.page,
          params: PdfViewerParams(
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
            onViewerReady: _ready,
            onPageChanged: (n) {
              if (n != null && mounted) setState(() => _page = n);
            },
            pagePaintCallbacks: [_paint],
            errorBannerBuilder: (_, _, _, _) => EmptyState(icon: Icons.error_outline, text: tr('تعذّر فتح ملف PDF.')),
          ),
        ),
      );
}

/// Colour of book cards on the home page.
Color get bookColor => subjectColor(2);
