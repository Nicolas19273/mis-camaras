import 'dart:math';
import 'dart:typed_data';

/// Qué se detectó: personas, animales y vehículos.
/// (El orden importa: se guarda como número.)
enum DetKind { person, animal, vehicle }

/// Rectángulo normalizado (0 a 1) dentro del cuadro completo.
class Box {
  const Box(this.l, this.t, this.r, this.b);

  final double l;
  final double t;
  final double r;
  final double b;

  static const full = Box(0, 0, 1, 1);

  double get w => r - l;
  double get h => b - t;
  double get area => max(0.0, w) * max(0.0, h);
  double get cx => (l + r) / 2;
  double get cy => (t + b) / 2;

  double intersection(Box o) {
    final iw = min(r, o.r) - max(l, o.l);
    final ih = min(b, o.b) - max(t, o.t);
    return iw <= 0 || ih <= 0 ? 0 : iw * ih;
  }

  double iou(Box o) {
    final i = intersection(o);
    final u = area + o.area - i;
    return u <= 0 ? 0 : i / u;
  }

  /// Parte de la caja más chica que queda dentro de la otra.
  double containment(Box o) {
    final small = min(area, o.area);
    return small <= 0 ? 0 : intersection(o) / small;
  }

  Box lerp(Box o, double f) =>
      Box(l + (o.l - l) * f, t + (o.t - t) * f, r + (o.r - r) * f, b + (o.b - b) * f);

  /// Una caja de un recorte, pasada al cuadro completo.
  Box inside(Box crop) => Box(crop.l + l * crop.w, crop.t + t * crop.h, crop.l + r * crop.w, crop.t + b * crop.h);

  List<double> toList() => [for (final v in [l, t, r, b]) (v * 1000).round() / 1000];

  static Box fromList(List<dynamic> v) =>
      Box((v[0] as num).toDouble(), (v[1] as num).toDouble(), (v[2] as num).toDouble(), (v[3] as num).toDouble());

  @override
  String toString() => 'Box(${toList().join(', ')})';
}

class Detection {
  const Detection({required this.kind, required this.label, required this.score, required this.box, this.moved});

  final DetKind kind;

  /// Nombre en español ("Persona", "Animal" o "Vehículo").
  final String label;
  final double score;
  final Box box;

  /// Si cambió algo dentro de la caja entre dos cuadros del movimiento
  /// (null = no se sabe, había un solo cuadro).
  final bool? moved;

  Detection withMoved(bool? m) => Detection(kind: kind, label: label, score: score, box: box, moved: m);

  Map<String, Object> toJson() => {
        'k': kind.index,
        'l': label,
        's': (score * 100).round() / 100,
        'b': box.toList(),
        if (moved != null) 'm': moved!,
      };

  static Detection fromJson(Map<String, dynamic> j) => Detection(
        kind: DetKind.values[(j['k'] as num).toInt()],
        label: j['l'] as String,
        score: (j['s'] as num).toDouble(),
        box: Box.fromList(j['b'] as List<dynamic>),
        moved: j['m'] as bool?,
      );
}

// --- Etiquetas ------------------------------------------------------------------------

/// COCO (90 clases con huecos "???"), como lo entregan los modelos EfficientDet-Lite.
/// Solo se usa si el modelo no trae su propia lista.
const cocoLabels = [
  'person', 'bicycle', 'car', 'motorcycle', 'airplane', 'bus', 'train', 'truck', 'boat', 'traffic light', //
  'fire hydrant', '???', 'stop sign', 'parking meter', 'bench', 'bird', 'cat', 'dog', 'horse', 'sheep', //
  'cow', 'elephant', 'bear', 'zebra', 'giraffe',
];

/// Animales que se consideran, con la seguridad mínima de cada uno.
/// No se dice la especie: en cámaras de seguridad el modelo confunde mucho
/// (un perro sale como gato, vaca u oso), así que todos se muestran como
/// "Animal". Los exóticos (jirafa, cebra, elefante) se descartan: en la
/// práctica son plantas, sombras o reflejos.
const _animals = {
  'dog': 0.50,
  'cat': 0.50,
  'bird': 0.62,
  'horse': 0.55,
  'sheep': 0.58,
  'cow': 0.55,
  // Los perros oscuros suelen salir como "oso".
  'bear': 0.60,
};

/// Vehículos (todos se muestran como "Vehículo").
const _vehicles = {
  'car': 0.50,
  'motorcycle': 0.50,
  'bus': 0.55,
  'truck': 0.55,
  'bicycle': 0.55,
};

