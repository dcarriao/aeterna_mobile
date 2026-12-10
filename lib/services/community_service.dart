import 'package:supabase/supabase.dart';
import '../models/pessoa.dart';
import '../models/community.dart';

class CommunityService {
  CommunityService._();
  static final instance = CommunityService._();
  SupabaseClient get _db => PessoaRepository.supabaseClient;

  Future<List<CommunityType>> listarTipos() async {
    final rows = await _db.from('community_types').select('id,label').eq('active', true).order('label');
    return rows.map<CommunityType>((r) => CommunityType.fromMap(r)).toList();
  }

  Future<Community> criar({required String tipoId, required String nome, String? descricao}) async {
    final row = await _db.rpc('create_community', params: {'p_type_id': tipoId, 'p_name': nome, 'p_description': descricao});
    return Community.fromMap(row is List ? Map<String, dynamic>.from(row.first) : Map<String, dynamic>.from(row));
  }

  Future<List<Community>> minhasComunidades() async {
    final rows = await _db.from('communities').select('id,type_id,name,description,lifecycle_state,community_members!inner(role,membership_state)').eq('community_members.pessoa_id', PessoaRepository.usuarioId).eq('community_members.membership_state', 'active').order('name');
    return rows.map<Community>((r) { final m = Map<String, dynamic>.from(r); final member = (m.remove('community_members') as List).first as Map; return Community.fromMap({...m, 'role': member['role'], 'membership_state': member['membership_state']}); }).toList();
  }

  Future<Map<String, dynamic>> criarConvite(int communityId, {int? targetPessoaId}) async => Map<String, dynamic>.from(await _db.rpc('create_community_invitation', params: {'p_community_id': communityId, 'p_target_pessoa_id': targetPessoaId, 'p_expires_in_seconds': 604800}));
  Future<void> aceitarConvite(String token) => _db.rpc('accept_community_invitation', params: {'p_raw_token': token});
  Future<void> sair(int communityId) => _db.rpc('leave_community', params: {'p_community_id': communityId});
  Future<void> transferirPropriedade(int communityId, int pessoaId) => _db.rpc('transfer_community_ownership', params: {'p_community_id': communityId, 'p_target_pessoa_id': pessoaId});
  Future<void> publicarMemoria(int memoriaId, int communityId) => _db.rpc('publish_memory_to_community', params: {'p_memory_id': memoriaId, 'p_community_id': communityId});
  Future<void> revogarPublicacao(int publicationId) => _db.rpc('revoke_memory_publication', params: {'p_publication_id': publicationId});
}
