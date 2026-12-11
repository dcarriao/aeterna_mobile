import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:supabase/supabase.dart';

import '../models/billing_mobile_models.dart';
import '../models/pessoa.dart';

class BillingMobileService {
  BillingMobileService._();

  static final instance = BillingMobileService._();

  SupabaseClient get _client => PessoaRepository.supabaseClient;

  Future<List<BillingPlanOption>> carregarCatalogo() async {
    final rows = await _client.rpc('billing_catalog') as List;
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final raw in rows) {
      final row = Map<String, dynamic>.from(raw as Map);
      grouped.putIfAbsent(row['plan_code'] as String, () => []).add(row);
    }
    return grouped.values.map(BillingPlanOption.fromRows).toList();
  }

  Future<BillingMobileSnapshot> carregarSnapshot() async {
    final results = await Future.wait<dynamic>([
      _client.rpc('billing_current_space'),
      _client.rpc('billing_list_space_members'),
      _client.rpc('billing_current_preservation'),
      _client
          .from('billing_space_invitations')
          .select('id,space_id,invited_pessoa_id,invited_email,status,expires_at,created_at,created_by_pessoa_id,token_hash')
          .order('created_at', ascending: false),
    ]);
    final spaces = (results[0] as List).cast<Map>();
    final members = (results[1] as List)
        .map((row) => BillingSpaceMember.fromMap(Map<String, dynamic>.from(row)))
        .toList();
    final invitations = (results[3] as List)
        .map((row) => BillingSpaceInvitation.fromMap(Map<String, dynamic>.from(row)))
        .toList();
    final preservations = (results[2] as List).cast<Map>();
    return BillingMobileSnapshot(
      space: spaces.isEmpty
          ? null
          : BillingSpaceSummary.fromMap(Map<String, dynamic>.from(spaces.first)),
      members: members,
      invitations: invitations,
      preservation: preservations.isEmpty
          ? null
          : BillingPreservationNotice.fromMap(
              Map<String, dynamic>.from(preservations.first),
            ),
    );
  }

  Future<BillingPreservationNotice?> carregarPreservacao() async {
    final rows = await _client.rpc('billing_current_preservation') as List;
    if (rows.isEmpty) return null;
    return BillingPreservationNotice.fromMap(Map<String, dynamic>.from(rows.first));
  }

  Future<(PreservationSelectionSummary?, List<PreservedMemoryOption>)> carregarMemoriasPreservadas() async {
    final result = await Future.wait<dynamic>([
      _client.rpc('billing_preservation_selection_summary'),
      _client.rpc('billing_preservation_content_catalog'),
    ]);
    final summaries = result[0] as List;
    final memories = (result[1] as List)
        .map((row) => PreservedMemoryOption.fromMap(Map<String, dynamic>.from(row)))
        .toList();
    return (
      summaries.isEmpty ? null : PreservationSelectionSummary.fromMap(Map<String, dynamic>.from(summaries.first)),
      memories,
    );
  }

  Future<void> definirSelecaoMemoria({required int memoriaId, required bool selecionada}) async {
    await _client.rpc('billing_set_preserved_memory_selection', params: {
      'p_memoria_id': memoriaId,
      'p_selected': selecionada,
    });
  }

  Future<void> enviarConvite({required String email}) async {
    final normalized = email.trim().toLowerCase();
    if (normalized.isEmpty || !normalized.contains('@')) {
      throw const FormatException('Informe um e-mail válido.');
    }
    final entropy = '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
    final token = sha256.convert(utf8.encode('$normalized:$entropy')).toString();
    await _client.rpc('billing_create_space_invitation', params: {
      'p_invited_pessoa_id': null,
      'p_invited_email': normalized,
      'p_token_hash': token,
    });
  }

  Future<void> aceitarConvite(BillingSpaceInvitation invitation) async {
    await _client.rpc('billing_accept_space_invitation', params: {
      'p_invitation_id': invitation.id,
      'p_token_hash': invitation.tokenHash,
    });
  }

  Future<void> recusarConvite(BillingSpaceInvitation invitation) async {
    await _client.rpc('billing_decline_space_invitation', params: {
      'p_invitation_id': invitation.id,
      'p_token_hash': invitation.tokenHash,
    });
  }

  Future<void> cancelarConvite(BillingSpaceInvitation invitation) async {
    await _client.rpc('billing_cancel_space_invitation', params: {
      'p_invitation_id': invitation.id,
    });
  }

  Future<void> removerParticipante(int pessoaId) async {
    await _client.rpc('billing_remove_space_member', params: {
      'p_pessoa_id': pessoaId,
    });
  }

  Future<void> sairDoEspaco() async {
    await _client.rpc('billing_leave_space');
  }
}
