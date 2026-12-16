import 'package:supabase/supabase.dart';
import '../models/pessoa.dart';
import '../models/community.dart';
import '../models/community_feed_item.dart';
import '../models/content_report.dart';

class CommunityService {
  CommunityService._();
  static final instance = CommunityService._();
  SupabaseClient get _db => PessoaRepository.supabaseClient;

  Future<List<CommunityType>> listarTipos() async {
    final rows = await _db
        .from('community_types')
        .select('id,label')
        .eq('active', true)
        .order('label')
        .timeout(const Duration(seconds: 20));
    return rows.map<CommunityType>((r) => CommunityType.fromMap(r)).toList();
  }

  Future<Community> criar({
    required String tipoId,
    required String nome,
    String? descricao,
  }) async {
    final row = await _db
        .rpc(
          'create_community',
          params: {
            'p_type_id': tipoId,
            'p_name': nome,
            'p_description': descricao,
          },
        )
        .timeout(const Duration(seconds: 20));
    return Community.fromMap(
      row is List
          ? Map<String, dynamic>.from(row.first)
          : Map<String, dynamic>.from(row),
    );
  }

  Future<List<Community>> minhasComunidades() async {
    final rows = await _db
        .from('communities')
        .select(
          'id,type_id,name,description,lifecycle_state,community_members!inner(role,membership_state)',
        )
        .eq('community_members.pessoa_id', PessoaRepository.usuarioId)
        .eq('community_members.membership_state', 'active')
        .order('name')
        .timeout(const Duration(seconds: 20));
    return rows.map<Community>((r) {
      final m = Map<String, dynamic>.from(r);
      final member = (m.remove('community_members') as List).first as Map;
      return Community.fromMap({
        ...m,
        'role': member['role'],
        'membership_state': member['membership_state'],
      });
    }).toList();
  }

  Future<void> atualizar(
    int id, {
    required String nome,
    String? descricao,
  }) async {
    await _db
        .from('communities')
        .update({'name': nome, 'description': descricao})
        .eq('id', id);
  }

