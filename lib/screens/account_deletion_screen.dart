import 'package:flutter/material.dart';

import '../models/pessoa.dart';
import '../services/account_deletion_service.dart';
import '../theme/app_theme.dart';

class AccountDeletionScreen extends StatefulWidget {
  const AccountDeletionScreen({super.key});
  @override
  State<AccountDeletionScreen> createState() => _AccountDeletionScreenState();
}

class _AccountDeletionScreenState extends State<AccountDeletionScreen> {
  Map<String, dynamic>? _impact;
  int? _requestId;
  bool _export = false;
  bool _busy = false;
  String? _error;

  Future<void> _diagnose() async {
    setState(() { _busy = true; _error = null; });
    try { final result = await AccountDeletionService.instance.diagnose(); if (mounted) setState(() { _impact = Map<String, dynamic>.from(result['impact'] as Map); _requestId = (result['id'] as num).toInt(); }); } catch (error) { if (mounted) setState(() => _error = error.toString()); } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _confirm() async {
    final email = PessoaRepository.usuarioEmail ?? '';
    final password = TextEditingController();
    final confirmation = await showDialog<bool>(context: context, builder: (context) => AlertDialog(title: const Text('Confirmação definitiva'), content: Column(mainAxisSize: MainAxisSize.min, children: [Text('Digite sua senha para reautenticar ${email.isEmpty ? 'sua conta' : email}.'), TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Senha')), const SizedBox(height: 12), const Text('Esta ação não pode ser desfeita.', style: TextStyle(color: Colors.red))]), actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Desistir')), FilledButton(onPressed: () async { final uid = await PessoaRepository.autenticarUsuario(email, password.text); if (uid == null && context.mounted) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reautenticação recusada.'))); return; } if (context.mounted) Navigator.pop(context, true); }, child: const Text('Continuar'))])); password.dispose();
    if (confirmation != true || _impact == null) return;
    setState(() => _busy = true);
    try { await AccountDeletionService.instance.confirm(_requestId!, exportRequested: _export); if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Solicitação registrada. A exclusão real permanece protegida por validação operacional.'))); } catch (error) { if (mounted) setState(() => _error = error.toString()); } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Excluir conta')),body: ListView(padding: const EdgeInsets.all(20),children: [const Text('Exclusão voluntária',style: TextStyle(color: AppColors.roxo,fontSize:24,fontWeight: FontWeight.w800)),const SizedBox(height:12),const Text('Você pode desistir antes da confirmação definitiva. Conteúdos pertencentes a outras pessoas não serão excluídos.'),const SizedBox(height:20),if(_impact==null) FilledButton(onPressed:_busy?null:_diagnose,child:const Text('Ver consequências')),if(_impact!=null)...[_ImpactView(impact:_impact!),SwitchListTile(value:_export,onChanged:_busy?null:(value)=>setState(()=>_export=value),title:const Text('Exportar uma cópia .etr antes da confirmação'),subtitle:const Text('Opcional e gratuito')),FilledButton(onPressed:_busy?null:_confirm,style:FilledButton.styleFrom(backgroundColor:Colors.red),child:const Text('Continuar para exclusão definitiva'))],if(_error!=null)Text(_error!,style:const TextStyle(color:Colors.red))]));
}

class _ImpactView extends StatelessWidget { const _ImpactView({required this.impact}); final Map<String,dynamic> impact; @override Widget build(BuildContext context)=>Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Impactos identificados',style:TextStyle(fontWeight:FontWeight.w800)),...impact.entries.map((entry)=>Text('${entry.key}: ${entry.value}'))]))); }
