import 'package:aeterna_mobile/screens/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'onboarding_visto': true});
  });

  void naoDeveEntrar() {
    fail('O teste não possui uma sessão remota configurada.');
  }

  Future<void> abrirLogin(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(onEntrar: naoDeveEntrar),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('exibe a tela de autenticação vigente', (tester) async {
    await abrirLogin(tester);

    expect(find.text('E-mail'), findsOneWidget);
    expect(find.text('Senha'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Entrar'), findsOneWidget);
  });

  testWidgets('não simula login quando o bridge não está configurado', (tester) async {
    await abrirLogin(tester);

    await tester.enterText(find.byType(TextFormField).at(0), 'teste@aeterna.com');
    await tester.enterText(find.byType(TextFormField).at(1), '1234');
    await tester.tap(find.widgetWithText(FilledButton, 'Entrar'));
    await tester.pumpAndSettle();

    expect(find.text('E-mail ou senha incorretos.'), findsOneWidget);
    expect(find.text('E-mail'), findsOneWidget);
  });
}
