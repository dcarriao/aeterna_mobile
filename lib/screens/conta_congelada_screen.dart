import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import '../services/account_recovery_service.dart';

class ContaCongeladaScreen extends StatefulWidget {
  const ContaCongeladaScreen({super.key});
  @override
  State<ContaCongeladaScreen> createState() => _ContaCongeladaScreenState();
}

class _ContaCongeladaScreenState extends State<ContaCongeladaScreen> {
  Map<String, dynamic>? _summary;
  bool _busy = false;
  String? _error;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async { try { final summary = await AccountRecoveryService.instance.summary(); if (mounted) setState(() => _summary = summary); } catch (error) { if (mounted) setState(() => _error = error.toString()); } }
  Future<void> _recover() async { setState(() { _busy = true; _error = null; }); try { final op = await AccountRecoveryService.instance.begin('complete'); await AccountRecoveryService.instance.prepare((op['id'] as num).toInt()); if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Recuperação preparada.'))); } catch (error) { if (mounted) setState(() => _error = error.toString()); } finally { if (mounted) setState(() => _busy = false); } }
  Future<void> _export() async { final controller = TextEditingController(); final password = await showDialog<String>(context: context, builder: (context) => AlertDialog(title: const Text('Proteger exportação'), content: TextField(controller: controller, obscureText: true, decoration: const InputDecoration(labelText: 'Senha com pelo menos 12 caracteres')), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('Exportar'))])); controller.dispose(); if (password == null || password.length < 12 || _summary == null) return; try { final state = await AccountRecoveryService.instance.summary(); final operationId = state?['operation_id']; if (operationId is! num) throw const FormatException('Prepare a recuperação antes da exportação.'); final url = await AccountRecoveryService.instance.exportPortable(operationId.toInt(), password); if (url != null && mounted) await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication); } catch (error) { if (mounted) setState(() => _error = error.toString()); } }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_clock_outlined, size: 64, color: AppColors.roxo),
              const SizedBox(height: 20),
              const Text('Sua história está preservada', textAlign: TextAlign.center, style: TextStyle(color: AppColors.roxo, fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              const Text('A conta está congelada, mas o arquivo protegido da sua história foi mantido.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.textoSuave)),
              if (_summary != null) Text('${_summary!['item_count'] ?? 0} itens preservados • ${_summary!['archive_bytes'] ?? 0} bytes', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textoSuave)),
              if (_error != null) Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
              const SizedBox(height: 24),
              OutlinedButton(onPressed: _busy ? null : _recover, child: Text(_busy ? 'Preparando recuperação...' : 'Recuperar minha história')),
              const SizedBox(height: 10),
              TextButton(onPressed: _busy ? null : _export, child: const Text('Exportar arquivo .etr protegido por senha')),
            ],
          ),
        ),
      ),
    );
  }
}
