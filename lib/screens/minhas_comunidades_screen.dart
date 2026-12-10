import 'package:flutter/material.dart';
import '../models/community.dart';
import '../services/community_service.dart';

class MinhasComunidadesScreen extends StatefulWidget {
  const MinhasComunidadesScreen({super.key});
  @override State<MinhasComunidadesScreen> createState() => _MinhasComunidadesScreenState();
}

class _MinhasComunidadesScreenState extends State<MinhasComunidadesScreen> {
  late Future<List<Community>> _future;
  @override void initState() { super.initState(); _future = CommunityService.instance.minhasComunidades(); }
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Minhas comunidades')), floatingActionButton: FloatingActionButton.extended(onPressed: _criar, icon: const Icon(Icons.add), label: const Text('Criar')), body: FutureBuilder<List<Community>>(future: _future, builder: (context, snapshot) { if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator()); if (snapshot.hasError) return const Center(child: Text('Não foi possível carregar suas comunidades.')); final items = snapshot.data ?? const <Community>[]; if (items.isEmpty) return const Center(child: Text('Você ainda não participa de comunidades.')); return RefreshIndicator(onRefresh: () async => setState(() { _future = CommunityService.instance.minhasComunidades(); }), child: ListView.builder(itemCount: items.length, itemBuilder: (_, i) { final c = items[i]; return ListTile(leading: CircleAvatar(child: Text(c.name.characters.first.toUpperCase())), title: Text(c.name), subtitle: Text('${c.typeId} · ${c.role ?? 'membro'}'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ComunidadeDetalheScreen(community: c))),); })); }));
  Future<void> _criar() async {
    final types = await CommunityService.instance.listarTipos();
    if (!mounted) return;
    final result = await showDialog<Map<String, String>>(context: context, builder: (_) => _CommunityForm(types: types));
    if (result == null) return;
    await CommunityService.instance.criar(tipoId: result['type']!, nome: result['name']!, descricao: result['description']);
    if (mounted) setState(() => _future = CommunityService.instance.minhasComunidades());
  }
}

class _CommunityForm extends StatefulWidget { const _CommunityForm({required this.types}); final List<CommunityType> types; @override State<_CommunityForm> createState() => _CommunityFormState(); }
class _CommunityFormState extends State<_CommunityForm> { final name = TextEditingController(); final description = TextEditingController(); String? type; @override void dispose() { name.dispose(); description.dispose(); super.dispose(); } @override Widget build(BuildContext context) => AlertDialog(title: const Text('Nova comunidade'), content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: name, decoration: const InputDecoration(labelText: 'Nome')), DropdownButtonFormField<String>(value: type, decoration: const InputDecoration(labelText: 'Tipo'), items: widget.types.map((t) => DropdownMenuItem(value: t.id, child: Text(t.label))).toList(), onChanged: (v) => setState(() => type = v)), TextField(controller: description, decoration: const InputDecoration(labelText: 'Descrição'))]), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')), FilledButton(onPressed: name.text.trim().isEmpty || type == null ? null : () => Navigator.pop(context, {'name': name.text.trim(), 'type': type!, 'description': description.text.trim()}), child: const Text('Criar'))]); }

class ComunidadeDetalheScreen extends StatefulWidget { const ComunidadeDetalheScreen({required this.community, super.key}); final Community community; @override State<ComunidadeDetalheScreen> createState() => _ComunidadeDetalheScreenState(); }
class _ComunidadeDetalheScreenState extends State<ComunidadeDetalheScreen> { late Future<List<Map<String, dynamic>>> future; @override void initState() { super.initState(); future = CommunityService.instance.participantes(widget.community.id); } @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(widget.community.name)), body: FutureBuilder<List<Map<String, dynamic>>>(future: future, builder: (_, s) { if (!s.hasData) return const Center(child: CircularProgressIndicator()); return ListView(children: [ListTile(title: Text(widget.community.description ?? 'Sem descrição')), const ListTile(title: Text('Participantes'), leading: Icon(Icons.people_outline)), ...s.data!.map((m) { final p = m['pessoas'] as Map?; return ListTile(title: Text('${p?['nome'] ?? 'Pessoa'} ${p?['sobrenome'] ?? ''}'.trim()), subtitle: Text('${m['role']} · ${m['membership_state']}')); })]); })); }