DetKind? kindOfLabel(String coco) {
  final c = coco.trim().toLowerCase();
  if (c == 'person') return DetKind.person;
  if (_animals.containsKey(c)) return DetKind.animal;
  if (_vehicles.containsKey(c)) return DetKind.vehicle;
  return null;
}

String spanishLabel(String coco) {
  final c = coco.trim().toLowerCase();
  if (c == 'person') return 'Persona';
  if (_animals.containsKey(c)) return 'Animal';
  if (_vehicles.containsKey(c)) return 'Vehículo';
  return coco;
}

/// "1 persona", "3 animales", "2 vehículos"...
String countLabel(String label, int n) {
  if (label == 'Persona') return n == 1 ? '1 persona' : '$n personas';
  if (label == 'Animal') return n == 1 ? '1 animal' : '$n animales';
  if (label == 'Vehículo') return n == 1 ? '1 vehículo' : '$n vehículos';
  return '$n ${label.toLowerCase()}';
}

/// Seguridad mínima según lo que el modelo dijo que era. De noche (imagen
/// en blanco y negro, con infrarrojo) se pide más: ahí se equivoca más.
double minScoreFor(String coco, {bool night = false}) {
  final c = coco.trim().toLowerCase();
  // Medido con las cámaras de Nicolás: una persona real caminando dio 68–95%;
  // los falsos (arbusto, poste) nunca pasaron de 56%.
  if (c == 'person') return night ? 0.62 : 0.55;
  final v = _animals[c] ?? _vehicles[c];
  if (v == null) return 1.1;
  return night ? v + 0.06 : v;
}

// --- Lo que se vio en un movimiento ---------------------------------------------------

class Finding {
  const Finding({required this.items, this.aspect = 16 / 9});

  /// Personas, animales y vehículos del cuadro elegido (puede estar vacía).
  final List<Detection> items;

  /// Ancho / alto del cuadro, para dibujar las cajas encima.
  final double aspect;

  static const empty = Finding(items: []);

  int get persons => items.where((d) => d.kind == DetKind.person).length;
  int get animals => items.where((d) => d.kind == DetKind.animal).length;
  int get vehicles => items.where((d) => d.kind == DetKind.vehicle).length;
  bool get hasPerson => persons > 0;
  bool get hasAnimal => animals > 0;
  bool get hasVehicle => vehicles > 0;

  /// Lo más importante que se vio (persona > animal > vehículo).
  DetKind? get primary => hasPerson
      ? DetKind.person
      : hasAnimal
          ? DetKind.animal
          : hasVehicle
              ? DetKind.vehicle
              : null;

  Finding keep(bool Function(int i, Detection d) test) =>
      Finding(items: [for (var i = 0; i < items.length; i++) if (test(i, items[i])) items[i]], aspect: aspect);
  bool get any => items.isNotEmpty;
  double get weight => items.fold(0.0, (a, d) => a + d.score);

  /// "2 personas · 1 animal".
  String describe() {
    final counts = <String, int>{};
    for (final d in items) {
      counts[d.label] = (counts[d.label] ?? 0) + 1;
    }
    final keys = counts.keys.toList()..sort(compareLabels);
    return [for (final k in keys) countLabel(k, counts[k]!)].join(' · ');
  }

  Map<String, Object> toJson() => {'a': (aspect * 1000).round() / 1000, 'd': [for (final d in items) d.toJson()]};

  static Finding fromJson(Map<String, dynamic> j) => Finding(
        aspect: (j['a'] as num?)?.toDouble() ?? 16 / 9,
        items: [for (final d in (j['d'] as List<dynamic>? ?? const [])) Detection.fromJson(d as Map<String, dynamic>)],
      );
}

/// Orden para mostrar: personas, animales, vehículos.
int compareLabels(String a, String b) {
  const order = ['Persona', 'Animal', 'Vehículo'];
  final ia = order.indexOf(a), ib = order.indexOf(b);
  return (ia < 0 ? 9 : ia).compareTo(ib < 0 ? 9 : ib);
}

// --- Descartar lo que está quieto -----------------------------------------------------

