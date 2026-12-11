import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

import 'package:aeterna_mobile/screens/conta_congelada_screen.dart';

void main() {
  testWidgets('M11 mostra que a história congelada está preservada', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ContaCongeladaScreen()));
    expect(find.text('Sua história está preservada'), findsOneWidget);
    expect(find.text('Recuperação disponível na M.12'), findsOneWidget);
  });
}
