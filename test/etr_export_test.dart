import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:aeterna_mobile/services/etr/etr.dart';
import 'package:aeterna_mobile/services/etr/etr_export_service.dart';

void main() {
  test('derivação de chave é determinística e o cancelamento é cooperativo', () {
    final salt = Uint8List.fromList(List<int>.filled(16, 4));
    final first = EtrCrypto.deriveKey('senha de fixture segura', salt);
    final second = EtrCrypto.deriveKey('senha de fixture segura', salt);
    expect(first, second);
    final controller = EtrExportController();
    expect(controller.isCanceled, isFalse);
    controller.cancel();
    expect(controller.isCanceled, isTrue);
    expect(const EtrExportProgress(5, 10, 'teste').fraction, 0.5);
  });

  test('criptografia de arquivo usa fluxo e não altera o original', () async {
    final directory = await Directory.systemTemp.createTemp('etr-export-test-');
    addTearDown(() => directory.delete(recursive: true));
    final input = File('${directory.path}/input.bin');
    final output = File('${directory.path}/encrypted.bin');
    final original = Uint8List.fromList(List<int>.generate(120000, (index) => index % 251));
    await input.writeAsBytes(original);
    await EtrCrypto.encryptFile(
      input: input,
      output: output,
      key: Uint8List.fromList(List<int>.filled(32, 9)),
      nonce: Uint8List.fromList(List<int>.filled(12, 3)),
    );
    expect(await input.readAsBytes(), original);
    expect((await output.length()) > original.length, isTrue);
  });
}