/// Si algo cambió dentro de [box] entre dos imágenes en gris del mismo tamaño
/// (una pasada de la otra unos segundos después). Compara con el cambio en
/// todo el cuadro para no confundirse con el ruido del infrarrojo.
bool? boxMoved(Uint8List a, Uint8List b, int w, int h, Box box) {
  if (a.length != w * h || b.length != w * h) return null;
  final x0 = (box.l * w).floor().clamp(0, w - 1), x1 = (box.r * w).ceil().clamp(1, w);
  final y0 = (box.t * h).floor().clamp(0, h - 1), y1 = (box.b * h).ceil().clamp(1, h);
  var inBox = 0, changedIn = 0, changedAll = 0;
  for (var i = 0; i < a.length; i++) {
    if ((a[i] - b[i]).abs() > 25) changedAll++;
  }
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      inBox++;
      final i = y * w + x;
      if ((a[i] - b[i]).abs() > 25) changedIn++;
    }
  }
  if (inBox < 20) return null;
  final fIn = changedIn / inBox;
  final fAll = changedAll / a.length;
  return fIn >= 0.04 && fIn >= 2 * fAll;
}

/// Si lo detectado se movió de verdad entre dos cuadros del movimiento.
/// Una planta o un poste que el viento mueve cambia pixeles pero sigue en el
/// mismo lugar: si en el otro cuadro aparece casi la misma caja, está quieto.
bool? movedBetween(Detection d, Finding other, bool? pixelsChanged) {
  final sameSpot = other.items.any((x) => x.kind == d.kind && x.box.iou(d.box) >= 0.8);
  if (sameSpot) return false;
  return pixelsChanged;
}

/// Lo que se muestra de un movimiento: se esconde lo que no se movió entre
/// los dos cuadros (ropa colgada, bolsos, plantas, autos estacionados) y lo
/// que aparece casi en el mismo lugar en varios movimientos de la misma
/// cámara (salvo algo muy seguro que además se movió).
Finding visibleFinding(Finding f, Iterable<Finding> sameCamera, {int repeats = 2}) {
  final others = sameCamera.toList();
  return f.keep((i, d) {
    if (d.moved == false && d.score < 0.85) return false;
    var seen = 0;
    for (final o in others) {
      if (o.items.any((x) => x.kind == d.kind && x.box.iou(d.box) >= 0.6)) {
        if (++seen >= repeats) return d.moved == true && d.score >= 0.8;
      }
    }
    return true;
  });
}

/// Lugares de la historia de una cámara donde se repite algo que no es una
/// persona de verdad (para no marcarlos al ver en vivo o la grabación).
List<Detection> staticSpots(Iterable<Finding> history, {int repeats = 3}) {
  final all = [
    for (final f in history) ...f.items.where((d) => d.moved != true || d.score < 0.8),
  ];
  final spots = <Detection>[];
  for (final d in all) {
    if (spots.any((s) => s.kind == d.kind && s.box.iou(d.box) >= 0.6)) continue;
    final n = all.where((x) => x.kind == d.kind && x.box.iou(d.box) >= 0.6).length;
    if (n >= repeats) spots.add(d);
  }
  return spots;
}

/// Imagen de noche (infrarrojo): casi sin color.
bool isGrayFrame(Uint8List px, int width, int height, int stride) {
  var colorful = 0, total = 0;
  final stepY = max(1, height ~/ 40), stepX = max(1, width ~/ 50);
  for (var y = 0; y < height; y += stepY) {
    for (var x = 0; x < width; x += stepX) {
      final i = y * stride + x * 4;
      if (i + 2 >= px.length) continue;
      final a = px[i], b = px[i + 1], c = px[i + 2];
      if (max(a, max(b, c)) - min(a, min(b, c)) > 14) colorful++;
      total++;
    }
  }
  return total > 0 && colorful / total < 0.03;
}

/// De varios cuadros del mismo movimiento, el que muestra más.
int bestFrame(List<Finding> frames) {
  var best = 0;
  for (var i = 1; i < frames.length; i++) {
    if (frames[i].weight > frames[best].weight + 0.05) best = i;
  }
  return best;
}

// --- Recortes y preparación de la imagen ----------------------------------------------

/// Zonas a revisar: el cuadro entero y, si es ancho, cada mitad (con un poco de
/// traslape) para no perder personas chicas o lejanas.
List<Box> cropsFor(int width, int height, {bool fast = false}) {
  final crops = <Box>[Box.full];
  if (fast) return crops;
  if (width >= height * 1.3) {
    crops.add(const Box(0, 0, 0.56, 1));
    crops.add(const Box(0.44, 0, 1, 1));
  } else if (height >= width * 1.3) {
    crops.add(const Box(0, 0, 1, 0.56));
    crops.add(const Box(0, 0.44, 1, 1));
  }
  return crops;
}

