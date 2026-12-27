import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../data/models.dart';
import '../l10n/tr.dart';
import '../logic/session.dart';
import 'card_face.dart';
import 'theme.dart';

/// Quick look through cards: swipe for the next one, tap to flip. Nothing is rated.
class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key, required this.deck, required this.cards, this.start = 0});
  final Deck deck;
  final List<Flash> cards;
  final int start;
  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  late List<Flash> _cards = widget.cards;
  late var _pager = PageController(initialPage: widget.start);
  late int _index = widget.start;
  final _flipped = <int>{};
  var _bothSides = false;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _shuffle() {
    final old = _pager;
    setState(() {
      _cards = [...widget.cards]..shuffle();
      _index = 0;
      _flipped.clear();
      _pager = PageController();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  Future<void> _star() async {
    final c = _cards[_index].copyWith(starred: !_cards[_index].starred);
    await App.I.store.setStarred([c.id], c.starred);
    if (mounted) setState(() => _cards = [for (final x in _cards) x.id == c.id ? c : x]);
  }

  @override
  Widget build(BuildContext context) {
    final cur = _cards[_index];
    return Scaffold(
      appBar: AppBar(
        title: Text('${_index + 1} / ${_cards.length}'),
        actions: [
          IconButton(
              onPressed: () => setState(() => _bothSides = !_bothSides),
              isSelected: _bothSides,
              tooltip: tr('إظهار الوجهين معاً'),
              icon: const Icon(Icons.vertical_split_outlined)),
          IconButton(onPressed: _shuffle, tooltip: tr('خلط'), icon: const Icon(Icons.shuffle)),
          IconButton(
              onPressed: _star,
              tooltip: tr('تمييز بنجمة'),
              icon: Icon(cur.starred ? Icons.star : Icons.star_border, color: cur.starred ? RasikhColors.of(context).accent : null)),
        ],
      ),
      body: SafeArea(
        child: PageView.builder(
          key: ObjectKey(_pager),
          controller: _pager,
          itemCount: _cards.length,
          onPageChanged: (i) => setState(() => _index = i),
          itemBuilder: (_, i) {
            final c = _cards[i];
            final backFirst = asksBackFirst(c, widget.deck.direction);
            final answer = _flipped.contains(c.id);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: GestureDetector(
                    onTap: () => setState(() => answer ? _flipped.remove(c.id) : _flipped.add(c.id)),
                    child: Card(
                      color: answer && !_bothSides ? Theme.of(context).colorScheme.surfaceContainerHigh : null,
                      child: SizedBox.expand(
                        child: Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(22),
                            child: _bothSides && c.type != CardType.reading
                                ? Column(children: [
                                    CardFace(c, answer: false, backFirst: backFirst),
                                    const Divider(height: 32),
                                    CardFace(c, answer: true, backFirst: backFirst),
                                  ])
                                : CardFace(c, answer: answer, backFirst: backFirst),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
