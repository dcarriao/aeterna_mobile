import '../models/pessoa.dart';

class AccountDeletionService {
  AccountDeletionService._();
  static final instance = AccountDeletionService._();

  Future<Map<String, dynamic>> diagnose() async {
    final result = await PessoaRepository.supabaseClient.rpc('account_deletion_diagnose', params: {'p_idempotency_key': 'mobile-${DateTime.now().microsecondsSinceEpoch}'});
    return Map<String, dynamic>.from(result as Map);
  }

  Future<Map<String, dynamic>> confirm(int requestId, {required bool exportRequested}) async {
    final result = await PessoaRepository.supabaseClient.rpc('account_deletion_confirm', params: {'p_request_id': requestId, 'p_confirmation': 'DELETE_MY_ACCOUNT', 'p_export_requested': exportRequested});
    return Map<String, dynamic>.from(result as Map);
  }

  Future<Map<String, dynamic>> cancel(int requestId) async {
    final result = await PessoaRepository.supabaseClient.rpc('account_deletion_cancel', params: {'p_request_id': requestId});
    return Map<String, dynamic>.from(result as Map);
  }
}
