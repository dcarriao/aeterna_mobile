import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aeterna_mobile/services/etr/etr.dart';

EtrEntryDescriptor descriptor(String path, List<int> bytes, String kind) {
  return EtrEntryDescriptor(
    path: path,
    kind: kind,
    sha256: sha256.convert(bytes).toString(),
    size: bytes.length,
    ownerScope: 'owned',
  );
}

void main() {
  test('cria, lê e valida ZIP64 .etr com Unicode e deduplicação', () async {
    final directory = await Directory.systemTemp.createTemp('etr-test-');
    addTearDown(() => directory.delete(recursive: true));
    final records = utf8.encode('{"portable_id":"memory-1","record_type":"memory","ownership_scope":"owned","data":{"title":"Café da família 💜","object_ref":"media-shared"}}\n');
    final media = List<int>.generate(2048, (index) => index % 251);
    final file = File('${directory.path}/sample.etr');
    final manifest = EtrManifest(
      archiveId: 'archive-fixture-1',
      createdAt: DateTime.utc(2026, 12, 21),
      producer: 'aeterna-test',
      entries: [
        descriptor('records/memories.ndjson', records, 'records'),
        EtrEntryDescriptor(path: 'media/shared.bin', kind: 'media', sha256: sha256.convert(media).toString(), size: media.length, ownerScope: 'owned', deduplicationId: sha256.convert(media).toString()),
      ],
    );
    await const EtrArchiveWriter().write(
      file: file,
      manifest: manifest,
      entries: [
        EtrEntrySource(path: 'records/memories.ndjson', data: Stream.value(records)),
        EtrEntrySource(path: 'media/shared.bin', data: Stream.value(media)),
      ],
    );
    final validated = await const EtrArchiveValidator().validate(file);
    expect(validated.archiveId, 'archive-fixture-1');
    expect(utf8.decode(await (await EtrZipReader.open(file)).readEntry('records/memories.ndjson')), contains('Café da família 💜'));
  });

  test('rejeita adulteração, path traversal e versão incompatível', () async {
    final directory = await Directory.systemTemp.createTemp('etr-tamper-');
    addTearDown(() => directory.delete(recursive: true));
    final data = utf8.encode('integrity');
    final file = File('${directory.path}/sample.etr');
    final manifest = EtrManifest(archiveId: 'tamper', createdAt: DateTime.utc(2026, 12, 21), producer: 'test', entries: [descriptor('records/a.ndjson', data, 'records')]);
    await const EtrArchiveWriter().write(file: file, manifest: manifest, entries: [EtrEntrySource(path: 'records/a.ndjson', data: Stream.value(data))]);
    final bytes = await file.readAsBytes();
    bytes[bytes.length ~/ 2] ^= 0x01;
    final tampered = File('${directory.path}/tampered.etr')..writeAsBytesSync(bytes);
    await expectLater(const EtrArchiveValidator().validate(tampered), throwsA(isA<EtrFormatException>()));
    expect(() => EtrManifest.fromJson({...manifest.toJson(), 'format_version': '2.0'}), throwsA(isA<EtrFormatException>()));
    expect(() => EtrZipSafety.validatePath('../escape'), throwsA(isA<EtrFormatException>()));
  });

  test('AES-256-GCM autentica e rejeita ciphertext adulterado', () {
    final key = Uint8List.fromList(List<int>.generate(32, (index) => index));
    final plain = Uint8List.fromList(utf8.encode('segredo portátil'));
    final encrypted = EtrCrypto.encrypt(plain, key, nonce: Uint8List.fromList(List<int>.filled(12, 7)));
    expect(utf8.decode(EtrCrypto.decrypt(encrypted, key)), 'segredo portátil');
    final tampered = EtrEncryptedData(encrypted.nonce, Uint8List.fromList(encrypted.ciphertext)..[0] ^= 1);
    expect(() => EtrCrypto.decrypt(tampered, key), throwsA(isA<EtrFormatException>()));
  });

  test('limite de razão de compressão bloqueia ZIP bomb sintético', () async {
    final directory = await Directory.systemTemp.createTemp('etr-bomb-');
    addTearDown(() => directory.delete(recursive: true));
    final data = List<int>.filled(100000, 0);
    final file = File('${directory.path}/bomb.etr');
    final manifest = EtrManifest(archiveId: 'bomb', createdAt: DateTime.utc(2026, 12, 21), producer: 'test', entries: [descriptor('records/bomb.ndjson', data, 'records')]);
    await const EtrArchiveWriter().write(file: file, manifest: manifest, entries: [EtrEntrySource(path: 'records/bomb.ndjson', data: Stream.value(data))]);
    await expectLater(EtrArchiveValidator(limits: const EtrLimits(maxCompressionRatio: 2)).validate(file), throwsA(isA<EtrFormatException>()));
  });
}
