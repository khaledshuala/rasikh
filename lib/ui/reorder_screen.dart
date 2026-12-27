import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import 'common.dart';

/// Drag rows into a new order; saved on leaving with the button.
class ReorderScreen extends StatefulWidget {
  const ReorderScreen({super.key, required this.title, required this.items, required this.save});
  final String title;
  final List<({int id, String label})> items;
  final Future<void> Function(List<int> ids) save;
  @override
  State<ReorderScreen> createState() => _ReorderScreenState();
}

class _ReorderScreenState extends State<ReorderScreen> {
  late final _items = [...widget.items];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title), actions: [
          TextButton(
              onPressed: () async {
                await widget.save([for (final i in _items) i.id]);
                if (context.mounted) Navigator.pop(context);
              },
              child: Text(tr('حفظ'))),
        ]),
        body: SafeArea(
          child: Narrow(
            child: ReorderableListView.builder(
              itemCount: _items.length,
              onReorderItem: (from, to) => setState(() => _items.insert(to, _items.removeAt(from))),
              itemBuilder: (_, i) => ListTile(
                key: ValueKey(_items[i].id),
                title: Text(_items[i].label, maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
              ),
            ),
          ),
        ),
      );
}