  Future<List<Map<String, dynamic>>> participantes(int id) async {
    final rows = await _db
        .from('community_members')
        .select(
          'id,pessoa_id,role,membership_state,joined_at,pessoas(nome,sobrenome,email)',
        )
        .eq('community_id', id)
        .order('created_at');
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<void> atualizarParticipante(
    int memberId, {
    String? role,
    String? state,
  }) async {
    final values = <String, dynamic>{};
    if (role != null) values['role'] = role;
    if (state != null) values['membership_state'] = state;
    if (values.isNotEmpty)
      await _db.from('community_members').update(values).eq('id', memberId);
  }

  Future<void> atualizarEstado(int id, String state) async {
    await _db
        .from('communities')
        .update({'lifecycle_state': state})
        .eq('id', id);
  }

  Future<Map<String, dynamic>> criarConvite(
    int communityId, {
    int? targetPessoaId,
  }) async => Map<String, dynamic>.from(
    await _db.rpc(
      'create_community_invitation',
      params: {
        'p_community_id': communityId,
        'p_target_pessoa_id': targetPessoaId,
        'p_expires_in_seconds': 604800,
      },
    ),
  );
  Future<List<Map<String, dynamic>>> meusConvites() async {
    final rows = await _db
        .from('community_invitations')
        .select(
          'id,community_id,target_pessoa_id,status,expires_at,created_at,communities(name)',
        )
        .eq('target_pessoa_id', PessoaRepository.usuarioId)
        .eq('status', 'pending')
        .order('created_at', ascending: false);
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<List<Map<String, dynamic>>> convitesDaComunidade(
    int communityId,
  ) async =>
      (await _db
              .from('community_invitations')
              .select('id,target_pessoa_id,status,expires_at,created_at')
              .eq('community_id', communityId)
              .order('created_at', ascending: false))
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
  Future<void> aceitarConvite(String token) =>
      _db.rpc('accept_community_invitation', params: {'p_raw_token': token});
  Future<void> recusarConvite(int invitationId) => _db.rpc(
    'decline_community_invitation',
    params: {'p_invitation_id': invitationId},
  );
  Future<void> cancelarConvite(int invitationId) => _db.rpc(
    'cancel_community_invitation',
    params: {'p_invitation_id': invitationId},
  );
  Future<void> sair(int communityId) =>
      _db.rpc('leave_community', params: {'p_community_id': communityId});
  Future<void> transferirPropriedade(int communityId, int pessoaId) => _db.rpc(
    'transfer_community_ownership',
    params: {'p_community_id': communityId, 'p_target_pessoa_id': pessoaId},
  );
  Future<void> alterarEstadoParticipante(int memberId, String state) => _db.rpc(
    'set_community_member_state',
    params: {'p_member_id': memberId, 'p_state': state},
  );
  Future<void> alterarPapelParticipante(int memberId, String role) => _db.rpc(
    'set_community_member_role',
    params: {'p_member_id': memberId, 'p_role': role},
  );
  Future<void> alterarCicloVida(int communityId, String state) => _db.rpc(
    'set_community_lifecycle',
    params: {'p_community_id': communityId, 'p_state': state},
  );
  Future<void> publicarMemoria(int memoriaId, int communityId) => _db.rpc(
    'publish_memory_to_community',
    params: {'p_memory_id': memoriaId, 'p_community_id': communityId},
  );
  Future<void> revogarPublicacao(int publicationId) => _db.rpc(
    'revoke_memory_publication',
    params: {'p_publication_id': publicationId},
  );
  Future<List<Map<String, dynamic>>> publicacoesDaMemoria(
    int memoriaId,
  ) async =>
      (await _db
              .from('community_memory_publications')
              .select(
                'id,community_id,publication_state,published_at,communities(name)',
              )
              .eq('memoria_id', memoriaId))
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
  Future<List<CommunityFeedItem>> feed({
    int limit = 20,
    DateTime? before,
    int? beforeId,
  }) async {
    final rows = await _db.rpc(
      'get_personalized_community_feed',
      params: {
        'p_limit': limit,
        'p_before': before?.toUtc().toIso8601String(),
        'p_before_id': beforeId,
      },
    );
    // A RPC também serve o feed consolidado e pode retornar memórias próprias
    // com community_id nulo. Esta tela é exclusivamente de comunidades.
    return (rows as List)
        .map((row) => CommunityFeedItem.fromMap(Map<String, dynamic>.from(row)))
        .where((item) => item.communityId != null)
        .toList();
  }

  Future<Map<String, dynamic>> feedPreferences() async {
    final rows = await _db.rpc('get_community_feed_preferences');
    final row = (rows as List).first as Map;
    return {
      'selected': (row['selected_community_ids'] as List?)
          ?.map((x) => (x as num).toInt())
          .toList(),
      'silenced': (row['silenced_community_ids'] as List? ?? const [])
          .map((x) => (x as num).toInt())
          .toList(),
    };
  }

  Future<void> saveFeedPreferences({
    List<int>? selected,
    required List<int> silenced,
  }) => _db.rpc(
    'set_community_feed_preferences',
    params: {
      'p_selected_community_ids': selected,
      'p_silenced_community_ids': silenced,
    },
  );
  Future<ContentReport> reportContent({
    required String targetType,
    required int targetId,
    required String reason,
    String? details,
    int? targetPessoaId,
  }) async => ContentReport.fromMap(
    Map<String, dynamic>.from(
      await _db.rpc(
        'create_content_report',
        params: {
          'p_target_type': targetType,
          'p_target_id': targetId,
          'p_reason': reason,
          'p_details': details,
          'p_target_pessoa_id': targetPessoaId,
        },
      ),
    ),
  );
  Future<List<ContentReport>> myReports() async =>
      (await _db.rpc('list_my_content_reports') as List)
          .map((r) => ContentReport.fromMap(Map<String, dynamic>.from(r)))
          .toList();
  Future<void> setPersonBlock(int pessoaId, bool blocked) => _db.rpc(
    'set_pessoa_block',
    params: {'p_blocked_pessoa_id': pessoaId, 'p_blocked': blocked},
  );
  Future<List<Map<String, dynamic>>> blockedPeople() async =>
      (await _db
              .from('pessoa_blocks')
              .select('blocked_pessoa_id,pessoas(nome,sobrenome)')
              .order('created_at', ascending: false))
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<List<Map<String, dynamic>>> moderationReports() async =>
      (await _db.rpc('list_moderation_reports') as List)
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<void> setPlatformSuspension({
    required String targetType,
    required int targetId,
    required bool active,
    required String reason,
  }) => _db.rpc(
    'set_platform_suspension',
    params: {
      'p_target_type': targetType,
      'p_target_id': targetId,
      'p_active': active,
      'p_reason': reason,
    },
  );
  Future<bool> isPlatformModerator() async =>
      await _db.rpc('is_platform_moderator') as bool;
  Future<List<Map<String, dynamic>>> platformReports() async =>
      (await _db.rpc('list_moderation_reports') as List)
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<List<Map<String, dynamic>>> platformModerationHistory() async =>
      (await _db.rpc('list_platform_moderation_history') as List)
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<List<Map<String, dynamic>>> communityReports(int communityId) async =>
      (await _db.rpc(
                'list_community_moderation_reports',
                params: {'p_community_id': communityId},
              )
              as List)
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<void> setCommunityContentSuspension({
    required int communityId,
    required String targetType,
    required int targetId,
    required bool active,
    required String reason,
  }) => _db.rpc(
    'set_community_content_suspension',
    params: {
      'p_community_id': communityId,
      'p_target_type': targetType,
      'p_target_id': targetId,
      'p_active': active,
      'p_reason': reason,
    },
  );
  Future<Map<String, dynamic>> classifyMinorSubject({
    required int pessoaId,
    required bool representedMinor,
    required bool accountHolderMinor,
    required String status,
    required String source,
  }) async => Map<String, dynamic>.from(
    await _db.rpc(
      'classify_minor_subject',
      params: {
        'p_pessoa_id': pessoaId,
        'p_represented_minor': representedMinor,
        'p_account_holder_minor': accountHolderMinor,
        'p_status': status,
        'p_source': source,
      },
    ),
  );
  Future<Map<String, dynamic>> requestMinorResponsibility({
    required int minorPessoaId,
    required int responsiblePessoaId,
    String? verificationMethod,
  }) async => Map<String, dynamic>.from(
    await _db.rpc(
      'request_minor_responsibility',
      params: {
        'p_minor_pessoa_id': minorPessoaId,
        'p_responsible_pessoa_id': responsiblePessoaId,
        'p_verification_method': verificationMethod,
      },
    ),
  );
  Future<Map<String, dynamic>> setMinorResponsibilityStatus({
    required int requestId,
    required String status,
    String? verificationReference,
    DateTime? expiresAt,
  }) async => Map<String, dynamic>.from(
    await _db.rpc(
      'set_minor_responsibility_status',
      params: {
        'p_request_id': requestId,
        'p_status': status,
        'p_verification_reference': verificationReference,
        'p_expires_at': expiresAt?.toUtc().toIso8601String(),
      },
    ),
  );
  Future<List<Map<String, dynamic>>> minorResponsibilities() async =>
      (await _db
              .from('minor_responsibility_requests')
              .select(
                '*,minor_subjects:pessoas!minor_responsibility_requests_minor_pessoa_id_fkey(nome,sobrenome),responsible:pessoas!minor_responsibility_requests_responsible_pessoa_id_fkey(nome,sobrenome)',
              )
              .order('updated_at', ascending: false))
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<List<Map<String, dynamic>>> platformMinorResponsibilities() async =>
      (await _db
              .from('minor_responsibility_requests')
              .select('*')
              .order('updated_at', ascending: false))
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<List<Map<String, dynamic>>> minorProtectedContent() async =>
      (await _db
              .from('minor_protected_content')
              .select(
                '*,minor_subjects:pessoas!minor_protected_content_minor_pessoa_id_fkey(nome,sobrenome)',
              )
              .order('created_at', ascending: false))
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<List<Map<String, dynamic>>> minorAuthorizations() async =>
      (await _db
              .from('minor_content_authorizations')
              .select(
                '*,protected:minor_protected_content(target_type,target_id,minor_pessoa_id),grantee:pessoas!minor_content_authorizations_grantee_pessoa_id_fkey(nome,sobrenome)',
              )
              .order('granted_at', ascending: false))
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<List<Map<String, dynamic>>> minorAudit() async =>
      (await _db
              .from('minor_protection_audit')
              .select('*')
              .order('created_at', ascending: false))
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
  Future<Map<String, dynamic>> classifyMinorContent({
    required int minorPessoaId,
    required String targetType,
    required int targetId,
    String sharingPolicy = 'responsible_only',
  }) async => Map<String, dynamic>.from(
    await _db.rpc(
      'classify_minor_content',
      params: {
        'p_minor_pessoa_id': minorPessoaId,
        'p_target_type': targetType,
        'p_target_id': targetId,
        'p_sharing_policy': sharingPolicy,
      },
    ),
  );
  Future<Map<String, dynamic>> setMinorContentAuthorization({
    required int protectedContentId,
    required int granteePessoaId,
    required bool active,
    DateTime? expiresAt,
  }) async => Map<String, dynamic>.from(
    await _db.rpc(
      'set_minor_content_authorization',
      params: {
        'p_protected_content_id': protectedContentId,
        'p_grantee_pessoa_id': granteePessoaId,
        'p_active': active,
        'p_expires_at': expiresAt?.toUtc().toIso8601String(),
      },
    ),
  );
}
