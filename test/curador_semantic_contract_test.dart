import 'package:flutter_test/flutter_test.dart';

import '../lib/curador/curador_fallback.dart';

void main() {
  test('preserva o contexto original quando a narrativa falha', () {
    expect(
      montarContextoEnriquecidoFallback(
        'A viagem começou na casa antiga.',
        const ['Minha irmã estava comigo.'],
      ),
      'A viagem começou na casa antiga.\n\nMinha irmã estava comigo.',
    );
  });
}
