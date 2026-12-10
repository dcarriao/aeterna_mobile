import 'package:flutter/material.dart';
import '../services/community_service.dart';

class ModerationCenterScreen extends StatefulWidget {
  const ModerationCenterScreen({super.key});
  @override State<ModerationCenterScreen> createState() => _ModerationCenterScreenState();
}

class _ModerationCenterScreenState extends State<ModerationCenterScreen> {
  late Future<List<dynamic>> _future;
  @override void initState() { super.initState(); _future = CommunityService.instance.myReports(); }
  Future<void> _reload() async { setState(() => _future = CommunityService.instance.myReports()); }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Minhas denúncias')),
    body: FutureBuilder<List<dynamic>>(future: _future, builder: (_, snapshot) {
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      if (snapshot.data!.isEmpty) return const Center(child: Text('Nenhuma denúncia disponível.'));
      return RefreshIndicator(onRefresh: _reload, child: ListView(children: snapshot.data!.map((r) => ListTile(title: Text('${r.targetType} #${r.targetId}'), subtitle: Text('${r.reason} · ${r.status}'), leading: const Icon(Icons.flag_outlined))).toList()));
    }),
  );
}
