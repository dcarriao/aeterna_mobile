import 'dart:math';

import '../models/pessoa.dart';

class AccountInactivityService {
  AccountInactivityService._();
  static final instance = AccountInactivityService._();

  String _sessionFingerprint() => List<int>.generate(16, (_) => Random.secure().nextInt(256)).map((value) => value.toRadixString(16).padLeft(2, '0')).join();

  Future<void> registrarAcessoEfetivo({String source = 'mobile'}) async {
    if (!PessoaRepository.isConfigured || PessoaRepository.usuarioId <= 0) return;
    await PessoaRepository.supabaseClient.rpc('account_register_effective_access', params: {'p_source': source, 'p_session_fingerprint': _sessionFingerprint()});
  }

  Future<Map<String, dynamic>?> obterEstado() async {
    if (!PessoaRepository.isConfigured || PessoaRepository.usuarioId <= 0) return null;
    final rows = await PessoaRepository.supabaseClient.rpc('account_freeze_state') as List;
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first as Map);
  }
}
