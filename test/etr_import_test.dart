import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aeterna_mobile/services/etr/etr.dart';

void main() {
  test('fixture M10 contém referências portáveis e nenhuma credencial', () async {
    final fixture = jsonDecode(await File('test/fixtures/m10_etr_fixture.json').readAsString()) as Map<String, dynamic>;
    final text = jsonEncode(fixture);
    expect(text, isNot(contains('senha_hash')));
    expect(text, isNot(contains('cpf')));
    expect((fixture['records'] as List).every((item) => (item as Map)['portable_id'].toString().startsWith('etr_')), isTrue);
  });

  test('M10 descriptografa mídia em fluxo e rejeita senha incorreta', () async {
    final directory = await Directory.systemTemp.createTemp('m10-etr-test-');
    final plain = File('${directory.path}/plain.bin')..writeAsBytesSync(List<int>.generate(8193, (index) => index % 251));
    final encrypted = File('${directory.path}/encrypted.bin');
    final recovered = File('${directory.path}/recovered.bin');
    final key = EtrCrypto.deriveKey('fixture-password-123', Uint8List.fromList(List<int>.generate(16, (index) => index)));
    try {
      await EtrCrypto.encryptFile(input: plain, output: encrypted, key: key, nonce: Uint8List.fromList(List<int>.generate(12, (index) => index + 1)));
      await EtrCrypto.decryptStreamToFile(input: encrypted.openRead(), output: recovered, key: key);
      expect(await recovered.readAsBytes(), equals(await plain.readAsBytes()));
      expect(sha256.convert(await encrypted.readAsBytes()).toString(), hasLength(64));
      await expectLater(EtrCrypto.decryptStreamToFile(input: encrypted.openRead(), output: File('${directory.path}/wrong.bin'), key: EtrCrypto.deriveKey('wrong-password-123', Uint8List.fromList(List<int>.generate(16, (index) => index)))), throwsA(isA<Exception>()));
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
