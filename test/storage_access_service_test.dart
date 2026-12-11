import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase/supabase.dart';

import '../lib/services/storage_access_service.dart';

void main() {
  test('resolves legacy URLs, bucket prefixes, separators and encoded paths', () {
    expect(
      StorageAccessService.resolveReference(
        'https://example.supabase.co/storage/v1/object/public/fotos/usuario_2/app%20mobile/foto.jpg',
        fallbackBucket: 'fotos',
      ).bucket,
      'fotos',
    );
    expect(
      StorageAccessService.resolveReference(
        'fotos/usuario_2\\20260614_123256.jpg',
        fallbackBucket: 'fotos',
      ).path,
      'usuario_2/20260614_123256.jpg',
    );
    expect(
      StorageAccessService.resolveReference(
        'https://example.supabase.co/storage/v1/object/sign/videos/usuario_2/video.mp4?token=redacted',
        fallbackBucket: 'fotos',
      ).bucket,
      'videos',
    );
  });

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
