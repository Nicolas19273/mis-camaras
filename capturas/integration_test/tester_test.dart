// Prueba del modo tester (DMSS / Hik-Connect) contra un Hikvision y un Dahua
// simulados con las fallas típicas (capturas/tester_simulado.py). Hace lo que
// haría un instalador: escribe la IP y la contraseña, toca "Probar y arreglar
// hasta que quede bien", y después revisa en el equipo simulado que de verdad
// quedó todo arreglado. También prueba "Deshacer".
//
// Cada resultado queda en el registro como «[tester] {...}» y las pantallas en
// capturas/ (las guarda test_driver/integration_test.dart).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:mis_camaras/screens/app_tester_screen.dart';
import 'package:mis_camaras/theme.dart';

const anfitrion = '10.0.2.2';

void registrar(Map<String, Object?> dato) => debugPrint('[tester] ${jsonEncode(dato)}');

Future<Map<String, dynamic>> estadoSimulado() async {
  final cliente = HttpClient();
  try {
    final pedido = await cliente.getUrl(Uri.parse('http://$anfitrion:8081/estado'));
    final respuesta = await pedido.close();
    return jsonDecode(await respuesta.transform(utf8.decoder).join()) as Map<String, dynamic>;
  } finally {
    cliente.close(force: true);
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('modo tester con Hikvision y Dahua simulados', timeout: const Timeout(Duration(minutes: 12)), (tester) async {
    final fallos = <String>[];
    void comprobar(bool ok, String que) {
      registrar({'tipo': 'comprobacion', 'ok': ok, 'que': que});
      if (!ok) fallos.add(que);
    }

    Future<void> espera([int ms = 600]) async {
      final fin = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(fin)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    }

    var numero = 0;
    Future<void> captura(String nombre) async {
      numero++;
      await espera(500);
      try {
        await binding.takeScreenshot('${numero.toString().padLeft(2, '0')}-$nombre');
      } catch (e) {
        registrar({'tipo': 'captura', 'error': '$e'});
      }
    }

    /// Espera a que termine (desaparece el texto de estado), hasta [segundos].
    Future<bool> esperarFin(int segundos) async {
      final fin = DateTime.now().add(Duration(seconds: segundos));
      await espera(1500);
      while (DateTime.now().isBefore(fin)) {
        if (find.byKey(const Key('tester-estado')).evaluate().isEmpty) return true;
        await espera(500);
      }
      return false;
    }

    String textoDe(Key key) {
      final f = find.byKey(key);
      if (f.evaluate().isEmpty) return '';
      final w = f.evaluate().first.widget;
      return w is Text ? (w.data ?? '') : '';
    }

    Future<void> escribir(String key, String texto) async {
      await tester.enterText(find.byKey(Key(key)), texto);
      await espera(200);
    }

    Future<void> tocar(Key key) async {
      final f = find.byKey(key);
      await tester.ensureVisible(f);
      await espera(200);
      await tester.tap(f);
      await espera(300);
    }

    final lista = find.descendant(of: find.byKey(const Key('tester-lista')), matching: find.byType(Scrollable)).first;

    /// Vuelve arriba de la lista (hasta ver el campo de la IP).
    Future<void> subir() async {
      try {
        await tester.scrollUntilVisible(find.byKey(const Key('tester-ip')), -500, scrollable: lista, maxScrolls: 60);
      } catch (_) {}
      await tester.drag(lista, const Offset(0, 600));
      await espera(400);
    }

    Future<void> bajarHasta(Key key) async {
      await tester.scrollUntilVisible(find.byKey(key), 300, scrollable: lista, maxScrolls: 60);
      await espera(300);
    }

    /// Estado de cada revisión que muestra la pantalla (baja por la lista,
    /// porque solo existen las tarjetas que están a la vista).
    Future<Map<String, String>> revisiones() async {
      final out = <String, String>{};
      await subir();
      for (final id in ['conexion', 'acceso', 'router', 'dns', 'hora', 'nube', 'video', 'secundario', 'alertas', 'seguridad', 'puertos']) {
        final f = find.byKey(Key('tester-item-$id'));
        try {
          await tester.scrollUntilVisible(f, 250, scrollable: lista, maxScrolls: 60);
        } catch (_) {
          out[id] = 'no está';
          continue;
        }
        final icono = find.descendant(of: f, matching: find.byType(Icon));
        final i = icono.evaluate().isEmpty ? null : (icono.evaluate().first.widget as Icon).icon;
        out[id] = switch (i) {
          Icons.check_circle_rounded => 'ok',
          Icons.warning_amber_rounded => 'aviso',
          Icons.error_rounded => 'mal',
          Icons.info_outline_rounded => 'info',
          _ => '?',
        };
      }
      await subir();
      return out;
    }

    await binding.convertFlutterSurfaceToImage();
    await tester.pumpWidget(MaterialApp(theme: buildTheme(const Color(0xFF38BDF8)), home: const AppTesterScreen()));
    await espera(800);
    await captura('tester-vacio');

    // ---------------- Hikvision ----------------
    await escribir('tester-ip', anfitrion);
    await escribir('tester-puerto', '8081');
    await escribir('tester-clave', 'Prueba123');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tocar(const Key('tester-solo-revisar'));
    await esperarFin(60);
    final antesHik = await revisiones();
    registrar({'tipo': 'revision', 'equipo': 'hikvision', 'momento': 'antes', 'items': antesHik});
    comprobar(antesHik['dns'] == 'mal', 'Hikvision: detecta DNS 0.0.0.0');
    comprobar(antesHik['router'] == 'mal', 'Hikvision: detecta que no tiene router');
    comprobar(antesHik['nube'] == 'mal', 'Hikvision: detecta Hik-Connect apagado');
    comprobar(antesHik['video'] == 'aviso', 'Hikvision: detecta H.265+ / imagen completa cada 5 s');
    comprobar(antesHik['secundario'] == 'mal', 'Hikvision: detecta video secundario apagado');
    comprobar(antesHik['alertas'] == 'aviso', 'Hikvision: detecta alertas apagadas');
    comprobar(antesHik['hora'] == 'mal', 'Hikvision: detecta la hora corrida 1 h');
    await captura('hik-revision');
    await bajarHasta(const Key('tester-item-alertas'));
    await captura('hik-revision-abajo');
    await subir();

    await tocar(const Key('tester-hasta-que-quede-bien'));
    await espera(4000);
    await captura('hik-arreglando');
    final terminoHik = await esperarFin(240);
    comprobar(terminoHik, 'Hikvision: terminó antes de 4 minutos');
    final despuesHik = await revisiones();
    await subir();
    final resumenHik = textoDe(const Key('tester-resumen'));
    registrar({'tipo': 'revision', 'equipo': 'hikvision', 'momento': 'despues', 'items': despuesHik, 'resumen': resumenHik});
    comprobar(resumenHik.contains('Todo listo'), 'Hikvision: dice "Todo listo para Hik-Connect"');
    comprobar(despuesHik.values.every((v) => v == 'ok' || v == 'info'), 'Hikvision: todas las revisiones quedaron bien');
    await captura('hik-listo');

    var e = await estadoSimulado();
    final hik = e['hik'] as Map<String, dynamic>;
    registrar({'tipo': 'equipo', 'equipo': 'hikvision', 'estado': hik});
    comprobar(hik['dns1'] == '8.8.8.8', 'Hikvision (equipo): DNS 8.8.8.8');
    comprobar(hik['gateway'] == '192.168.1.1', 'Hikvision (equipo): router 192.168.1.1');
    comprobar(hik['ezviz'] == true && (hik['codigo'] as String).length >= 8, 'Hikvision (equipo): Hik-Connect activado con código');
    comprobar(hik['smart'] == false && hik['gop'] == 20, 'Hikvision (equipo): sin H.265+ y una imagen completa por segundo');
    comprobar(hik['sub'] == true, 'Hikvision (equipo): video secundario activado');
    comprobar(hik['movimiento'] == true && hik['centro'] == true, 'Hikvision (equipo): alertas activadas');
    comprobar((hik['hora_corrida_s'] as num).abs() < 7200, 'Hikvision (equipo): hora puesta');

    // El código y el número de serie para agregarlo en Hik-Connect.
    await bajarHasta(const Key('tester-codigo'));
    final codigoEnPantalla = find.byKey(const Key('tester-codigo')).evaluate().isNotEmpty;
    comprobar(codigoEnPantalla, 'Hikvision: muestra el código de verificación para Hik-Connect');
    await captura('hik-agregar');

    // El equipo pidió reiniciar (al cambiar la red): la app lo ofrece y vuelve a revisar.
    await subir();
    final reiniciar = find.byKey(const Key('tester-reiniciar'));
    comprobar(reiniciar.evaluate().isNotEmpty, 'Hikvision: ofrece reiniciar porque el equipo lo pidió');
    if (reiniciar.evaluate().isNotEmpty) {
      await captura('hik-pide-reinicio');
      await tocar(const Key('tester-reiniciar'));
      await espera(3000);
      await captura('hik-reiniciando');
      comprobar(await esperarFin(150), 'Hikvision: volvió a revisar después del reinicio');
      e = await estadoSimulado();
      final cambiosSim = (e['cambios'] as List).map((c) => (c as Map)['cambio']).toList();
      comprobar(cambiosSim.contains('reinicio'), 'Hikvision (equipo): recibió la orden de reinicio');
      final trasReinicio = await revisiones();
      comprobar(trasReinicio.values.every((v) => v == 'ok' || v == 'info'), 'Hikvision: todo sigue bien tras el reinicio');
    }

    // Deshacer el cambio de las alertas y comprobar que el equipo vuelve atrás.
    final deshacer = find.byKey(const Key('tester-deshacer-Alertas'));
    try {
      await tester.scrollUntilVisible(deshacer, 250, scrollable: lista, maxScrolls: 60);
      await espera(300);
      await tester.tap(deshacer);
      await espera(2500);
      e = await estadoSimulado();
      final h2 = e['hik'] as Map<String, dynamic>;
      comprobar(h2['centro'] == false && h2['movimiento'] == false, 'Hikvision: "Deshacer" devolvió las alertas como estaban');
      await captura('hik-deshacer');
    } catch (err) {
      comprobar(false, 'Hikvision: hay botón "Deshacer" en las alertas ($err)');
    }

    // ---------------- Dahua ----------------
    await subir();
    await escribir('tester-puerto', '8082');
    await tester.tap(find.text('Detectar'));
    await espera(300);
    await tocar(const Key('tester-solo-revisar'));
    await esperarFin(60);
    final antesDahua = await revisiones();
    registrar({'tipo': 'revision', 'equipo': 'dahua', 'momento': 'antes', 'items': antesDahua});
    comprobar(antesDahua['nube'] == 'mal', 'Dahua: detecta P2P apagado');
    comprobar(antesDahua['dns'] == 'mal', 'Dahua: detecta DNS 0.0.0.0');
    comprobar(antesDahua['video'] == 'aviso', 'Dahua: detecta codificación inteligente / imagen cada 5 s');
    comprobar(antesDahua['secundario'] == 'mal', 'Dahua: detecta video secundario apagado');
    comprobar(antesDahua['alertas'] == 'aviso', 'Dahua: detecta movimiento apagado');
    await captura('dahua-revision');

    final arreglarTodo = find.byKey(const Key('tester-arreglar-todo'));
    comprobar(arreglarTodo.evaluate().isNotEmpty, 'Dahua: muestra "Arreglar todo"');
    if (arreglarTodo.evaluate().isNotEmpty) {
      await tocar(const Key('tester-arreglar-todo'));
      await esperarFin(120);
    }
    final despuesDahua = await revisiones();
    await subir();
    final resumenDahua = textoDe(const Key('tester-resumen'));
    registrar({'tipo': 'revision', 'equipo': 'dahua', 'momento': 'despues', 'items': despuesDahua, 'resumen': resumenDahua});
    comprobar(despuesDahua.values.every((v) => v == 'ok' || v == 'info'), 'Dahua: todas las revisiones quedaron bien');
    await captura('dahua-listo');

    e = await estadoSimulado();
    final d = e['dahua'] as Map<String, dynamic>;
    registrar({'tipo': 'equipo', 'equipo': 'dahua', 'estado': d});
    comprobar(d['T2UServer.Enable'] == 'true', 'Dahua (equipo): P2P activado');
    comprobar(d['Network.eth0.DnsServers[0]'] == '8.8.8.8', 'Dahua (equipo): DNS 8.8.8.8');
    comprobar(d['Encode[0].MainFormat[0].Video.GOP'] == '25', 'Dahua (equipo): una imagen completa por segundo');
    comprobar(d['SmartEncode[0][0].Enable'] == 'false', 'Dahua (equipo): codificación inteligente apagada');
    comprobar(d['Encode[0].ExtraFormat[0].VideoEnable'] == 'true', 'Dahua (equipo): video secundario activado');
    comprobar(d['MotionDetect[0].Enable'] == 'true', 'Dahua (equipo): detección de movimiento activada');

    await tester.drag(lista, const Offset(0, -6000));
    await espera(600);
    await captura('dahua-agregar');

    registrar({'tipo': 'final', 'fallos': fallos});
    expect(fallos, isEmpty, reason: fallos.join('\n'));
  });
}
