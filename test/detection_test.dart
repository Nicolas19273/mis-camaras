import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/features/detection.dart';

void main() {
  group('etiquetas', () {
    test('personas y animales sí, el resto no', () {
      expect(kindOfLabel('person'), DetKind.person);
      expect(kindOfLabel('dog'), DetKind.animal);
      expect(kindOfLabel(' Cat '), DetKind.animal);
      expect(kindOfLabel('car'), DetKind.vehicle);
      expect(kindOfLabel('truck'), DetKind.vehicle);
      expect(spanishLabel('motorcycle'), 'Vehículo');
      expect(countLabel('Vehículo', 2), '2 vehículos');
      expect(kindOfLabel('airplane'), isNull);
      expect(kindOfLabel('???'), isNull);
      // Los exóticos se descartan (en la práctica son plantas o sombras).
      expect(kindOfLabel('giraffe'), isNull);
      expect(kindOfLabel('zebra'), isNull);
      expect(kindOfLabel('elephant'), isNull);
      // Sin especie: el modelo confunde perro con gato, vaca u oso.
      expect(spanishLabel('dog'), 'Animal');
      expect(spanishLabel('cow'), 'Animal');
      expect(spanishLabel('bear'), 'Animal');
      expect(countLabel('Persona', 1), '1 persona');
      expect(countLabel('Animal', 1), '1 animal');
      expect(countLabel('Animal', 3), '3 animales');
      expect(minScoreFor('bird'), greaterThan(minScoreFor('dog')));
      expect(minScoreFor('giraffe'), greaterThan(1));
      // De noche se pide más.
      expect(minScoreFor('person', night: true), greaterThan(minScoreFor('person')));
      // Lista COCO de respaldo: índices como los del modelo.
      expect(cocoLabels[0], 'person');
      expect(cocoLabels[16], 'cat');
      expect(cocoLabels[17], 'dog');
    });
  });

  group('salida del modelo', () {
    test('identifica cajas, clases, puntajes y cantidad por forma y nombre', () {
      final m = mapOutputs(
        [
          [1, 25, 4],
          [1, 25],
          [1, 25],
          [1],
        ],
        ['StatefulPartitionedCall:3', 'StatefulPartitionedCall:2', 'StatefulPartitionedCall:1', 'StatefulPartitionedCall:0'],
        firstValues: [
          [],
          [0, 17, 0, 15],
          [0.91, 0.66, 0.2, 0.1],
          [4],
        ],
      );
      expect(m.boxes, 0);
      expect(m.classes, 1);
      expect(m.scores, 2);
      expect(m.count, 3);
    });

    test('si el orden viene al revés, lo detecta por los valores', () {
      final m = mapOutputs(
        [
          [1, 10],
          [1, 10, 4],
          [1],
          [1, 10],
        ],
        ['a', 'b', 'c', 'd'],
        firstValues: [
          [0.8, 0.55, 0.1],
          [],
          [3],
          [0, 17, 2],
        ],
      );
      expect(m.boxes, 1);
      expect(m.count, 2);
      expect(m.scores, 0);
      expect(m.classes, 3);
    });

    test('por nombre', () {
      final m = mapOutputs(
        [
          [1, 25],
          [1, 25, 4],
          [1, 25],
          [1],
        ],
        ['detection_scores', 'detection_boxes', 'detection_classes', 'num_detections'],
      );
      expect(m.scores, 0);
      expect(m.classes, 2);
    });

    test('decodifica y pasa las cajas del recorte al cuadro completo', () {
      final dets = decodeDetections(
        boxes: [
          [0.1, 0.2, 0.9, 0.6], // persona
          [0.5, 0.5, 0.7, 0.7], // auto
          [0.2, 0.1, 0.6, 0.5], // perro con poca seguridad (se ignora)
          [0.0, 0.0, 0.5, 0.5], // perro
        ],
        classes: [0, 2, 17, 17],
        scores: [0.9, 0.95, 0.3, 0.8],
        count: 4,
        labels: cocoLabels,
        crop: const Box(0.5, 0, 1, 1),
      );
      expect(dets.length, 3);
      expect(dets[0].kind, DetKind.person);
      expect(dets[1].label, 'Vehículo');
      expect(dets[0].label, 'Persona');
      // x: 0.5 + 0.2*0.5 = 0.6 ; 0.5 + 0.6*0.5 = 0.8
      expect(dets[0].box.l, closeTo(0.6, 1e-9));
      expect(dets[0].box.r, closeTo(0.8, 1e-9));
      expect(dets[0].box.t, closeTo(0.1, 1e-9));
      expect(dets[2].label, 'Animal');
    });

    test('junta repetidos de recortes que se traslapan', () {
      final a = Detection(kind: DetKind.person, label: 'Persona', score: 0.9, box: const Box(0.40, 0.2, 0.50, 0.6));
      final b = Detection(kind: DetKind.person, label: 'Persona', score: 0.7, box: const Box(0.41, 0.21, 0.50, 0.58));
      final c = Detection(kind: DetKind.animal, label: 'Animal', score: 0.8, box: const Box(0.40, 0.2, 0.50, 0.6));
      final d = Detection(kind: DetKind.person, label: 'Persona', score: 0.6, box: const Box(0.7, 0.2, 0.8, 0.6));
      final kept = suppress([b, a, c, d]);
      expect(kept.length, 3);
      expect(kept.first.score, 0.9);
    });
  });

  test('una persona dentro de un auto cuenta como el auto', () {
    final auto = Detection(kind: DetKind.vehicle, label: 'Vehículo', score: 0.5, box: const Box(0.313, 0.34, 0.387, 0.412));
    final dentro = Detection(kind: DetKind.person, label: 'Persona', score: 0.5, box: const Box(0.331, 0.345, 0.367, 0.408));
    final alLado = Detection(kind: DetKind.person, label: 'Persona', score: 0.6, box: const Box(0.40, 0.30, 0.43, 0.42));
    final kept = suppress([auto, dentro, alLado]);
    expect(kept.where((d) => d.kind == DetKind.person).length, 1);
    expect(kept.any((d) => d.kind == DetKind.vehicle), isTrue);
  });

  group('recortes', () {
    test('cuadro ancho: entero + dos mitades', () {
      expect(cropsFor(1920, 1080).length, 3);
      expect(cropsFor(1000, 1000).length, 1);
      expect(cropsFor(720, 1280).length, 3);
    });

    test('achica a RGB promediando, también desde BGRA con relleno', () {
      // Imagen 4x2: mitad izquierda roja, mitad derecha azul (RGBA).
      final px = Uint8List(4 * 2 * 4);
      for (var y = 0; y < 2; y++) {
        for (var x = 0; x < 4; x++) {
          final i = (y * 4 + x) * 4;
          if (x < 2) {
            px[i] = 255;
          } else {
            px[i + 2] = 255;
          }
          px[i + 3] = 255;
        }
      }
      final rgb = cropToRgb(px, 4, 2, 16, Box.full, 2, 1);
      expect(rgb.sublist(0, 3), [255, 0, 0]);
      expect(rgb.sublist(3, 6), [0, 0, 255]);

      // Mismo cuadro en BGRA y con 8 bytes extra por fila.
      final stride = 4 * 4 + 8;
      final bg = Uint8List(stride * 2);
      for (var y = 0; y < 2; y++) {
        for (var x = 0; x < 4; x++) {
          final i = y * stride + x * 4;
          if (x < 2) {
            bg[i + 2] = 255; // R en BGRA
          } else {
            bg[i] = 255; // B
          }
        }
      }
      final rgb2 = cropToRgb(bg, 4, 2, stride, Box.full, 2, 1, bgra: true);
      expect(rgb2, rgb);
    });
  });

  group('lo que se vio', () {
    test('describe, cuenta y se guarda', () {
      final f = Finding(items: [
        Detection(kind: DetKind.animal, label: 'Animal', score: 0.8, box: const Box(0, 0, 0.2, 0.2)),
        Detection(kind: DetKind.person, label: 'Persona', score: 0.9, box: const Box(0.5, 0.5, 0.6, 0.9)),
        Detection(kind: DetKind.person, label: 'Persona', score: 0.7, box: const Box(0.1, 0.5, 0.2, 0.9)),
      ], aspect: 4 / 3);
      expect(f.persons, 2);
      expect(f.animals, 1);
      expect(f.describe(), '2 personas · 1 animal');
      final back = Finding.fromJson(f.toJson());
      expect(back.persons, 2);
      expect(back.aspect, closeTo(4 / 3, 0.001));
      expect(back.items.first.box.r, closeTo(0.2, 0.001));
    });

    test('elige el cuadro que muestra más', () {
      final vacio = Finding.empty;
      final uno = Finding(items: [Detection(kind: DetKind.person, label: 'Persona', score: 0.8, box: const Box(0, 0, 0.1, 0.3))]);
      expect(bestFrame([vacio, uno]), 1);
      expect(bestFrame([uno, vacio]), 0);
      expect(bestFrame([vacio, vacio]), 0);
    });

    test('hora del movimiento desde su clave', () {
      final t = DateTime(2026, 12, 8, 10, 30);
      expect(eventTimeOfKey('evt:abc#2#${t.millisecondsSinceEpoch}'), t);
      expect(eventTimeOfKey('sin-hora'), isNull);
    });
  });

  group('lo quieto no cuenta', () {
    Detection p(Box b, {bool? moved, double score = 0.68}) =>
        Detection(kind: DetKind.person, label: 'Persona', score: score, box: b, moved: moved);
    const ropa = Box(0.0, 0.1, 0.2, 0.9);

    test('se ve si algo cambió dentro de la caja', () {
      const w = 40, h = 20;
      final a = Uint8List(w * h)..fillRange(0, w * h, 80);
      final b = Uint8List.fromList(a);
      // Alguien se movió en la mitad derecha.
      for (var y = 5; y < 15; y++) {
        for (var x = 25; x < 35; x++) {
          b[y * w + x] = 200;
        }
      }
      expect(boxMoved(a, b, w, h, const Box(0.6, 0.2, 0.9, 0.8)), isTrue);
      expect(boxMoved(a, b, w, h, const Box(0.0, 0.2, 0.3, 0.8)), isFalse);
      // Todo el cuadro cambió (se prendió el infrarrojo): no cuenta como movimiento.
      final c = Uint8List(w * h)..fillRange(0, w * h, 200);
      expect(boxMoved(a, c, w, h, const Box(0.0, 0.2, 0.3, 0.8)), isFalse);
      expect(boxMoved(a, Uint8List(3), w, h, ropa), isNull);
    });

    test('se esconde lo que no se movió entre los dos cuadros', () {
      final f = Finding(items: [p(ropa, moved: false), p(const Box(0.5, 0.2, 0.6, 0.8), moved: true)]);
      final v = visibleFinding(f, const []);
      expect(v.persons, 1);
      expect(v.items.single.moved, isTrue);
      // Muy seguro: se muestra aunque no se haya movido.
      expect(visibleFinding(Finding(items: [p(ropa, moved: false, score: 0.9)]), const []).persons, 1);
    });

    test('se esconde lo que se repite quieto en la misma cámara', () {
      final f = Finding(items: [p(ropa)]);
      final otros = [
        Finding(items: [p(const Box(0.01, 0.1, 0.2, 0.88))]),
        Finding(items: [p(const Box(0.0, 0.12, 0.21, 0.9))]),
      ];
      expect(visibleFinding(f, otros).any, isFalse);
      // Si solo se vio una vez antes, todavía se muestra.
      expect(visibleFinding(f, otros.take(1)).any, isTrue);
      // Repetido en el mismo lugar: aunque cambien pixeles (planta con viento) se esconde...
      expect(visibleFinding(Finding(items: [p(ropa, moved: true)]), otros).any, isFalse);
      // ...salvo que sea muy seguro y se haya movido.
      expect(visibleFinding(Finding(items: [p(ropa, moved: true, score: 0.9)]), otros).any, isTrue);
      expect(staticSpots([f, ...otros]).length, 1);
      expect(staticSpots([f, otros.first]), isEmpty);
    });

    test('planta que se mece: misma caja en los dos cuadros = quieta', () {
      final planta = p(const Box(0.43, 0.32, 0.46, 0.43));
      final otroCuadro = Finding(items: [p(const Box(0.431, 0.322, 0.459, 0.43))]);
      // Cambiaron pixeles (viento), pero está en el mismo lugar.
      expect(movedBetween(planta, otroCuadro, true), isFalse);
      // Una persona que camina aparece en otro lado en el segundo cuadro.
      final camina = Finding(items: [p(const Box(0.50, 0.32, 0.53, 0.43))]);
      expect(movedBetween(planta, camina, true), isTrue);
      expect(movedBetween(planta, Finding.empty, null), isNull);
    });

    test('foto de noche (sin color)', () {
      final gris = Uint8List(10 * 10 * 4);
      for (var i = 0; i < gris.length; i += 4) {
        gris[i] = gris[i + 1] = gris[i + 2] = (i ~/ 4) % 255;
      }
      expect(isGrayFrame(gris, 10, 10, 40), isTrue);
      final color = Uint8List.fromList(gris);
      for (var i = 0; i < color.length; i += 4) {
        color[i] = 200;
        color[i + 2] = 20;
      }
      expect(isGrayFrame(color, 10, 10, 40), isFalse);
    });

    test('se guarda si se movió', () {
      final d = p(ropa, moved: false);
      final back = Detection.fromJson(d.toJson());
      expect(back.moved, isFalse);
      expect(Detection.fromJson(p(ropa).toJson()).moved, isNull);
    });

    test('orden y descripción con vehículos', () {
      final f = Finding(items: [
        Detection(kind: DetKind.vehicle, label: 'Vehículo', score: 0.7, box: const Box(0, 0, 0.3, 0.2)),
        p(ropa),
        Detection(kind: DetKind.animal, label: 'Animal', score: 0.7, box: const Box(0.5, 0.5, 0.6, 0.6)),
      ]);
      expect(f.describe(), '1 persona · 1 animal · 1 vehículo');
      expect(f.primary, DetKind.person);
      expect(Finding(items: [f.items.first]).primary, DetKind.vehicle);
      expect(Finding.empty.primary, isNull);
    });
  });

  group('seguimiento', () {
    test('lo quieto no cuenta como movido', () {
      final tr = SimpleTracker();
      Detection q(double j) => Detection(kind: DetKind.person, label: 'Persona', score: 0.7, box: Box(0.1 + j, 0.2, 0.2 + j, 0.9));
      tr.update([q(0)]);
      tr.update([q(0.005)]);
      final t = tr.update([q(-0.004)]);
      expect(t.single.hasMoved, isFalse);
    });

    test('la misma persona conserva su número mientras se mueve', () {
      final tr = SimpleTracker();
      Detection p(double x) => Detection(kind: DetKind.person, label: 'Persona', score: 0.8, box: Box(x, 0.3, x + 0.1, 0.8));
      final a = tr.update([p(0.10)]);
      final id = a.single.id;
      final b = tr.update([p(0.14)]);
      expect(b.single.id, id);
      expect(b.single.box.l, closeTo(0.14, 1e-9));
      expect(b.single.hasMoved, isTrue);
      // Un cuadro sin verla: sigue un momento y luego desaparece.
      expect(tr.update([]).length, 1);
      tr.update([]);
      expect(tr.update([]), isEmpty);
    });

    test('dos personas no se confunden', () {
      final tr = SimpleTracker();
      Detection p(double x) => Detection(kind: DetKind.person, label: 'Persona', score: 0.8, box: Box(x, 0.3, x + 0.08, 0.8));
      final first = tr.update([p(0.1), p(0.7)]);
      final ids = {for (final t in first) t.box.l: t.id};
      final next = tr.update([p(0.72), p(0.12)]);
      for (final t in next) {
        expect(t.id, t.box.l < 0.5 ? ids[0.1] : ids[0.7]);
      }
    });
  });
}
