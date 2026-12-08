// Prueba de atraso del video en vivo, en un emulador con cámaras simuladas.
//
// El video simulado trae dibujado en cada cuadro su número (12 cuadros blancos
// o negros arriba a la izquierda). Leyendo el cuadro que el reproductor está
// mostrando y comparándolo con el reloj, se sabe cuántos segundos de atraso
// lleva de verdad (no lo que cree la app).
//
// Hace lo mismo que la persona: abre una cámara con el seguimiento prendido,
// pasa a la 4.ª cámara y se queda mirando. Lo hace dos veces: como funcionaba
// antes (versión 1.1.49) y como funciona ahora, para comparar.
//
// Cada medición queda en el registro como «[atraso] {...}».

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:mis_camaras/features/live_tracking.dart';
import 'package:mis_camaras/models/device.dart';
import 'package:mis_camaras/screens/camera_view_screen.dart';
import 'package:mis_camaras/services/lag_guard.dart';
import 'package:mis_camaras/services/stream_pool.dart';
import 'package:mis_camaras/widgets/live_video.dart';

/// El computador que corre el emulador (cámaras simuladas y reloj).
const anfitrion = '10.0.2.2';

/// Cuadros por segundo con que se numera el video simulado.
const numeracion = 20;

void registrar(Map<String, Object?> dato) => debugPrint('[atraso] ${jsonEncode(dato)}');

/// Hora del computador (el emulador puede tener su reloj un poco corrido).
class RelojAnfitrion {
  double diferencia = 0; // anfitrión - emulador (s)
  double inicio = 0; // cuándo empezó a publicarse el video simulado
  double largo = 120; // duración del video simulado (se repite)

  Future<String> _get(String ruta) async {
    final cliente = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final pedido = await cliente.getUrl(Uri.parse('http://$anfitrion:8091$ruta'));
      final respuesta = await pedido.close();
      return await respuesta.transform(utf8.decoder).join();
    } finally {
      cliente.close(force: true);
    }
  }

  Future<void> sincronizar() async {
    final muestras = <double>[];
    for (var i = 0; i < 5; i++) {
      final antes = DateTime.now().microsecondsSinceEpoch / 1e6;
      final remoto = double.parse((await _get('/ahora')).trim());
      final despues = DateTime.now().microsecondsSinceEpoch / 1e6;
      muestras.add(remoto - (antes + despues) / 2);
    }
    muestras.sort();
    diferencia = muestras[muestras.length ~/ 2];
    final datos = jsonDecode(await _get('/inicio')) as Map<String, dynamic>;
    inicio = (datos['inicio'] as num).toDouble();
    largo = (datos['largo'] as num).toDouble();
  }

  double get ahora => DateTime.now().microsecondsSinceEpoch / 1e6 + diferencia;

  /// Atraso real de un cuadro con número [n], visto ahora.
  double? atrasoDe(int n) {
    if (n < 0 || n >= largo * numeracion) return null;
    final t = n / numeracion;
    final ahora = this.ahora;
    final vueltas = ((ahora + 0.5 - inicio - t) / largo).floor();
    final emitido = inicio + t + vueltas * largo;
    return ahora - emitido;
  }
}

/// Lee el número del cuadro (12 bits dibujados por ffmpeg; ver la prueba-atraso.yml).
int? leerNumero(Uint8List bgra, int w, int h) {
  // ignore: parameter_assignments
  final paso = bgra.length ~/ h; // bytes por fila
  w = paso ~/ 4; // ancho real de la foto (puede no ser el que informa el video)
  var n = 0;
  final y = (h * 0.05 + w * 0.02).round();
  for (var k = 0; k < 12; k++) {
    final x = (w * (0.04 + 0.06 * k + 0.02)).round();
    var suma = 0, cuenta = 0;
    for (var dy = -2; dy <= 2; dy++) {
      for (var dx = -2; dx <= 2; dx++) {
        final i = (y + dy) * paso + (x + dx) * 4;
        if (i < 0 || i + 2 >= bgra.length) continue;
        suma += (bgra[i] + bgra[i + 1] + bgra[i + 2]) ~/ 3;
        cuenta++;
      }
    }
    if (cuenta == 0) return null;
    final luz = suma / cuenta;
    if (luz > 90 && luz < 165) return null; // ni blanco ni negro: no se lee
    if (luz >= 165) n |= 1 << k;
  }
  return n;
}

