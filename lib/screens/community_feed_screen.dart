import 'package:flutter/material.dart';
import '../models/community.dart';
import '../models/community_feed_item.dart';
import '../services/community_service.dart';

class CommunityFeedScreen extends StatefulWidget {
  const CommunityFeedScreen({super.key});
  @override State<CommunityFeedScreen> createState() => _CommunityFeedScreenState();
}

class _CommunityFeedScreenState extends State<CommunityFeedScreen> {
  final _service = CommunityService.instance;
  List<Community> _communities = [];
  List<CommunityFeedItem> _items = [];
  Set<int> _silenced = {};
  List<int>? _selected;
  DateTime? _before;
  int? _beforeId;
  bool _loading = true;
  bool _more = true;

  @override void initState() { super.initState(); _load(reset: true); }
  Future<void> _load({required bool reset}) async {
    if (reset) setState(() => _loading = true);
    try {
      final prefs = await _service.feedPreferences();
      final communities = await _service.minhasComunidades();
      final feed = communities.isEmpty
          ? const <CommunityFeedItem>[]
          : await _service.feed(before: reset ? null : _before, beforeId: reset ? null : _beforeId);
      if (!mounted) return;
      setState(() {
        _communities = communities;
        _silenced = {...(prefs['silenced'] as List<int>)};
        _selected = prefs['selected'] as List<int>?;
        if (reset) _items = feed; else _items.addAll(feed);
        _before = _items.isEmpty ? null : _items.last.createdAt;
        _beforeId = _items.isEmpty ? null : _items.last.memoryId;
        _more = feed.length == 20;
        _loading = false;
      });
    } catch (_) { if (mounted) setState(() => _loading = false); }
  }

  Future<void> _preferences() async {
    final selected = {...?_selected};
    final silenced = {..._silenced};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => StatefulBuilder(builder: (context, setSheet) {
        return SafeArea(child: Padding(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Personalizar feed', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ..._communities.map((c) => CheckboxListTile(title: Text(c.name), value: selected.isEmpty || selected.contains(c.id), onChanged: (v) => setSheet(() { if (v == true) selected.add(c.id); else selected.remove(c.id); }))),
          ..._communities.map((c) => SwitchListTile(title: Text('Silenciar ${c.name}'), value: silenced.contains(c.id), onChanged: (v) => setSheet(() { if (v) silenced.add(c.id); else silenced.remove(c.id); }))),
          FilledButton(onPressed: () async { await _service.saveFeedPreferences(selected: selected.isEmpty ? null : selected.toList(), silenced: silenced.toList()); if (context.mounted) Navigator.pop(context); }, child: const Text('Salvar')),
        ])));
      }),
    );
    _silenced = silenced;
    _selected = selected.isEmpty ? null : selected.toList();
    await _load(reset: true);
  }

  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Feed das comunidades'), actions: [IconButton(onPressed: _preferences, icon: const Icon(Icons.tune), tooltip: 'Personalizar')]),
     body: _loading
         ? const Center(child: CircularProgressIndicator())
         : RefreshIndicator(
             onRefresh: () => _load(reset: true),
             child: _items.isEmpty
                 ? ListView(
                     physics: const AlwaysScrollableScrollPhysics(),
                     children: [
                       Padding(
                         padding: const EdgeInsets.fromLTRB(32, 120, 32, 32),
                         child: Text(
                           _communities.isEmpty
                               ? 'Você ainda não participa de nenhuma comunidade.'
                               : 'Nenhuma publicação disponível nas suas comunidades.',
                           textAlign: TextAlign.center,
                         ),
                       ),
                     ],
                   )
                 : ListView.builder(
                     itemCount: _items.length + (_more ? 1 : 0),
                     itemBuilder: (_, i) {
                       if (i == _items.length) return TextButton(onPressed: () => _load(reset: false), child: const Text('Carregar mais'));
                       final item = _items[i];
                       return Card(margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6), child: ListTile(title: Text(item.title), subtitle: Text('${item.communityName ?? 'Comunidade'}\n${item.content}', maxLines: 3, overflow: TextOverflow.ellipsis), isThreeLine: true, trailing: Text('${item.createdAt.day.toString().padLeft(2, '0')}/${item.createdAt.month.toString().padLeft(2, '0')}')));
                     },
                   ),
           ),
  );
}
