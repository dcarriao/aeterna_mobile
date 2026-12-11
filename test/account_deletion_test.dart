import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aeterna_mobile/screens/account_deletion_screen.dart';

void main() {
  testWidgets('M13 apresenta exclusão voluntária sem coerção', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AccountDeletionScreen()));
    expect(find.text('Exclusão voluntária'), findsOneWidget);
    expect(find.text('Ver consequências'), findsOneWidget);
  });
}
