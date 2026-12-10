import 'package:flutter/material.dart';
import '../services/community_service.dart';

class CommunityModerationScreen extends StatefulWidget {
  const CommunityModerationScreen({required this.communityId, super.key});
  final int communityId;
  @override State<CommunityModerationScreen> createState() => _CommunityModerationScreenState();
}
class _CommunityModerationScreenState extends State<CommunityModerationScreen> {
  late Future<List<Map<String,dynamic>>> _future;
  @override void initState(){super.initState();_future=CommunityService.instance.communityReports(widget.communityId);}
  Future<void> _action(Map<String,dynamic> report,bool active) async {
    final reason=TextEditingController();
    final confirmed=await showDialog<bool>(context:context,builder:(_)=>AlertDialog(title:Text(active?'Suspender conteúdo':'Restaurar conteúdo'),content:TextField(controller:reason,decoration:const InputDecoration(labelText:'Justificativa obrigatória')),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(context,reason.text.trim().isNotEmpty),child:const Text('Confirmar'))]));
    if(confirmed==true){await CommunityService.instance.setCommunityContentSuspension(communityId:widget.communityId,targetType:report['target_type'] as String,targetId:(report['target_id'] as num).toInt(),active:active,reason:reason.text.trim());setState(()=>_future=CommunityService.instance.communityReports(widget.communityId));}
    reason.dispose();
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Moderação da comunidade')),body:FutureBuilder<List<Map<String,dynamic>>>(future:_future,builder:(_,snapshot){if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());if(snapshot.data!.isEmpty)return const Center(child:Text('Nenhuma denúncia da comunidade.'));final children=snapshot.data!.map((r)=>ListTile(title:Text('${r['target_type']} #${r['target_id']}'),subtitle:Text('${r['reason']} · ${r['status']}'),trailing:PopupMenuButton<bool>(onSelected:(v)=>_action(r,v),itemBuilder:(_)=>const [PopupMenuItem(value:true,child:Text('Suspender')),PopupMenuItem(value:false,child:Text('Restaurar'))]))).toList();return ListView(children:children);}));
}
