import 'package:flutter/material.dart';
import '../models/community.dart';
import '../services/community_service.dart';

class MemoriaComunidadesScreen extends StatefulWidget {
  const MemoriaComunidadesScreen({required this.memoriaId, super.key});
  final int memoriaId;
  @override State<MemoriaComunidadesScreen> createState() => _MemoriaComunidadesScreenState();
}

class _MemoriaComunidadesScreenState extends State<MemoriaComunidadesScreen> {
  bool _loading = true;
  List<Community> _communities = [];
  List<Map<String, dynamic>> _publications = [];
  final Set<int> _busy = {};

  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final result = await Future.wait([CommunityService.instance.minhasComunidades(), CommunityService.instance.publicacoesDaMemoria(widget.memoriaId)]);
      if (!mounted) return;
      setState(() { _communities = result[0] as List<Community>; _publications = result[1] as List<Map<String, dynamic>>; _loading = false; });
    } catch (_) { if (mounted) setState(() => _loading = false); }
  }
  bool _published(int id) => _publications.any((p) => (p['community_id'] as num?)?.toInt() == id && p['publication_state'] == 'published');
  int? _publicationId(int id) { for (final p in _publications) { if ((p['community_id'] as num?)?.toInt() == id && p['publication_state'] == 'published') return (p['id'] as num?)?.toInt(); } return null; }
  Future<void> _toggle(Community c) async {
    if (_busy.contains(c.id)) return;
    final publicationId = _publicationId(c.id);
    setState(() => _busy.add(c.id));
    try {
      if (publicationId != null) { await CommunityService.instance.revogarPublicacao(publicationId); } else { await CommunityService.instance.publicarMemoria(widget.memoriaId, c.id); }
      await _load();
    } finally { if (mounted) setState(() => _busy.remove(c.id)); }
  }
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Comunidades da memória')), body: _loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(onRefresh: _load, child: _communities.isEmpty ? ListView(children: const [Padding(padding: EdgeInsets.all(24), child: Text('Você ainda não participa de comunidades.'))]) : ListView(children: [const Padding(padding: EdgeInsets.fromLTRB(20, 20, 20, 8), child: Text('Selecione onde esta memória deve ser publicada.')), ..._communities.map((c) { final published = _published(c.id); return CheckboxListTile(value: published, title: Text(c.name), subtitle: Text(c.role ?? 'membro'), onChanged: _busy.contains(c.id) ? null : (_) => _toggle(c)); })])));
}
