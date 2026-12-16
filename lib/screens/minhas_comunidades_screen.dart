import 'package:flutter/material.dart';
import '../models/community.dart';
import '../services/community_service.dart';
import 'community_moderation_screen.dart';
import '../widgets/content_report_dialog.dart';

class MinhasComunidadesScreen extends StatefulWidget {
  const MinhasComunidadesScreen({super.key});
  @override
  State<MinhasComunidadesScreen> createState() =>
      _MinhasComunidadesScreenState();
}

class _MinhasComunidadesScreenState extends State<MinhasComunidadesScreen> {
  late Future<List<Community>> _future;
  @override
  void initState() {
    super.initState();
    _future = CommunityService.instance.minhasComunidades();
  }

  void _reload() =>
      setState(() => _future = CommunityService.instance.minhasComunidades());
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Minhas comunidades')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _criar,
      icon: const Icon(Icons.add),
      label: const Text('Criar'),
    ),
    body: FutureBuilder<List<Community>>(
      future: _future,
      builder: (context, s) {
        if (s.hasError) {
          return Center(
            child: FilledButton(
              onPressed: _reload,
              child: const Text('Tentar novamente'),
            ),
          );
        }
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final items = s.data!;
        if (items.isEmpty)
          return const Center(
            child: Text('Você ainda não participa de comunidades.'),
          );
        return RefreshIndicator(
          onRefresh: () async => _reload(),
          child: ListView.builder(
            itemCount: items.length,
            itemBuilder: (_, i) {
              final c = items[i];
              return ListTile(
                leading: CircleAvatar(
                  child: Text(c.name.characters.first.toUpperCase()),
                ),
                title: Text(c.name),
                subtitle: Text('${c.typeId} · ${c.role ?? 'membro'}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ComunidadeDetalheScreen(community: c),
                    ),
                  );
                  _reload();
                },
              );
            },
          ),
        );
      },
    ),
  );
  Future<void> _criar() async {
    List<CommunityType> types;
    try {
      types = await CommunityService.instance.listarTipos();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível carregar os tipos de comunidade.'),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _CommunityForm(types: types),
    );
    if (result == null) return;
    try {
      await CommunityService.instance.criar(
        tipoId: result['type']!,
        nome: result['name']!,
        descricao: result['description'],
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Comunidade criada.')));
        _reload();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível criar a comunidade. Tente novamente.',
            ),
          ),
        );
      }
    }
  }
}

class _CommunityForm extends StatefulWidget {
  const _CommunityForm({required this.types});
  final List<CommunityType> types;
  @override
  State<_CommunityForm> createState() => _CommunityFormState();
}

class _CommunityFormState extends State<_CommunityForm> {
  final name = TextEditingController();
  final description = TextEditingController();
  String? type;
  @override
  void dispose() {
    name.dispose();
    description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Nova comunidade'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'Nome'),
        ),
        DropdownButtonFormField<String>(
          initialValue: type,
          decoration: const InputDecoration(labelText: 'Tipo'),
          items: widget.types
              .map((t) => DropdownMenuItem(value: t.id, child: Text(t.label)))
              .toList(),
          onChanged: (v) => setState(() => type = v),
        ),
        TextField(
          controller: description,
          decoration: const InputDecoration(labelText: 'Descrição'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          if (name.text.trim().isNotEmpty && type != null)
            Navigator.pop(context, {
              'name': name.text.trim(),
              'type': type!,
              'description': description.text.trim(),
            });
        },
        child: const Text('Criar'),
      ),
    ],
  );
}

class ComunidadeDetalheScreen extends StatefulWidget {
  const ComunidadeDetalheScreen({required this.community, super.key});
  final Community community;
  @override
  State<ComunidadeDetalheScreen> createState() =>
      _ComunidadeDetalheScreenState();
}

class _ComunidadeDetalheScreenState extends State<ComunidadeDetalheScreen> {
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() =>
      future = CommunityService.instance.participantes(widget.community.id);
  bool get _admin =>
      widget.community.role == 'owner' ||
      widget.community.role == 'administrator';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.community.name),
      actions: [
        IconButton(
          icon: const Icon(Icons.flag_outlined),
          tooltip: 'Denunciar comunidade',
          onPressed: () => showContentReportDialog(
            context,
            targetType: 'community',
            targetId: widget.community.id,
          ),
        ),
        if (_admin)
          IconButton(
            icon: const Icon(Icons.gavel_outlined),
            tooltip: 'Moderação',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    CommunityModerationScreen(communityId: widget.community.id),
              ),
            ),
          ),
        if (_admin)
          PopupMenuButton<String>(
            onSelected: (v) async {
              await CommunityService.instance.alterarCicloVida(
                widget.community.id,
                v,
              );
              if (mounted) Navigator.pop(context);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'archived', child: Text('Arquivar')),
              PopupMenuItem(value: 'suspended', child: Text('Suspender')),
              PopupMenuItem(value: 'active', child: Text('Reativar')),
            ],
          ),
      ],
    ),
    floatingActionButton: _admin
        ? FloatingActionButton.extended(
            onPressed: _convidar,
            icon: const Icon(Icons.person_add),
            label: const Text('Convidar'),
          )
        : null,
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (_, s) {
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        return ListView(
          children: [
            ListTile(
              title: Text(widget.community.description ?? 'Sem descrição'),
            ),
            const ListTile(
              title: Text('Participantes'),
              leading: Icon(Icons.people_outline),
            ),
            ...s.data!.map(_memberTile),
          ],
        );
      },
    ),
  );
  Widget _memberTile(Map<String, dynamic> m) {
    final p = m['pessoas'] as Map?;
    return ListTile(
      title: Text('${p?['nome'] ?? 'Pessoa'} ${p?['sobrenome'] ?? ''}'.trim()),
      subtitle: Text('${m['role']} · ${m['membership_state']}'),
      trailing: _admin && m['role'] != 'owner'
          ? PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'remove' || v == 'suspend' || v == 'active') {
                  await CommunityService.instance.alterarEstadoParticipante(
                    (m['id'] as num).toInt(),
                    v == 'remove'
                        ? 'removed'
                        : v == 'suspend'
                        ? 'suspended'
                        : 'active',
                  );
                } else {
                  await CommunityService.instance.alterarPapelParticipante(
                    (m['id'] as num).toInt(),
                    v,
                  );
                }
                setState(_reload);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'administrator',
                  child: Text('Administrador'),
                ),
                PopupMenuItem(value: 'moderator', child: Text('Moderador')),
                PopupMenuItem(value: 'member', child: Text('Membro')),
                PopupMenuDivider(),
                PopupMenuItem(value: 'suspend', child: Text('Suspender')),
                PopupMenuItem(value: 'active', child: Text('Reativar')),
                PopupMenuItem(value: 'remove', child: Text('Remover')),
              ],
            )
          : null,
    );
  }

  Future<void> _convidar() async {
    final target = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Convidar participante'),
        content: TextField(
          controller: target,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'ID da pessoa (opcional)',
            helperText: 'Vazio gera um link',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Gerar convite'),
          ),
        ],
      ),
    );
    if (ok != true) {
      target.dispose();
      return;
    }
    final invite = await CommunityService.instance.criarConvite(
      widget.community.id,
      targetPessoaId: int.tryParse(target.text.trim()),
    );
    target.dispose();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Convite criado'),
        content: SelectableText(
          invite['raw_token']?.toString() ?? 'Convite direcionado criado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }
}
