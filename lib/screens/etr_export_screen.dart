import 'package:flutter/material.dart';

import '../services/billing_mobile_service.dart';
import '../services/etr/etr_export_service.dart';
import '../theme/app_theme.dart';

class EtrExportScreen extends StatefulWidget {
  const EtrExportScreen({super.key});

  @override
  State<EtrExportScreen> createState() => _EtrExportScreenState();
}

class _EtrExportScreenState extends State<EtrExportScreen> {
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  EtrExportController? _controller;
  String _mode = 'complete';
  EtrExportProgress? _progress;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _export() async {
    if (_password.text.length < 12 || _password.text != _confirmation.text) {
      setState(() => _error = 'Use uma senha com pelo menos 12 caracteres e confirme-a corretamente.');
      return;
    }
    setState(() { _busy = true; _error = null; _progress = null; });
    final controller = EtrExportController();
    _controller = controller;
    try {
      final notice = await BillingMobileService.instance.carregarPreservacao();
      if ((_mode != 'complete') && notice == null) throw const FormatException('Não há um caso de preservação ativo para esta exportação.');
      await EtrExportService.instance.exportAndShare(
        mode: _mode,
        password: _password.text,
        preservationCaseId: notice == null ? null : notice.caseId,
        controller: controller,
        onProgress: (progress) { if (mounted) setState(() => _progress = progress); },
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Arquivo .etr compartilhado. Guarde a senha de recuperação.')));
    } catch (error) {
      if (mounted) setState(() => _error = error is EtrExportCanceled ? 'Exportação cancelada.' : error.toString().replaceFirst('FormatException: ', ''));
    } finally {
      if (mounted) setState(() { _busy = false; _controller = null; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Exportar minhas histórias')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Seu arquivo portátil', style: TextStyle(color: AppColors.roxo, fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text('A exportação inclui apenas conteúdos próprios autorizados. Compartilhamentos de terceiros e permissões operacionais não são transportados.', style: TextStyle(color: AppColors.textoSuave)),
        const SizedBox(height: 20),
        DropdownButtonFormField<String>(initialValue: _mode, decoration: const InputDecoration(labelText: 'O que exportar'), items: const [DropdownMenuItem(value: 'complete', child: Text('Todas as minhas histórias')), DropdownMenuItem(value: 'selected', child: Text('Conteúdos selecionados')), DropdownMenuItem(value: 'preserved_excess', child: Text('Excedente em preservação'))], onChanged: _busy ? null : (value) { if (value != null) setState(() => _mode = value); }),
        const SizedBox(height: 16),
        TextField(controller: _password, obscureText: true, enabled: !_busy, decoration: const InputDecoration(labelText: 'Senha de recuperação', helperText: 'A senha não é enviada ao servidor. Guarde-a fora do aplicativo.')),
        const SizedBox(height: 12),
        TextField(controller: _confirmation, obscureText: true, enabled: !_busy, decoration: const InputDecoration(labelText: 'Confirme a senha')),
        const SizedBox(height: 20),
        if (_progress != null) ...[
          LinearProgressIndicator(value: _progress!.fraction),
          const SizedBox(height: 8),
          Text(_progress!.label, style: const TextStyle(color: AppColors.textoSuave)),
          const SizedBox(height: 12),
        ],
        if (_error != null) ...[Text(_error!, style: const TextStyle(color: Colors.red)), const SizedBox(height: 12)],
        FilledButton.icon(onPressed: _busy ? null : _export, icon: const Icon(Icons.file_download_outlined), label: const Text('Gerar arquivo .etr')),
        if (_busy) ...[
          const SizedBox(height: 12),
          OutlinedButton(onPressed: () => _controller?.cancel(), child: const Text('Cancelar exportação')),
        ],
        const SizedBox(height: 20),
        const Text('O arquivo é protegido com criptografia autenticada. Sem a senha, não será possível recuperar o conteúdo no futuro.', style: TextStyle(color: AppColors.textoSuave, fontSize: 12)),
      ]),
    );
  }
}
