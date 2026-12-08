import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/widgets/art.dart';
import 'package:mis_camaras/widgets/ui_kit.dart';

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [child])),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  const c = Colors.teal;

  testWidgets('radar con y sin búsqueda', (tester) async {
    await _pump(tester, const ScanRadar(color: c, active: true, found: 5));
    await _pump(tester, const ScanRadar(color: c, active: false, found: 0, size: 100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('anillo de salud', (tester) async {
    await _pump(tester, const HealthRing(value: 0.75, color: c, label: 'en orden'));
    expect(find.text('75%'), findsOneWidget);
    await _pump(tester, const HealthRing(value: 0, color: c, label: 'revisando', busy: true));
    expect(tester.takeException(), isNull);
  });

  testWidgets('REC y halo', (tester) async {
    await _pump(tester, const RecPulse(recording: true, label: 'REC 3/4'));
    expect(find.text('REC 3/4'), findsOneWidget);
    await _pump(tester, const RecPulse(recording: false));
    expect(find.text('SIN GRABAR'), findsOneWidget);
    await _pump(tester, const GlowHalo(color: c, child: Icon(Icons.person)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('diagrama de enlace, sano y cortado', (tester) async {
    const nodes = [
      LinkNode(Icons.videocam, 'Canal 3'),
      LinkNode(Icons.router, 'Red'),
      LinkNode(Icons.dns, 'NVR con un nombre muy largo que no cabe'),
    ];
    await _pump(tester, const LinkDiagram(nodes: nodes, color: c));
    await _pump(tester, const LinkDiagram(nodes: nodes, color: c, broken: true));
    expect(find.text('Canal 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('encabezado, tarjeta, pasos y barra', (tester) async {
    await _pump(
      tester,
      Column(
        children: [
          const HeroHeader(
            art: Icon(Icons.star, size: 80),
            title: 'Título',
            subtitle: 'Explicación corta',
          ),
          const SurfaceCard(tint: c, child: ListTile(title: Text('Tarjeta'))),
          const StepHeader(2, 'Cómo entrar', subtitle: 'Usuario y contraseña'),
          const StepNumber(3, color: c, done: true),
          const GlowBar(value: 0.4, color: c),
        ],
      ),
    );
    expect(find.text('Título'), findsOneWidget);
    expect(find.text('Cómo entrar'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
