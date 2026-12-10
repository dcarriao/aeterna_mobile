import 'package:flutter/material.dart';

import '../services/community_service.dart';

class ContentReportDialog extends StatefulWidget {
  const ContentReportDialog({required this.targetType, required this.targetId, this.targetPessoaId, super.key});
  final String targetType;
  final int targetId;
  final int? targetPessoaId;

  @override
  State<ContentReportDialog> createState() => _ContentReportDialogState();
}

class _ContentReportDialogState extends State<ContentReportDialog> {
  static const reasons = <String, String>{'spam': 'Spam', 'harassment': 'Assédio', 'hate': 'Discurso de ódio', 'sexual': 'Conteúdo sexual', 'violence': 'Violência', 'privacy': 'Privacidade', 'fraud': 'Fraude', 'copyright': 'Direitos autorais', 'other': 'Outro'};
  final details = TextEditingController();
  String? reason;
  String? error;
  bool saving = false;

  @override
  void dispose() { details.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Denunciar conteúdo'),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      DropdownButtonFormField<String>(initialValue: reason, decoration: const InputDecoration(labelText: 'Motivo'), items: reasons.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(), onChanged: (v) => setState(() => reason = v)),
      TextField(controller: details, maxLines: 3, decoration: const InputDecoration(labelText: 'Detalhes (opcional)')),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: Colors.red))),
    ])),
    actions: [
      TextButton(onPressed: saving ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(onPressed: saving || reason == null ? null : () async {
        setState(() => saving = true);
        try {
          await CommunityService.instance.reportContent(targetType: widget.targetType, targetId: widget.targetId, reason: reason!, details: details.text.trim(), targetPessoaId: widget.targetPessoaId);
          if (context.mounted) Navigator.pop(context, true);
        } catch (_) {
          if (context.mounted) setState(() { saving = false; error = 'Não foi possível enviar a denúncia. Tente novamente.'; });
        }
      }, child: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Enviar')),
    ],
  );
}

Future<bool?> showContentReportDialog(BuildContext context, {required String targetType, required int targetId, int? targetPessoaId}) => showDialog<bool>(context: context, builder: (_) => ContentReportDialog(targetType: targetType, targetId: targetId, targetPessoaId: targetPessoaId));
