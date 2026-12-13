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
    StorageAccessService.clearCache();
    final client = SupabaseClient('https://example.supabase.co', 'anon');
    var identity = 'a';
    var calls = 0;
    final pending = Completer<String>();
    final service = StorageAccessService(
      client,
      identityProvider: () => identity,
      auditor: (_, __, ___) async {},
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

  test('deduplicates concurrent signatures and audits', () async {
    StorageAccessService.clearCache();
    final client = SupabaseClient('https://example.supabase.co', 'anon');
    final signing = Completer<String>();
    var signerCalls = 0;
    var auditCalls = 0;
    final service = StorageAccessService(
      client,
      signer: (_, __, ___) {
        signerCalls++;
        return signing.future;
      },
      auditor: (_, __, ___) async {
        auditCalls++;
      },
    );

    final first = service.signedUrl('fotos', 'same');
    final second = service.signedUrl('fotos', 'same');
    await Future<void>.delayed(Duration.zero);
    expect(signerCalls, 1);
    signing.complete('signed-url');

    expect(await Future.wait([first, second]), ['signed-url', 'signed-url']);
    expect(auditCalls, 1);
    expect(await service.signedUrl('fotos', 'same'), 'signed-url');
    expect(signerCalls, 1);
    expect(auditCalls, 1);
  });

  test(
    'UI resolution can return before audit and reports audit failures',
    () async {
      StorageAccessService.clearCache();
      final client = SupabaseClient('https://example.supabase.co', 'anon');
      final audit = Completer<void>();
      Object? auditError;
      final service = StorageAccessService(
        client,
        signer: (_, __, ___) async => 'signed-url',
        auditor: (_, __, ___) => audit.future,
        onAuditError: (error, _) => auditError = error,
      );

      expect(
        await service.signedUrl('fotos', 'same', awaitAudit: false),
        'signed-url',
      );
      audit.completeError(StateError('audit failed'));
      await Future<void>.delayed(Duration.zero);
      expect(auditError, isA<StateError>());
    },
  );
}
