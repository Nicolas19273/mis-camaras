import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/features/detection.dart';
import 'package:mis_camaras/features/live_tracking.dart';
import 'package:mis_camaras/ptz/ptz.dart';

/// Cámara PTZ de mentira: anota lo que se le manda.
class _FakeDriver extends PtzDriver {
  final calls = <String>[];

  @override
  void move(double pan, double tilt) => calls.add('move ${pan.toStringAsFixed(2)} ${tilt.toStringAsFixed(2)}');

  @override
  void zoom(int direction) => calls.add('zoom $direction');

  @override
  void stop() => calls.add('stop');
}

/// Cámara que sabe centrar/encuadrar en un paso (como el domo Hikvision).
class _Fake3D extends _FakeDriver {
  @override
  bool get canCenter => true;

  @override
  void centerOn(double x, double y, {(double, double, double, double)? frame}) =>
      calls.add(frame == null ? 'centrar ${x.toStringAsFixed(2)} ${y.toStringAsFixed(2)}' : 'encuadrar');

  @override
  Future<Object?> savePosition() async => 'casa';

  @override
  void restorePosition(Object position) => calls.add('volver $position');
}

TrackedBox _person(int id, Box b, {double score = 0.8, bool moved = true, int seen = 2}) =>
    TrackedBox(id, DetKind.person, 'Persona', b, score)
      ..hasMoved = moved
      ..seen = seen;