/// Recorta [crop] de una imagen de 4 bytes por pixel y la achica a [outW]×[outH]
/// en RGB (promediando 4 muestras por pixel).
Uint8List cropToRgb(Uint8List px, int width, int height, int stride, Box crop, int outW, int outH, {bool bgra = false}) {
  final out = Uint8List(outW * outH * 3);
  final x0 = crop.l * width;
  final y0 = crop.t * height;
  final sx = crop.w * width / outW;
  final sy = crop.h * height / outH;
  final ri = bgra ? 2 : 0;
  final bi = bgra ? 0 : 2;
  var o = 0;
  for (var y = 0; y < outH; y++) {
    final ya = min(height - 1, (y0 + (y + 0.25) * sy).floor());
    final yb = min(height - 1, (y0 + (y + 0.75) * sy).floor());
    final rowA = ya * stride;
    final rowB = yb * stride;
    for (var x = 0; x < outW; x++) {
      final xa = min(width - 1, (x0 + (x + 0.25) * sx).floor()) * 4;
      final xb = min(width - 1, (x0 + (x + 0.75) * sx).floor()) * 4;
      final p1 = rowA + xa, p2 = rowA + xb, p3 = rowB + xa, p4 = rowB + xb;
      out[o++] = (px[p1 + ri] + px[p2 + ri] + px[p3 + ri] + px[p4 + ri]) >> 2;
      out[o++] = (px[p1 + 1] + px[p2 + 1] + px[p3 + 1] + px[p4 + 1]) >> 2;
      out[o++] = (px[p1 + bi] + px[p2 + bi] + px[p3 + bi] + px[p4 + bi]) >> 2;
    }
  }
  return out;
}

/// Para modelos con entrada en decimales: de 0..255 a -1..1.
Float32List rgbToFloat(Uint8List rgb) {
  final f = Float32List(rgb.length);
  for (var i = 0; i < rgb.length; i++) {
    f[i] = (rgb[i] - 127.5) / 127.5;
  }
  return f;
}

// --- Salida del modelo ----------------------------------------------------------------

/// Cuál salida es cuál (cajas, clases, puntajes, cantidad), según nombre y forma.
({int boxes, int classes, int scores, int count}) mapOutputs(List<List<int>> shapes, List<String> names, {List<List<double>>? firstValues}) {
  int? boxes, count;
  final pairs = <int>[];
  for (var i = 0; i < shapes.length; i++) {
    final s = shapes[i];
    if (s.isNotEmpty && s.last == 4 && s.length >= 2) {
      boxes = i;
    } else if (s.length == 1 || (s.length == 2 && s[1] == 1)) {
      count = i;
    } else {
      pairs.add(i);
    }
  }
  var classes = pairs.isNotEmpty ? pairs.first : 1;
  var scores = pairs.length > 1 ? pairs[1] : 2;
  if (pairs.length == 2) {
    final a = names[pairs[0]].toLowerCase();
    final b = names[pairs[1]].toLowerCase();
    if (a.contains('score') || b.contains('class') || b.contains('categor')) {
      scores = pairs[0];
      classes = pairs[1];
    } else if (!(a.contains('class') || a.contains('categor') || b.contains('score')) && firstValues != null) {
      // Sin nombres útiles: las clases son números enteros, los puntajes van de 0 a 1.
      bool looksLikeClasses(List<double> v) =>
          v.any((x) => x > 1.0001) || !v.any((x) => x > 0 && x < 1 && x != x.roundToDouble());
      if (!looksLikeClasses(firstValues[pairs[0]]) && looksLikeClasses(firstValues[pairs[1]])) {
        scores = pairs[0];
        classes = pairs[1];
      }
    }
  }
  return (boxes: boxes ?? 0, classes: classes, scores: scores, count: count ?? 3);
}

