import '../models/pessoa.dart';

class AccountRecoveryService {
  AccountRecoveryService._();
  static final instance = AccountRecoveryService._();

  Future<Map<String, dynamic>?> summary() async {
    final rows = await PessoaRepository.supabaseClient.rpc('account_recovery_summary') as List;
    return rows.isEmpty ? null : Map<String, dynamic>.from(rows.first as Map);
  }

  Future<Map<String, dynamic>> begin(String mode) async {
    final key = 'mobile-${DateTime.now().microsecondsSinceEpoch}';
    final response = await PessoaRepository.supabaseClient.rpc('account_recovery_begin', params: {'p_mode': mode, 'p_idempotency_key': key});
    final operation = Map<String, dynamic>.from(response as Map);
    await PessoaRepository.supabaseClient.functions.invoke('recover-account', body: {'operation_id': operation['id']});
    return operation;
  }

  Future<Map<String, dynamic>> prepare(int operationId) async {
    final response = await PessoaRepository.supabaseClient.rpc('account_recovery_prepare', params: {'p_operation_id': operationId});
    return Map<String, dynamic>.from(response as Map);
  }

  Future<Map<String, dynamic>> cancel(int operationId) async {
    final response = await PessoaRepository.supabaseClient.rpc('account_recovery_cancel', params: {'p_operation_id': operationId, 'p_reason': 'user_canceled'});
    return Map<String, dynamic>.from(response as Map);
  }

  Future<String?> exportPortable(int operationId, String password) async {
    final response = await PessoaRepository.supabaseClient.functions.invoke('export-frozen-account', body: {'operation_id': operationId, 'password': password});
    final data = Map<String, dynamic>.from(response.data as Map);
    return data['signed_url'] as String?;
  }
}
