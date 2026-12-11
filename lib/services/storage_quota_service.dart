import 'package:supabase/supabase.dart';

import '../models/pessoa.dart';

class StorageQuotaService {
  StorageQuotaService._();
  static final instance = StorageQuotaService._();
  SupabaseClient get _db => PessoaRepository.supabaseClient;

  Future<Map<String, dynamic>?> capacity() async {
    final rows = await _db.rpc('billing_storage_capacity');
    if (rows is! List || rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first);
  }

  Future<Map<String, dynamic>> reserve({required String idempotencyKey, required String bucket, required String path, required int bytes}) async => Map<String, dynamic>.from(await _db.rpc('billing_reserve_storage', params: {'p_idempotency_key': idempotencyKey, 'p_bucket_id': bucket, 'p_object_path': path, 'p_reserved_bytes': bytes}));
}