/// Detecciones de un recorte, ya en coordenadas del cuadro completo.
/// [boxes] viene como (ymin, xmin, ymax, xmax) normalizado.
List<Detection> decodeDetections({
  required List<List<double>> boxes,
  required List<double> classes,
  required List<double> scores,
  required int count,
  required List<String> labels,
  Box crop = Box.full,
  bool night = false,
}) {
  final out = <Detection>[];
  final n = min(count, min(boxes.length, min(classes.length, scores.length)));
  for (var i = 0; i < n; i++) {
    final c = classes[i].round();
    if (c < 0 || c >= labels.length) continue;
    final kind = kindOfLabel(labels[c]);
    if (kind == null) continue;
    final label = spanishLabel(labels[c]);
    if (scores[i] < minScoreFor(labels[c], night: night)) continue;
    final bx = boxes[i];
    final local = Box(
      bx[1].clamp(0.0, 1.0),
      bx[0].clamp(0.0, 1.0),
      bx[3].clamp(0.0, 1.0),
      bx[2].clamp(0.0, 1.0),
    );
    final box = local.inside(crop);
    if (box.area < 0.0004 || box.area > 0.92) continue;
    out.add(Detection(kind: kind, label: label, score: scores[i], box: box));
  }
  return out;
}

/// Junta las detecciones repetidas (de recortes que se traslapan). Una
/// "persona" casi entera dentro de un vehículo es el conductor o un error:
/// cuenta como el vehículo.
List<Detection> suppress(List<Detection> all, {double iou = 0.45, double contained = 0.75}) {
  final sorted = [...all]..sort((a, b) => b.score.compareTo(a.score));
  final kept = <Detection>[];
  for (final d in sorted) {
    final dup = kept.any((k) => k.kind == d.kind && (k.box.iou(d.box) > iou || k.box.containment(d.box) > contained));
    if (!dup) kept.add(d);
  }
  bool insideVehicle(Detection p) => kept.any((v) =>
      v.kind == DetKind.vehicle && p.box.area <= v.box.area && v.box.intersection(p.box) >= 0.8 * p.box.area);
  return [for (final d in kept) if (d.kind != DetKind.person || !insideVehicle(d)) d];
}

// --- Seguimiento (en la reproducción) --------------------------------------------------

class TrackedBox {
  TrackedBox(this.id, this.kind, this.label, this.box, this.score) : origin = box;

  final int id;
  final Box origin;

  /// Ya se movió desde que apareció (lo quieto no se marca).
  bool hasMoved = false;
  final DetKind kind;
  String label;
  Box box;
  double score;
  int missed = 0;
  int seen = 1;
}

/// Une las detecciones de un cuadro con las del anterior para que cada persona
/// o animal conserve su caja mientras se mueve.
class SimpleTracker {
  final _tracks = <TrackedBox>[];
  var _next = 1;

  List<TrackedBox> get visible => _tracks.where((t) => t.missed <= 1).toList();

  void clear() => _tracks.clear();

  List<TrackedBox> update(List<Detection> dets) {
    final free = [...dets];
    final pairs = <(TrackedBox, Detection, double)>[];
    for (final t in _tracks) {
      for (final d in free) {
        if (d.kind != t.kind) continue;
        final v = t.box.iou(d.box);
        // También si el centro se movió poco (caja chica que avanza rápido).
        final near = (t.box.cx - d.box.cx).abs() < max(t.box.w, d.box.w) && (t.box.cy - d.box.cy).abs() < max(t.box.h, d.box.h);
        if (v > 0.15 || near) pairs.add((t, d, v + (near ? 0.1 : 0)));
      }
    }
    pairs.sort((a, b) => b.$3.compareTo(a.$3));
    final usedT = <TrackedBox>{};
    final usedD = <Detection>{};
    for (final (t, d, _) in pairs) {
      if (usedT.contains(t) || usedD.contains(d)) continue;
      usedT.add(t);
      usedD.add(d);
      t
        ..box = d.box
        ..score = d.score
        ..label = d.label
        ..missed = 0
        ..seen += 1;
      if ((d.box.cx - t.origin.cx).abs() > 0.03 ||
          (d.box.cy - t.origin.cy).abs() > 0.03 ||
          (d.box.h / max(0.001, t.origin.h) - 1).abs() > 0.2) {
        t.hasMoved = true;
      }
    }
    for (final t in _tracks) {
      if (!usedT.contains(t)) t.missed++;
    }
    _tracks.removeWhere((t) => t.missed > 2);
    for (final d in free) {
      if (!usedD.contains(d)) _tracks.add(TrackedBox(_next++, d.kind, d.label, d.box, d.score));
    }
    return visible;
  }
}

/// Clave de evento → hora de inicio (para limpiar lo viejo).
DateTime? eventTimeOfKey(String key) {
  final i = key.lastIndexOf('#');
  if (i < 0) return null;
  final ms = int.tryParse(key.substring(i + 1));
  return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
}
