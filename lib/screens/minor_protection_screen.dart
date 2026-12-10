import 'package:flutter/material.dart';

import '../services/community_service.dart';
import '../theme/app_theme.dart';

class MinorProtectionScreen extends StatefulWidget {
  const MinorProtectionScreen({super.key});
  @override State<MinorProtectionScreen> createState() => _MinorProtectionScreenState();
}

class _MinorProtectionScreenState extends State<MinorProtectionScreen> {
  final service = CommunityService.instance;
  late Future<List<List<Map<String, dynamic>>>> _future;

  @override
  void initState() { super.initState(); _load(); }
  void _load() { _future = Future.wait([service.minorResponsibilities(), service.minorProtectedContent(), service.minorAuthorizations(), service.minorAudit()]); }
  String _person(dynamic value) { final p = value is Map ? value : const {}; return '${p['nome'] ?? ''} ${p['sobrenome'] ?? ''}'.trim(); }
  String _date(dynamic value) => value == null ? 'sem validade' : value.toString().substring(0, 10);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Proteção de menores')),
    body: FutureBuilder<List<List<Map<String, dynamic>>>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Não foi possível carregar a proteção de menores.\n${snapshot.error}')));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final responsibilities = snapshot.data![0], contents = snapshot.data![1], authorizations = snapshot.data![2], audit = snapshot.data![3];
        return RefreshIndicator(onRefresh: () async => setState(_load), child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
          _section('Responsabilidades aprovadas', responsibilities.where((r) => r['status'] == 'approved').map((r) => ListTile(leading: const Icon(Icons.verified_user_outlined, color: AppColors.roxo), title: Text(_person(r['minor_subjects'])), subtitle: Text('Responsável: ${_person(r['responsible'])}\nValidade: ${_date(r['expires_at'])}'))).toList()),
          _section('Solicitações pendentes', responsibilities.where((r) => r['status'] == 'requested' || r['status'] == 'verification_pending').map((r) => ListTile(leading: const Icon(Icons.pending_actions_outlined), title: Text(_person(r['minor_subjects'])), subtitle: Text('Estado: ${r['status']}\nResponsável: ${_person(r['responsible'])}'))).toList()),
          _section('Conteúdos protegidos', contents.map((r) => ListTile(leading: Icon(r['target_type'] == 'media' ? Icons.perm_media_outlined : Icons.lock_outline, color: AppColors.roxo), title: Text('${r['target_type'] == 'media' ? 'Mídia' : 'Memória'} #${r['target_id']}'), subtitle: Text('Menor: ${_person(r['minor_subjects'])}\nCompartilhamento: ${r['sharing_policy']}'))).toList()),
          _section('Autorizações concedidas', authorizations.map((r) => ListTile(leading: const Icon(Icons.key_outlined), title: Text(_person(r['grantee'])), subtitle: Text('Conteúdo: ${r['protected']?['target_type']} #${r['protected']?['target_id']}\nEstado: ${r['status']}'), trailing: r['status'] == 'approved' ? TextButton(onPressed: () async { try { await service.setMinorContentAuthorization(protectedContentId: (r['protected_content_id'] as num).toInt(), granteePessoaId: (r['grantee_pessoa_id'] as num).toInt(), active: false); if (mounted) setState(_load); } catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível revogar a autorização.'))); } }, child: const Text('Revogar')) : null)).toList()),
          _section('Histórico', audit.take(20).map((r) => ListTile(dense: true, leading: const Icon(Icons.history), title: Text(r['action']?.toString() ?? 'Ação'), subtitle: Text('${r['target_type'] ?? 'proteção'} ${r['target_id'] ?? ''} · ${_date(r['created_at'])}'))).toList()),
        ]));
      },
    ),
  );

  Widget _section(String title, List<Widget> children) => Card(margin: const EdgeInsets.only(bottom: 12), child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 4), child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.roxo))), if (children.isEmpty) const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 12), child: Text('Nenhum registro.')), ...children])));
}