Future<double?> atrasoReal(Player player, RelojAnfitrion reloj) async {
  final w = player.state.width ?? 0, h = player.state.height ?? 0;
  if (w == 0 || h == 0) return null;
  try {
    final crudo = await player.screenshot(format: null);
    if (crudo == null || crudo.length < h * 4 * 16) return null;
    final n = leerNumero(crudo, w, h);
    return n == null ? null : reloj.atrasoDe(n);
  } catch (_) {
    return null;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('atraso del video en vivo', timeout: const Timeout(Duration(minutes: 14)), (tester) async {
    MediaKit.ensureInitialized();
    LiveTuning.debugLog = (l) => debugPrint('[mpv] $l');
    // El emulador no puede dibujar el video (no crea el contexto OpenGL que
    // pide el reproductor): se decodifica igual, con todo su trabajo, sin dibujar.
    LiveTuning.videoOutput = 'null';
    final reloj = RelojAnfitrion();
    await reloj.sincronizar();
    registrar({'tipo': 'reloj', 'diferencia_s': reloj.diferencia, 'inicio': reloj.inicio, 'largo': reloj.largo});

    const equipo = Device(
      id: 'sim',
      name: 'Simulada',
      brand: Brand.hikvision,
      host: anfitrion,
      // 8555 = pasa por el intermediario que imita un WiFi que se traba.
      rtspPort: int.tryParse(const String.fromEnvironment('PUERTO')) ?? 8555,
      httpPort: 8080,
      password: 'demo',
      channels: 4,
      channelNames: {1: 'Uno', 2: 'Dos', 3: 'Tres', 4: 'PTZ_STARLIGHT'},
      network: Device.anyNetwork,
    );
    final camaras = [for (var c = 1; c <= 4; c++) CameraRef(equipo, c)];

    Future<void> espera(int ms) async {
      final fin = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(fin)) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await tester.pump();
      }
    }

    final segundos = int.tryParse(const String.fromEnvironment('SEGUNDOS')) ?? 90;

    for (final antiguo in [true, false]) {
      final fase = antiguo ? 'antes' : 'ahora';
      LiveTuning.legacy = antiguo;
      StreamPool.instance.clear();
      registrar({'tipo': 'fase', 'fase': fase});

      await tester.pumpWidget(MaterialApp(
        home: CameraViewScreen(
          cameras: camaras,
          initialIndex: 0,
          restoreSystemUi: false,
          initialFollow: FollowMode.boxes,
          initialStats: true,
        ),
      ));
      await espera(8000);
      // Como la persona: pasa de cámara en cámara hasta la 4.ª.
      for (var i = 0; i < 3; i++) {
        await tester.fling(find.byType(PageView), const Offset(-600, 0), 2000, warnIfMissed: false);
        await espera(4000);
      }

      final inicio = DateTime.now();
      var segundo = 0;
      while (DateTime.now().difference(inicio).inSeconds < segundos) {
        await espera(1000);
        segundo++;
        // Lo que se ve en pantalla: la 4.ª cámara (HD, o SD si la app cambió sola a SD).
        final vivos = tester.stateList<LiveVideoState>(find.byType(LiveVideo)).toList();
        final enPantalla = [
          for (final v in vivos)
            if (v.widget.url.endsWith('/401')) v.guard,
          for (final v in vivos)
            if (v.widget.url.endsWith('/402')) v.guard,
        ];
        final sd = [for (final g in LagGuard.all) if (g.name == 'SD (detección)') g];
        final fila = <String, Object?>{'tipo': 'medida', 'fase': fase, 's': segundo};
        if (enPantalla.isNotEmpty && enPantalla.first.name != 'HD') fila['cambio_a_sd'] = true;
        for (final (nombre, lista) in [('hd', enPantalla), ('sd', sd)]) {
          if (lista.isEmpty) continue;
          final g = lista.first;
          fila[nombre] = g.toJson();
          if (segundo % 2 == 0) fila['${nombre}_real_s'] = await atrasoReal(g.player, reloj);
        }
        registrar(fila);
      }
      await tester.pumpWidget(const SizedBox());
      await espera(3000);
    }
    LiveTuning.legacy = false;
    StreamPool.instance.clear();
  });
}
