import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aeterna_mobile/models/memoria.dart';
import 'package:aeterna_mobile/screens/home_screen.dart';

void main() {
  testWidgets('Home header fits a compact phone width', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onRegistrar: () {},
          onMinhaHistoria: () {},
          onAbrirMemoria: (_) {},
          onPessoas: () {},
          onPets: () {},
          onTimeline: () {},
          onCompartilhadas: () {},
          onPerfil: () {},
          onMemoriais: () {},
          onComunidades: () {},
          onFeedComunidades: () {},
          memorias: const <Memoria>[],
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Comunidades'), findsOneWidget);
    expect(find.byTooltip('Mapa da Vida'), findsOneWidget);
  });
}
