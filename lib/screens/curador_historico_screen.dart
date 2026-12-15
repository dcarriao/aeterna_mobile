import 'package:flutter/material.dart';

import '../models/curador_sessao.dart';
import '../services/curador_sessao_service.dart';
import '../theme/app_theme.dart';
import 'curador_screen.dart';

class CuradorHistoricoScreen extends StatefulWidget {
  const CuradorHistoricoScreen({super.key});

  @override
  State<CuradorHistoricoScreen> createState() => _CuradorHistoricoScreenState();
}

class _CuradorHistoricoScreenState extends State<CuradorHistoricoScreen> {
  late Future<List<CuradorSessao>> _future;

  @override
  void initState() {
    super.initState();
    _future = CuradorSessaoService.instance.listarSessoes();
  }

  void _recarregar() {
    setState(() => _future = CuradorSessaoService.instance.listarSessoes());
  }

  Future<void> _retomar(CuradorSessao sessao) async {
    if (!sessao.emAndamento) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CuradorScreen(
          titulo: sessao.titulo ?? 'Conversa do Curador',
          contextoOriginal: sessao.contextoInicial,
          pessoas: sessao.pessoas,
          dataMemoria: sessao.dataEvento,
          sessaoParaRetomar: sessao,
        ),
      ),
    );
    if (mounted) _recarregar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Histórico do Curador')),
      body: FutureBuilder<List<CuradorSessao>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final sessoes = snapshot.data ?? const <CuradorSessao>[];
          if (sessoes.isEmpty) {
            return RefreshIndicator(
              onRefresh: () async => _recarregar(),
              child: ListView(
                children: const [
                  Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('Nenhuma conversa do Curador foi registrada.'),
                  ),
                ],
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _recarregar(),
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: sessoes.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final sessao = sessoes[index];
                final titulo = sessao.titulo?.trim().isNotEmpty == true
                    ? sessao.titulo!
                    : 'Conversa do Curador';
                return Card(
                  child: ListTile(
                    leading: Icon(
                      sessao.emAndamento
                          ? Icons.chat_bubble_outline
                          : Icons.history,
                      color: AppColors.dourado,
                    ),
                    title: Text(titulo),
                    subtitle: Text(
                      '${sessao.resumoParaCard} · ${sessao.status}',
                    ),
                    trailing: sessao.emAndamento
                        ? const Icon(Icons.play_arrow_outlined)
                        : null,
                    onTap: sessao.emAndamento ? () => _retomar(sessao) : null,
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