void main() {
  group('qué se marca', () {
    test('solo lo que se mueve o es muy seguro, y no en lugares quietos', () {
      final quieto = _person(1, const Box(0.0, 0.1, 0.2, 0.9), moved: false);
      final seguro = _person(2, const Box(0.3, 0.1, 0.4, 0.9), moved: false, score: 0.9);
      final camina = _person(3, const Box(0.6, 0.1, 0.7, 0.9));
      final enRopa = _person(4, const Box(0.8, 0.1, 0.95, 0.9));
      const ropa = Detection(kind: DetKind.person, label: 'Persona', score: 0.6, box: Box(0.8, 0.1, 0.95, 0.9));
      final destello = _person(5, const Box(0.5, 0.5, 0.55, 0.7), seen: 1);
      final shown = filterTracks([quieto, seguro, camina, enRopa, destello], const [ropa]);
      expect(shown.map((t) => t.id), [2, 3]);
    });
  });

  group('a quién seguir', () {
    test('sigue a la misma persona mientras se vea', () {
      final p = TargetPicker();
      final chica = _person(1, const Box(0.1, 0.4, 0.15, 0.6));
      final grande = _person(2, const Box(0.5, 0.2, 0.7, 0.9));
      expect(p.pick([chica, grande])!.id, 2);
      // Aunque aparezca otra más grande, sigue a la primera.
      final otra = _person(3, const Box(0.2, 0.0, 0.6, 1.0));
      expect(p.pick([chica, grande, otra])!.id, 2);
      // Si se va, cambia a otra.
      expect(p.pick([chica, otra])!.id, 3);
      expect(p.pick(const []), isNull);
    });

    test('no sigue animales ni vehículos', () {
      final p = TargetPicker();
      final perro = TrackedBox(1, DetKind.animal, 'Animal', const Box(0.4, 0.4, 0.6, 0.6), 0.9)..hasMoved = true;
      expect(p.pick([perro]), isNull);
    });
  });

  group('zoom digital', () {
    test('centra a la persona y la deja de buen tamaño', () {
      const view = Size(400, 800);
      // Persona a la derecha, ocupando 25% del alto del video.
      final t = followTransform(const Box(0.7, 0.4, 0.8, 0.65), view, 16 / 9);
      expect(t.scale, greaterThan(1.5));
      expect(t.scale, lessThanOrEqualTo(4));
      // El video (contain) mide 400 x 225 y empieza en y = 287.5.
      final px = 0.75 * 400, py = 287.5 + 0.525 * 225;
      // Queda cerca del centro (o lo más cerca posible sin salir del cuadro).
      expect((t.tx + t.scale * px) - 200, lessThan(60));
      expect(t.tx, lessThanOrEqualTo(0));
      expect(t.tx, greaterThanOrEqualTo(400 - t.scale * 400));
      expect((t.ty + t.scale * py - 400).abs(), lessThan(1));
    });

    test('si ya se ve grande, no acerca', () {
      final t = followTransform(const Box(0.2, 0.0, 0.8, 1.0), const Size(800, 450), 16 / 9);
      expect(t.scale, 1);
      expect(t.tx, 0);
      expect(t.ty, 0);
    });
  });

  group('PTZ', () {
    test('gira hacia la persona con un pulso y espera antes de corregir', () {
      final d = _FakeDriver();
      var now = DateTime(2026, 12, 8, 12);
      final f = PtzFollower(PtzSupport(panTilt: true, zoom: true, driver: d), clock: () => now);
      // Persona a la derecha y abajo.
      f.update(_person(1, const Box(0.75, 0.6, 0.85, 0.9)));
      expect(d.calls.single, startsWith('move 0.'));
      expect(d.calls.single, contains(' -')); // inclina hacia abajo
      // Recién movida: espera a ver el resultado.
      now = now.add(const Duration(milliseconds: 300));
      f.update(_person(1, const Box(0.75, 0.6, 0.85, 0.9)));
      expect(d.calls.length, 1);
      f.dispose();
      expect(d.calls.last, 'stop');
    });

    test('centrada y chica: acerca; si se pierde, vuelve a alejar', () {
      final d = _FakeDriver();
      var now = DateTime(2026, 12, 8, 12);
      final f = PtzFollower(PtzSupport(panTilt: true, zoom: true, driver: d), clock: () => now);
      f.update(_person(1, const Box(0.47, 0.42, 0.53, 0.58)));
      expect(d.calls, ['zoom 1']);
      now = now.add(const Duration(seconds: 2));
      f.update(null);
      expect(d.calls.length, 1); // todavía no: recién se perdió
      now = now.add(const Duration(seconds: 6));
      f.update(null);
      expect(d.calls.last, 'zoom -1');
      f.dispose();
    });

    test('centrada y de buen tamaño: no hace nada', () {
      final d = _FakeDriver();
      final f = PtzFollower(PtzSupport(panTilt: true, zoom: true, driver: d));
      f.update(_person(1, const Box(0.4, 0.2, 0.6, 0.7)));
      expect(d.calls, isEmpty);
      f.dispose();
    });

    test('con posición 3D: centra en un paso, encuadra si es chica y vuelve a su lugar', () async {
      final d = _Fake3D();
      var now = DateTime(2026, 12, 8, 13);
      final f = PtzFollower(PtzSupport(panTilt: true, zoom: true, driver: d), clock: () => now);
      await Future<void>.delayed(Duration.zero); // guarda la posición inicial
      // Persona grande a la derecha: solo centrar.
      f.update(_person(1, const Box(0.70, 0.2, 0.86, 0.8)));
      expect(d.calls.single, 'centrar 0.78 0.50');
      // Recién movida: espera.
      now = now.add(const Duration(milliseconds: 500));
      f.update(_person(1, const Box(0.45, 0.2, 0.6, 0.8)));
      expect(d.calls.length, 1);
      // Persona lejos (chica): encuadra con zoom.
      now = now.add(const Duration(seconds: 3));
      f.update(_person(1, const Box(0.48, 0.45, 0.52, 0.55)));
      expect(d.calls.last, 'encuadrar');
      // Se pierde por más de 8 s: vuelve a donde estaba.
      now = now.add(const Duration(seconds: 3));
      f.update(null);
      expect(d.calls.last, 'encuadrar');
      now = now.add(const Duration(seconds: 9));
      f.update(null);
      expect(d.calls.last, 'volver casa');
      f.dispose();
    });

    test('al apagar el seguimiento vuelve a su lugar', () async {
      final d = _Fake3D();
      final f = PtzFollower(PtzSupport(panTilt: true, zoom: true, driver: d));
      await Future<void>.delayed(Duration.zero);
      f.update(_person(1, const Box(0.1, 0.2, 0.26, 0.8)));
      f.dispose();
      expect(d.calls, ['centrar 0.18 0.50', 'stop', 'volver casa']);
    });

    test('persona cortada en el borde: centra pero no hace zoom', () async {
      final d = _Fake3D();
      final f = PtzFollower(PtzSupport(panTilt: true, zoom: true, driver: d));
      await Future<void>.delayed(Duration.zero);
      f.update(_person(1, const Box(0.20, 0.82, 0.32, 1.0)));
      expect(d.calls.single, startsWith('centrar'));
      f.dispose(restore: false);
      expect(d.calls.last, 'stop');
    });

    test('rectángulo para encuadrar: persona al 45% y dentro del cuadro', () {
      final r = PtzFollower.frameFor(0.95, 0.5, 0.09);
      expect(r.$4 - r.$2, closeTo(0.2, 1e-9));
      expect(r.$3, lessThanOrEqualTo(1.0));
      expect(r.$1, closeTo(0.8, 1e-9));
    });

    test('cámara solo con zoom: no intenta girar', () {
      final d = _FakeDriver();
      final f = PtzFollower(PtzSupport(panTilt: false, zoom: true, driver: d));
      f.update(_person(1, const Box(0.85, 0.42, 0.9, 0.58)));
      expect(d.calls.where((c) => c.startsWith('move')), isEmpty);
      f.dispose();
    });
  });
}
