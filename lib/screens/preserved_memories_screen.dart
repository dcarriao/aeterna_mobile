import 'package:flutter/material.dart';

import '../models/billing_mobile_models.dart';
import '../services/billing_mobile_service.dart';
import '../theme/app_theme.dart';

class PreservedMemoriesScreen extends StatefulWidget {
  const PreservedMemoriesScreen({super.key});

  @override
  State<PreservedMemoriesScreen> createState() => _PreservedMemoriesScreenState();
}

class _PreservedMemoriesScreenState extends State<PreservedMemoriesScreen> {
  PreservationSelectionSummary? _summary;
  List<PreservedMemoryOption> _memories = const [];
  bool _loading = true;
  int? _busyMemoryId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await BillingMobileService.instance.carregarMemoriasPreservadas();
      if (!mounted) return;
      setState(() {
        _summary = result.$1;
        _memories = result.$2;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'Não foi possível carregar suas memórias preservadas.'; });
    }
  }

  Future<void> _toggle(PreservedMemoryOption memory, bool value) async {
    setState(() => _busyMemoryId = memory.memoryId);
    try {
      await BillingMobileService.instance.definirSelecaoMemoria(memoriaId: memory.memoryId, selecionada: value);
      await _load();
    } catch (error) {
      if (mounted) {
        final message = error.toString().contains('preservation_selection_exceeds_capacity')
            ? 'Essa seleção ultrapassa a capacidade disponível.'
            : 'Não foi possível atualizar a seleção.';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _busyMemoryId = null);
    }
  }

  String _bytes(int value) {
    if (value < 1000000) return '$value bytes';
    final mb = value / 1000000;
    return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Minhas memórias preservadas')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, textAlign: TextAlign.center))
              : _summary == null
                  ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Não há um período de preservação ativo.', textAlign: TextAlign.center)))
                  : RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(20), children: [
                      _SummaryCard(summary: _summary!, formatBytes: _bytes),
                      const SizedBox(height: 16),
                      const Text('Escolha o que continuará acessível', style: TextStyle(color: AppColors.roxo, fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      const Text('A seleção é sua. Nenhuma memória será apagada antes do fim do prazo, e o aplicativo não escolhe por você.', style: TextStyle(color: AppColors.textoSuave)),
                      const SizedBox(height: 12),
                      if (_memories.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nenhuma memória encontrada para este espaço.', textAlign: TextAlign.center)) else ..._memories.map((memory) => _MemoryChoice(memory: memory, busy: _busyMemoryId == memory.memoryId, onChanged: (value) => _toggle(memory, value))),
                    ])),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary, required this.formatBytes});
  final PreservationSelectionSummary summary;
  final String Function(int) formatBytes;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.borda)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Capacidade preservada', style: TextStyle(color: AppColors.roxo, fontSize: 16, fontWeight: FontWeight.w800)), const SizedBox(height: 10), Text(summary.unlimited ? 'Capacidade ilimitada' : '${formatBytes(summary.selectedBytes)} selecionados de ${formatBytes(summary.capacityBytes!)}', style: const TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w700)), if (!summary.unlimited) ...[const SizedBox(height: 8), LinearProgressIndicator(value: (summary.selectedBytes / summary.capacityBytes!).clamp(0.0, 1.0), minHeight: 9, borderRadius: BorderRadius.circular(8), color: AppColors.dourado, backgroundColor: AppColors.borda), const SizedBox(height: 8), Text('Saldo: ${formatBytes(summary.availableBytes ?? 0)}', style: const TextStyle(color: AppColors.textoSuave))], const SizedBox(height: 10), Text('${summary.daysRemaining} dias restantes no período de preservação.', style: const TextStyle(color: AppColors.textoSuave))]));
}

class _MemoryChoice extends StatelessWidget {
  const _MemoryChoice({required this.memory, required this.busy, required this.onChanged});
  final PreservedMemoryOption memory;
  final bool busy;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => Card(margin: const EdgeInsets.only(bottom: 8), elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: AppColors.borda)), child: CheckboxListTile(value: memory.selected, onChanged: busy ? null : (value) { if (value != null) onChanged(value); }, activeColor: AppColors.roxo, title: Text(memory.title, style: const TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w700)), subtitle: Text(memory.eventDate == null ? 'Tamanho físico: ${_format(memory.physicalBytes)}' : '${memory.eventDate!.day.toString().padLeft(2, '0')}/${memory.eventDate!.month.toString().padLeft(2, '0')}/${memory.eventDate!.year} · ${_format(memory.physicalBytes)}'), secondary: busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_stories_outlined, color: AppColors.dourado)));
  static String _format(int value) => value < 1000000 ? '$value bytes' : '${(value / 1000000).toStringAsFixed(value >= 10000000 ? 0 : 1)} MB';
}
