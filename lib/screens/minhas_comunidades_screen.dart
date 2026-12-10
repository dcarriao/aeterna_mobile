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
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Minhas comunidades')), body: FutureBuilder<List<Community>>(future: _future, builder: (context, snapshot) { if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator()); if (snapshot.hasError) return Center(child: Text('Não foi possível carregar suas comunidades.')); final items = snapshot.data ?? const <Community>[]; if (items.isEmpty) return const Center(child: Text('Você ainda não participa de comunidades.')); return RefreshIndicator(onRefresh: () async => setState(() { _future = CommunityService.instance.minhasComunidades(); }), child: ListView.builder(itemCount: items.length, itemBuilder: (_, i) { final c = items[i]; return ListTile(leading: CircleAvatar(child: Text(c.name.characters.first.toUpperCase())), title: Text(c.name), subtitle: Text('${c.typeId} · ${c.role ?? 'membro'}'),); })); }));
}
