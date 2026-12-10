import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase/supabase.dart';

import '../lib/services/storage_access_service.dart';

void main() {
  test('separates cache by identity and discards stale responses', () async {
    final client = SupabaseClient('https://example.supabase.co', 'anon');
    var identity = 'a';
    var calls = 0;
    final pending = Completer<String>();
    final service = StorageAccessService(
      client,
      identityProvider: () => identity,
      signer: (bucket, path, expiresIn) async {
        calls++;
        if (calls == 3) return pending.future;
        return '$identity-$calls';
      },
    );

    expect(await service.signedUrl('fotos', 'x'), 'a-1');
    identity = 'b';
    expect(await service.signedUrl('fotos', 'x'), 'b-2');
    identity = 'a';
    StorageAccessService.clearCache();
    final stale = service.signedUrl('fotos', 'x');
    identity = 'b';
    pending.complete('stale-a');
    expect(await stale, 'stale-a');
    expect(await service.signedUrl('fotos', 'x'), 'b-4');
  });
}
