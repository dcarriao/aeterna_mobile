import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../services/etr/etr_import_service.dart';
import '../theme/app_theme.dart';

class EtrImportScreen extends StatefulWidget {
  const EtrImportScreen({super.key});
  @override
  State<EtrImportScreen> createState() => _EtrImportScreenState();
}

class _EtrImportScreenState extends State<EtrImportScreen> {
  final _password = TextEditingController();
  EtrImportPreview? _preview;
  Set<String> _selected = {};
  EtrImportController? _controller;
  EtrImportProgress? _progress;
  String _mode = 'original_account';
  String? _error;
  bool _busy = false;

  @override
  void dispose() { _password.dispose(); super.dispose(); }

  Future<void> _choose() async {
    final file = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'aEterna Transfer Record', extensions: ['etr'])]);
    if (file == null || !mounted) return;
    setState(() { _error = null; _preview = null; _progress = null; });
    try {
      final preview = await EtrImportService.instance.inspect(file, _password.text);
      if (mounted) setState(() { _preview = preview; _selected = {...preview.items.map((item) => item.portableId), ...preview.media.map((item) => item.portableId)}; });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('FormatException: ', ''));
    }
  }

  Future<void> _import() async {
    final preview = _preview;
    if (preview == null) return;
    setState(() { _busy = true; _error = null; });
    final controller = EtrImportController();
    _controller = controller;
    try {
      await EtrImportService.instance.importPreview(
        preview: preview,
        password: _password.text,
        mode: _mode,
        selectedPortableIds: _selected,
        controller: controller,
        onProgress: (progress) { if (mounted) setState(() => _progress = progress); },
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Histórias importadas com sucesso.')));
    } catch (error) {
      if (mounted) setState(() => _error = error is EtrImportCanceled ? 'Importação cancelada.' : error.toString().replaceFirst('FormatException: ', ''));
    } finally {
      if (mounted) setState(() { _busy = false; _controller = null; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return Scaffold(
      appBar: AppBar(title: const Text('Importar minhas histórias')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Restaurar arquivo portátil', style: TextStyle(color: AppColors.roxo, fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text('O arquivo é validado antes de qualquer conteúdo ficar visível. Registros existentes não são sobrescritos e permissões de terceiros não são restauradas.', style: TextStyle(color: AppColors.textoSuave)),
        const SizedBox(height: 20),
        TextField(controller: _password, obscureText: true, enabled: !_busy, decoration: const InputDecoration(labelText: 'Senha do arquivo')),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: _busy ? null : _choose, icon: const Icon(Icons.folder_open_outlined), label: Text(preview == null ? 'Selecionar arquivo .etr' : 'Selecionar outro arquivo')),
        if (preview != null) ...[
          const SizedBox(height: 16),
          _SummaryCard(preview: preview, selected: _selected, onToggle: _busy ? null : (id, value) => setState(() { value ? _selected.add(id) : _selected.remove(id); })),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(initialValue: _mode, decoration: const InputDecoration(labelText: 'Destino'), items: const [DropdownMenuItem(value: 'original_account', child: Text('Minha conta atual')), DropdownMenuItem(value: 'new_account', child: Text('Conta nova'))], onChanged: _busy ? null : (value) { if (value != null) setState(() => _mode = value); }),
        ],
        if (_progress != null) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(value: _progress!.fraction),
          const SizedBox(height: 8),
          Text(_progress!.label, style: const TextStyle(color: AppColors.textoSuave)),
        ],
        if (_error != null) ...[const SizedBox(height: 16), Text(_error!, style: const TextStyle(color: Colors.red))],
        const SizedBox(height: 20),
        FilledButton.icon(onPressed: _busy || preview == null ? null : _import, icon: const Icon(Icons.file_upload_outlined), label: const Text('Importar conteúdo')),
        if (_busy) ...[const SizedBox(height: 12), OutlinedButton(onPressed: () => _controller?.cancel(), child: const Text('Cancelar importação'))],
      ]),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.preview, required this.selected, required this.onToggle});
  final EtrImportPreview preview;
  final Set<String> selected;
  final void Function(String id, bool value)? onToggle;
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text('Arquivo validado: ${preview.archiveId}', style: const TextStyle(fontWeight: FontWeight.w700)),
    const SizedBox(height: 8),
    Text('${selected.intersection(preview.items.map((item) => item.portableId).toSet()).length} de ${preview.items.length} registros e ${selected.intersection(preview.media.map((item) => item.portableId).toSet()).length} de ${preview.media.length} mídias'),
    Text('Capacidade adicional máxima: ${(preview.requiredBytes / (1024 * 1024)).toStringAsFixed(2)} MB'),
    ...[...preview.items, ...preview.media].take(20).map((item) => CheckboxListTile(contentPadding: EdgeInsets.zero, dense: true, value: selected.contains(item.portableId), title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis), subtitle: Text(item.recordType), onChanged: onToggle == null ? null : (value) => onToggle!(item.portableId, value ?? false))),
    const SizedBox(height: 8),
    const Text('A seleção seletiva é aplicada antes das reservas de armazenamento.', style: TextStyle(fontSize: 12, color: AppColors.textoSuave)),
  ])));
}
