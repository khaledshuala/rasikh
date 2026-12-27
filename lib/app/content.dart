import '../data/models.dart';
import '../data/store.dart';

/// Tag of oral-exam cases.
const caseTag = 'Fall';

/// Parses the bundled plain-text decks (`assets/decks`):
/// `@deck name`, `@src source`, `@lang front back`, then records starting with
/// `R|` reading heading, `Q|` question, `F|` oral case, `H|` hint, `A|` answer.
List<DeckBundle> parseContent(String text, {required String subject}) {
  final decks = <DeckBundle>[];
  var cards = <Flash>[];
  var deck = const Deck(subjectId: 0, name: '');
  var source = '';
  String? kind, head;
  var hint = '';
  final body = StringBuffer();

  void endCard() {
    final h = head;
    if (h == null) return;
    var back = body.toString().trim();
    if (kind == 'R' && source.isNotEmpty) back = '$back\n\n*Quelle: $source*';
    if (back.isEmpty) throw FormatException('No answer: $h');
    cards.add(Flash(
      type: kind == 'R' ? CardType.reading : CardType.basic,
      front: h,
      back: back,
      hint: hint,
      tags: kind == 'F' ? const [caseTag] : const [],
    ));
    head = null;
    hint = '';
    body.clear();
  }

  void endDeck() {
    endCard();
    if (cards.isNotEmpty) decks.add(DeckBundle(deck: deck, subject: subject, cards: cards));
    cards = [];
    source = '';
  }

  for (final line in text.replaceAll('\r', '').split('\n')) {
    if (line.startsWith('@deck ')) {
      endDeck();
      deck = Deck(subjectId: 0, name: line.substring(6).trim(), frontLang: 'de-DE', backLang: 'de-DE');
    } else if (line.startsWith('@src ')) {
      source = line.substring(5).trim();
    } else if (line.startsWith('@lang ')) {
      final l = line.substring(6).trim().split(' ');
      deck = deck.copyWith(frontLang: l[0], backLang: l[1]);
    } else if (RegExp(r'^[RQF]\|').hasMatch(line)) {
      endCard();
      kind = line[0];
      head = line.substring(2).trim();
    } else if (line.startsWith('H|')) {
      hint = line.substring(2).trim();
    } else if (line.startsWith('A|')) {
      body.writeln(line.substring(2).trim());
    } else if (line.trim().isNotEmpty) {
      body.writeln(line.trim());
    }
  }
  endDeck();
  return decks;
}
