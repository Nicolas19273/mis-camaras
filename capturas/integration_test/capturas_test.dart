// Recorre la app en un emulador con datos de prueba y cámaras simuladas, y
// saca una captura de cada pantalla (para revisar la interfaz).
//
// No es una prueba de «pasa / no pasa»: si un paso no encuentra lo que busca,
// lo anota en el registro y sigue con el siguiente, para no perder capturas.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'package:mis_camaras/app.dart';
import 'package:mis_camaras/features/day_summary.dart';
import 'package:mis_camaras/features/detector.dart';
import 'package:mis_camaras/models/device.dart';
import 'package:mis_camaras/models/profile.dart';
import 'package:mis_camaras/services/app_store.dart';
import 'package:mis_camaras/services/frame_cache.dart';
import 'package:mis_camaras/services/update_service.dart';

/// El emulador llega al computador que lo corre (donde están las cámaras simuladas) por esta IP.
const anfitrion = '10.0.2.2';

/// Segunda dirección del mismo computador (con «adb reverse»), para que la app
/// no tome las cámaras sueltas como repetidas del NVR.
const anfitrion2 = '127.0.0.1';

/// Una «última imagen» de prueba para cada cámara: en el emulador el video no
/// se dibuja, así que la app muestra esta imagen (como hace mientras conecta).
Future<List<int>> imagenDePrueba(String nombre, int tono) async {
  const w = 640.0, h = 360.0;
  final grabadora = ui.PictureRecorder();
  final c = Canvas(grabadora);
  final cielo = HSLColor.fromAHSL(1, (tono * 47 % 360).toDouble(), 0.25, 0.32).toColor();
  c.drawRect(const Rect.fromLTWH(0, 0, w, h),
      Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(0, h), [cielo, const Color(0xFF1C2028)]));
  c.drawRect(const Rect.fromLTWH(0, h * 0.62, w, h * 0.38), Paint()..color = const Color(0xFF2A2D33));
  final edificio = Paint()..color = const Color(0xFF3A3F48);
  c.drawRect(Rect.fromLTWH(60.0 + tono * 30 % 200, 110, 180, 120), edificio);
  c.drawRect(Rect.fromLTWH(330.0 - tono * 20 % 120, 80, 220, 150), edificio);
  final ventana = Paint()..color = const Color(0xFF8FA3B8).withValues(alpha: 0.5);
  for (var i = 0; i < 4; i++) {
    c.drawRect(Rect.fromLTWH(350.0 - tono * 20 % 120 + i * 50, 100, 30, 30), ventana);
  }
  final texto = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 18))
    ..pushStyle(ui.TextStyle(color: const Color(0xFFFFFFFF)))
    ..addText('$nombre   2026-12-03 10:24:1$tono');
  final parrafo = texto.build()..layout(const ui.ParagraphConstraints(width: 600));
  c.drawParagraph(parrafo, const Offset(16, 12));
  final imagen = await grabadora.endRecording().toImage(w.toInt(), h.toInt());
  final datos = await imagen.toByteData(format: ui.ImageByteFormat.png);
  return datos!.buffer.asUint8List();
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('capturas de la interfaz', (tester) async {
    final erroresOriginal = FlutterError.onError;
    final registro = <String>[];
    FlutterError.onError = (detalle) => registro.add('ERROR UI: ${detalle.exceptionAsString().split('\n').first}');

    var numero = 0;
    late Directory carpeta;

    Future<void> espera([int ms = 800]) async {
      // Sin pumpAndSettle: el video y el reloj se mueven siempre.
      final fin = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(fin)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> captura(String nombre) async {
      numero++;
      final archivo = '${numero.toString().padLeft(2, '0')}-$nombre';
      await espera(400);
      try {
        final bytes = await binding.takeScreenshot(archivo);
        await File('${carpeta.path}/$archivo.png').writeAsBytes(bytes);
        registro.add('captura: $archivo');
      } catch (e) {
        registro.add('NO SE PUDO CAPTURAR $archivo: $e');
      }
    }

    Future<bool> tocar(Finder f, {bool largo = false, String? nota}) async {
      if (f.evaluate().isEmpty) {
        registro.add('no encontré: ${nota ?? f.toString()}');
        return false;
      }
      try {
        if (largo) {
          await tester.longPress(f.first, warnIfMissed: false);
        } else {
          await tester.tap(f.first, warnIfMissed: false);
        }
      } catch (e) {
        registro.add('falló tocar ${nota ?? ''}: $e');
        return false;
      }
      await espera();
      return true;
    }

    Future<void> atras() async {
      await tester.binding.handlePopRoute();
      await espera();
    }

    Future<void> bajar() async {
      final lista = find.byType(Scrollable);
      if (lista.evaluate().isEmpty) return;
      try {
        await tester.drag(lista.last, const Offset(0, -500), warnIfMissed: false);
      } catch (_) {}
      await espera();
    }

    Future<void> paso(String nombre, Future<void> Function() hacer) async {
      registro.add('--- $nombre');
      try {
        await hacer();
      } catch (e) {
        registro.add('FALLÓ EL PASO $nombre: $e');
      }
    }

    final aviso = find.text('Separar las cámaras por red');

    Future<void> cerrarAvisoRed({bool capturar = false}) async {
      for (var i = 0; i < 40 && aviso.evaluate().isEmpty; i++) {
        await espera(200);
      }
      if (aviso.evaluate().isNotEmpty) {
        if (capturar) await captura('aviso-red');
        await tocar(find.text('Ahora no'));
      }
    }

    /// Vuelve a la pantalla del cliente (con la barra de pestañas abajo), venga de donde venga.
    Future<bool> volverAlCliente({String pestana = 'En vivo'}) async {
      for (var i = 0; i < 4; i++) {
        if (find.byType(NavigationBar).evaluate().isNotEmpty && find.byType(BottomSheet).evaluate().isEmpty &&
            find.byType(Dialog).evaluate().isEmpty) {
          break;
        }
        if (find.text('Nuevo cliente').evaluate().isNotEmpty) {
          await tocar(find.text('Ferretería Los Lagos'), nota: 'cliente demo');
          await cerrarAvisoRed();
          await espera(2000);
          continue;
        }
        await atras();
      }
      if (find.byType(NavigationBar).evaluate().isEmpty) {
        registro.add('no pude volver al cliente');
        await captura('perdido');
        return false;
      }
      final destino = find.descendant(of: find.byType(NavigationBar), matching: find.text(pestana));
      if (destino.evaluate().isNotEmpty) {
        await tester.tap(destino.first, warnIfMissed: false);
        await espera(1500);
      }
      return true;
    }

    try {
      carpeta = Directory('${(await getApplicationDocumentsDirectory()).path}/capturas');
      await carpeta.create(recursive: true);

      MediaKit.ensureInitialized();
      final store = AppStore();
      await store.load();

      // ------------------------------------------------------------ datos de prueba
      final ahora = DateTime.now();
      await store.saveProfile(ClientProfile(
        id: 'demo-ferreteria',
        name: 'Ferretería Los Lagos',
        address: 'Av. Mackenna 1234, Osorno',
        phone: '+56 9 1234 5678',
        contact: 'Carlos (dueño)',
        notes: 'Router en la bodega. NVR detrás del mesón.',
        colorIndex: 1,
        createdAt: ahora.subtract(const Duration(days: 40)),
        lastOpenedAt: ahora.subtract(const Duration(days: 2)),
      ));
      await store.saveProfile(ClientProfile(
        id: 'demo-casa',
        name: 'Casa Familia Soto',
        address: 'Los Carrera 88, Osorno',
        colorIndex: 3,
        createdAt: ahora.subtract(const Duration(days: 10)),
      ));
      await store.saveDevice(const Device(
        id: 'demo-nvr',
        name: 'NVR Mesón',
        brand: Brand.hikvision,
        host: anfitrion,
        rtspPort: 8554,
        httpPort: 8080,
        password: 'demo',
        channels: 4,
        channelNames: {1: 'Entrada', 2: 'Caja', 3: 'Bodega', 4: 'Estacionamiento'},
        network: Device.anyNetwork,
        profileId: 'demo-ferreteria',
      ));
      await store.saveDevice(const Device(
        id: 'demo-dahua',
        name: 'Cámara patio',
        brand: Brand.dahua,
        host: anfitrion2,
        rtspPort: 8554,
        httpPort: 8081,
        password: 'demo',
        network: Device.anyNetwork,
        profileId: 'demo-ferreteria',
      ));
      await store.saveDevice(const Device(
        id: 'demo-vivotek',
        name: 'Domo pasillo',
        brand: Brand.vivotek,
        host: 'localhost',
        rtspPort: 8554,
        httpPort: 8082,
        password: 'demo',
        network: Device.anyNetwork,
        profileId: 'demo-ferreteria',
      ));
      store.closeProfile();
      final imagenes = {
        'demo-nvr#1': 'Entrada', 'demo-nvr#2': 'Caja', 'demo-nvr#3': 'Bodega',
        'demo-nvr#4': 'Estacionamiento', 'demo-dahua#1': 'Patio', 'demo-vivotek#1': 'Pasillo',
      };
      var tono = 0;
      for (final e in imagenes.entries) {
        await FrameCache.instance.save(e.key, Uint8List.fromList(await imagenDePrueba(e.value, tono++)));
      }

      await tester.pumpWidget(MisCamarasApp(store: store, updates: UpdateService()));
      await binding.convertFlutterSurfaceToImage();
      await espera(150);
      await captura('bienvenida');
      await espera(3000);

      // ------------------------------------------------------------ recorrido
      await paso('lista de clientes', () async {
        await captura('clientes');
      });

      Future<bool> tocarVisible(Finder f, {String? nota}) async {
        if (f.evaluate().isEmpty) {
          // Las listas largas construyen sus filas al bajar: buscarla bajando.
          try {
            await tester.scrollUntilVisible(f.first, 250,
                scrollable: find.byType(Scrollable).last, maxScrolls: 20);
          } catch (_) {}
        }
        if (f.evaluate().isEmpty) {
          registro.add('no encontré: ${nota ?? f.toString()}');
          return false;
        }
        try {
          await tester.ensureVisible(f.first);
          await espera(400);
        } catch (_) {}
        return tocar(f, nota: nota);
      }

      await paso('nuevo cliente', () async {
        if (await tocar(find.text('Nuevo cliente'), nota: 'Nuevo cliente')) {
          await captura('nuevo-cliente');
          await bajar();
          await captura('nuevo-cliente-abajo');
          FocusManager.instance.primaryFocus?.unfocus();
          await espera(800);
          if (await tocarVisible(find.text('Proteger con PIN'), nota: 'Proteger con PIN')) {
            await espera(800);
            await captura('pin');
            await atras();
          }
          await atras();
        }
      });

      await paso('ajustes', () async {
        if (await tocar(find.byTooltip('Ajustes de la app'), nota: 'Ajustes')) {
          await captura('ajustes');
          await bajar();
          await captura('ajustes-abajo');
          await atras();
        }
      });

      await paso('entrar al cliente', () async {
        await tocar(find.text('Ferretería Los Lagos'), nota: 'cliente demo');
        // El aviso del WiFi aparece un momento después de entrar.
        await cerrarAvisoRed(capturar: true);
        await espera(8000); // que conecte el video
        await captura('en-vivo');
      });

      await paso('menú de una cámara (toque largo)', () async {
        await volverAlCliente(pestana: 'En vivo');
        if (await tocar(find.text('Entrada'), largo: true, nota: 'cámara Entrada')) {
          await captura('menu-camara');
          if (await tocar(find.text('Ver en pantalla completa'))) {
            await espera(5000);
            await captura('pantalla-completa');
            await tester.tapAt(tester.getCenter(find.byType(Scaffold).last));
            await espera();
            await captura('pantalla-completa-controles');
            await atras();
          } else {
            await atras();
          }
        }
      });

      await paso('renombrar cámara', () async {
        await volverAlCliente();
        if (await tocar(find.text('Bodega'), largo: true, nota: 'cámara Bodega')) {
          if (await tocar(find.text('Renombrar cámara'))) {
            await captura('renombrar');
          }
        }
      });

      await paso('mosaico a pantalla completa', () async {
        await volverAlCliente(pestana: 'En vivo');
        if (await tocar(find.byTooltip('Mosaico en pantalla completa'))) {
          await espera(5000);
          await captura('mosaico-completo');
          await atras();
        }
      });

      await paso('grabación (desde el menú de la cámara)', () async {
        await volverAlCliente(pestana: 'En vivo');
        if (await tocar(find.text('Entrada'), largo: true, nota: 'cámara Entrada')) {
          if (await tocar(find.text('Grabación'))) {
            await espera(4000);
            await captura('grabacion');
            await atras();
          } else {
            await atras();
          }
        }
      });

      await paso('reparar conexión con el NVR', () async {
        await volverAlCliente(pestana: 'En vivo');
        if (await tocar(find.text('Caja'), largo: true, nota: 'cámara Caja')) {
          if (await tocar(find.text('Reparar conexión con el NVR'))) {
            await espera(4000);
            await captura('reparar-nvr');
            await bajar();
            await captura('reparar-nvr-abajo');
            await atras();
          } else {
            await atras();
          }
        }
      });

      await paso('pestaña Equipos', () async {
        await volverAlCliente(pestana: 'Equipos');
        await captura('equipos');
      });

      await paso('menú de un equipo', () async {
        await volverAlCliente(pestana: 'Equipos');
        if (await tocar(find.byTooltip('Opciones del equipo'), nota: 'menú ⋮ del equipo')) {
          await captura('equipo-menu');
          await atras();
        }
      });

      await paso('ficha de un equipo', () async {
        await volverAlCliente(pestana: 'Equipos');
        if (await tocar(find.text('NVR Mesón'), nota: 'equipo NVR')) {
          await espera(4000);
          await captura('ficha-equipo');
          await bajar();
          await captura('ficha-equipo-abajo');
          if (await tocar(find.text('Editar datos').first, nota: 'Editar datos')) {
            await captura('equipo-formulario');
            await bajar();
            await captura('equipo-formulario-abajo');
            await atras();
          }
          await atras();
        }
      });

      await paso('herramientas del NVR', () async {
        await volverAlCliente(pestana: 'Equipos');
        if (await tocar(find.text('NVR Mesón'), nota: 'equipo NVR')) {
          await espera(3000);
          if (await tocarVisible(find.text('Grabación'), nota: 'Grabación (ficha)')) {
            await espera(5000);
            await captura('grabacion-ficha');
            await bajar();
            await captura('grabacion-ficha-abajo');
            await atras();
          }
          if (await tocarVisible(find.text('Cambiar IP'), nota: 'Cambiar IP')) {
            await espera(4000);
            await captura('cambiar-ip');
            await atras();
          }
          if (await tocarVisible(find.text('Nombres y visibilidad de cámaras'), nota: 'Nombres de cámaras')) {
            await espera(1500);
            await captura('nombres-camaras');
            await atras();
          }
          await atras();
        }
      });

      await paso('mover equipos', () async {
        await volverAlCliente(pestana: 'Inicio');
        if (await tocarVisible(find.text('Mover equipos a otro cliente'), nota: 'Mover equipos')) {
          await espera(1500);
          await captura('mover-equipos');
          await atras();
        }
      });

      await paso('chequeo general', () async {
        await volverAlCliente(pestana: 'Equipos');
        if (await tocar(find.text('Chequeo general'), nota: 'Chequeo general')) {
          await espera(6000);
          await captura('chequeo-general');
          await atras();
        }
      });

      await paso('buscar en mi red', () async {
        await volverAlCliente(pestana: 'Equipos');
        if (await tocar(find.text('Buscar en la red'), nota: 'Buscar en la red')) {
          await espera(6000);
          await captura('buscar-en-red');
          await atras();
        }
      });

      await paso('grupos', () async {
        await volverAlCliente(pestana: 'Equipos');
        if (await tocar(find.textContaining('Grupos'), nota: 'pestaña Grupos')) {
          await captura('grupos');
          await tocar(find.textContaining('Equipos').first);
        }
      });

      await paso('pestaña Inicio', () async {
        await volverAlCliente(pestana: 'Inicio');
        await captura('cliente');
        await bajar();
        await captura('cliente-abajo');
        await bajar();
        await captura('cliente-final');
      });
      Future<void> subirInicio() async {
        await volverAlCliente(pestana: 'Inicio');
        for (var i = 0; i < 4; i++) {
          final lista = find.byType(Scrollable);
          if (lista.evaluate().isEmpty) break;
          try {
            await tester.drag(lista.last, const Offset(0, 900), warnIfMissed: false);
          } catch (_) {}
          await espera(300);
        }
      }

      Future<void> subirInicio2() async {
        for (var i = 0; i < 3; i++) {
          final lista = find.byType(Scrollable);
          if (lista.evaluate().isEmpty) break;
          try {
            await tester.drag(lista.first, const Offset(0, 900), warnIfMissed: false);
          } catch (_) {}
          await espera(300);
        }
      }

      await paso('patentes', () async {
        await subirInicio();
        if (!await tocar(find.text('Patentes'), nota: 'Patentes')) return;
        await espera(1200);
        await captura('patentes');
        if (await tocar(find.text('Elegir cámaras'), nota: 'Elegir cámaras')) {
          await captura('patentes-camaras');
          await tocar(find.byType(CheckboxListTile).first, nota: 'primera cámara');
          await tocar(find.text('Listo'), nota: 'Listo');
        }
        await tocar(find.byType(Switch).first, nota: 'lector');
        await espera(9000);
        await captura('patentes-lector');
        await atras();
      });

      List<int> escena = const [];
      await paso('detector (foto HD de la cámara simulada)', () async {
        try {
          final cliente = HttpClient();
          final pedido = await cliente.getUrl(Uri.parse('http://$anfitrion:8080/ISAPI/Streaming/channels/101/picture'));
          final respuesta = await pedido.close();
          final bytes = <int>[];
          await for (final parte in respuesta) {
            bytes.addAll(parte);
          }
          cliente.close();
          escena = bytes;
          final ok = await Detector.instance.ready;
          registro.add('detector listo: $ok ${Detector.instance.error ?? ''} · foto ${bytes.length} bytes');
          final inicio = DateTime.now();
          final f = await Detector.instance.detectImage(Uint8List.fromList(bytes));
          final ms = DateTime.now().difference(inicio).inMilliseconds;
          registro.add('detector: ${f == null ? 'sin resultado' : '${f.persons} personas, ${f.animals} animales (${f.describe()})'} en $ms ms');
          registro.add('modelo: ${Detector.instance.describe()}');
          registro.add('error: ${Detector.instance.error}');
          // Una segunda vez (ya caliente) para medir.
          final t2 = DateTime.now();
          final f2 = await Detector.instance.detectImage(Uint8List.fromList(bytes));
          registro.add('detector (2ª): ${f2?.describe() ?? 'sin resultado'} en ${DateTime.now().difference(t2).inMilliseconds} ms · error: ${Detector.instance.error}');
          for (final d in f?.items ?? const []) {
            registro.add('  ${d.label} ${(d.score * 100).round()}% ${d.box}');
          }
        } catch (e) {
          registro.add('detector falló: $e');
        }
      });

      await paso('fotos de los movimientos (el emulador no saca fotos del video)', () async {
        if (escena.isEmpty) return;
        final hoy = DateTime.now();
        var n = 0;
        for (final c in store.cameras) {
          try {
            final eventos = await findMotion(c, DateTime(hoy.year, hoy.month, hoy.day), hoy);
            for (final e in eventos) {
              await FrameCache.instance.save(e.key, Uint8List.fromList(escena));
              n++;
            }
          } catch (_) {}
        }
        registro.add('fotos preparadas: $n');
      });

      await paso('resumen del día', () async {
        await subirInicio();
        if (!await tocar(find.text('Resumen del día'), nota: 'Resumen')) return;
        await espera(16000);
        await captura('resumen');
        await bajar();
        await espera(4000);
        await captura('resumen-abajo');
        await subirInicio2();
        if (await tocar(find.textContaining('Personas ·'), nota: 'filtro Personas')) {
          await espera(1500);
          await captura('resumen-personas');
          await tocar(find.textContaining('Animales ·'), nota: 'filtro Animales');
          await espera(1500);
          await captura('resumen-animales');
          await tocar(find.textContaining('Todo ·'), nota: 'filtro Todo');
        }
        final jugar = find.byIcon(Icons.play_arrow_rounded).evaluate().isNotEmpty
            ? find.byIcon(Icons.play_arrow_rounded)
            : find.byIcon(Icons.play_circle_outline_rounded);
        if (await tocarVisible(jugar, nota: 'un movimiento')) {
          await espera(3800);
          await captura('reproduccion');
          await espera(4000);
          await captura('reproduccion-seguimiento');
          await atras();
        }
        await atras();
      });

      await paso('comandos de voz', () async {
        await subirInicio();
        if (!await tocar(find.text('Comandos de voz'), nota: 'Voz')) return;
        await espera(2500);
        await captura('voz');
        await atras();
      });

      await paso('foto hd', () async {
        await volverAlCliente(pestana: 'En vivo');
        if (await tocar(find.text('Entrada'), nota: 'cámara Entrada')) {
          await espera(3000);
          await tocar(find.byType(Scaffold).first, nota: 'mostrar controles');
          if (await tocar(find.byIcon(Icons.hd_outlined), nota: 'botón HD')) {
            await espera(5000);
            await captura('foto-hd');
            if (await tocar(find.text('Patente'), nota: 'leer patente')) {
              await espera(3000);
              await captura('foto-hd-patente');
              await atras();
            }
            await atras();
          }
          await atras();
        }
      });

      await paso('guía (menú)', () async {
        await subirInicio();
        await bajar();
        await bajar();
        if (await tocar(find.text('Guía de configuración'), nota: 'Guía')) {
          await espera(1500);
          await captura('guia-menu');
          await atras();
        }
      });

    } finally {
      for (final linea in registro) {
        // ignore: avoid_print
        print('[capturas] $linea');
      }
      FlutterError.onError = erroresOriginal;
    }
  });
}
