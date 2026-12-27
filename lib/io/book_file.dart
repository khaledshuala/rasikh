import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';

import '../core/result.dart';
import '../logic/book_text.dart';

/// What the app needs from a book file.
abstract interface class BookFile {
  int get pageCount;
  Future<String> text(int page);
  Future<List<Outline>> outline();

  /// Picture of a page for text recognition.
  Future<List<int>> jpeg(int page);
  Future<void> close();
}

typedef OpenBook = Future<BookFile> Function(File file);

class PdfBook implements BookFile {
  PdfBook._(this._doc);
  final PdfDocument _doc;

  static Future<BookFile> open(File f) async {
    await pdfrxFlutterInitialize();
    try {
      return PdfBook._(await PdfDocument.openFile(f.path));
    } on PdfPasswordException {
      fail(ErrorCode.bookFile, 'هذا الملف محمي بكلمة مرور. أزل الحماية ثم أضفه.');
    } on PdfException catch (e) {
      fail(ErrorCode.bookFile, 'تعذّر فتح ملف PDF.', {'exception': '$e'});
    }
  }

  @override
  int get pageCount => _doc.pages.length;

  @override
  Future<String> text(int page) async => cleanPage((await _doc.pages[page - 1].loadText())?.fullText ?? '');

  @override
  Future<List<Outline>> outline() async {
    List<Outline> read(List<PdfOutlineNode> nodes, int depth) => [
          for (final n in nodes)
            Outline(n.title.trim(), n.dest?.pageNumber ?? 0, depth > 4 ? const [] : read(n.children, depth + 1))
        ];
    return read(await _doc.loadOutline(), 0);
  }

  @override
  Future<List<int>> jpeg(int page) async {
    final p = _doc.pages[page - 1];
    const width = 1300.0;
    final image = await p.render(fullWidth: width, fullHeight: width * p.height / p.width, backgroundColor: 0xFFFFFFFF);
    if (image == null) fail(ErrorCode.bookFile, 'تعذّر فتح ملف PDF.', {'page': page});
    try {
      return await compute(_encode, (Uint8List.fromList(image.pixels), image.width, image.height));
    } finally {
      image.dispose();
    }
  }

  static List<int> _encode((Uint8List, int, int) x) => img.encodeJpg(
      img.Image.fromBytes(width: x.$2, height: x.$3, bytes: x.$1.buffer, numChannels: 4, order: img.ChannelOrder.bgra),
      quality: 75);

  @override
  Future<void> close() => _doc.dispose();
}
