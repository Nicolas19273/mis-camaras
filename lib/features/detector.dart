import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import 'detection.dart';

/// Datos del modelo que necesita el proceso de fondo.
class _ModelInfo {
  const _ModelInfo({
    required this.address,
    required this.inW,
    required this.inH,
    required this.floatInput,
    required this.outShapes,
    required this.outNames,
    required this.labels,
  });

  final int address;
  final int inW;
  final int inH;
  final bool floatInput;
  final List<List<int>> outShapes;
  final List<String> outNames;
  final List<String> labels;
}

class _Job {
  const _Job(this.info, this.pixels, this.width, this.height, this.stride, this.bgra, this.fast);

  final _ModelInfo info;
  final Uint8List pixels;
  final int width;
  final int height;
  final int stride;
  final bool bgra;

  /// Solo el cuadro entero (para seguir en vivo, más rápido).
  final bool fast;
}

Object _zeros(List<int> shape) =>
    shape.length <= 1 ? List<num>.filled(shape.isEmpty ? 1 : shape[0], 0) : List<Object>.generate(shape[0], (_) => _zeros(shape.sublist(1)));

List<double> _flat(Object o) {
  if (o is List<double>) return o;
  if (o is List) return [for (final e in o) ..._flat(e as Object)];
  return [(o as num).toDouble()];
}

List<List<double>> _rows4(Object o) {
  final f = _flat(o);
  return [for (var i = 0; i + 3 < f.length; i += 4) f.sublist(i, i + 4)];
}

/// Corre el modelo en cada recorte (en un proceso aparte, sin trabar la pantalla).
List<Detection> _infer(_Job j) {
  final interp = Interpreter.fromAddress(j.info.address, allocated: true);
  final night = isGrayFrame(j.pixels, j.width, j.height, j.stride);
  final all = <Detection>[];
  for (final crop in cropsFor(j.width, j.height, fast: j.fast)) {
    final rgb = cropToRgb(j.pixels, j.width, j.height, j.stride, crop, j.info.inW, j.info.inH, bgra: j.bgra);
    final Object input = j.info.floatInput ? rgbToFloat(rgb).buffer.asUint8List() : rgb;
    final outputs = <int, Object>{for (var i = 0; i < j.info.outShapes.length; i++) i: _zeros(j.info.outShapes[i])};
    interp.runForMultipleInputs([input], outputs);
    final flat = [for (var i = 0; i < outputs.length; i++) _flat(outputs[i]!)];
    final m = mapOutputs(j.info.outShapes, j.info.outNames, firstValues: flat);
    final boxes = _rows4(outputs[m.boxes]!);
    final count = flat[m.count].isEmpty ? boxes.length : flat[m.count].first.round();
    all.addAll(decodeDetections(
      boxes: boxes,
      classes: flat[m.classes],
      scores: flat[m.scores],
      count: count,
      labels: j.info.labels,
      crop: crop,
      night: night,
    ));
  }
  return suppress(all);
}

/// Función aparte para que el proceso de fondo reciba solo el trabajo (y no
/// otros objetos del alrededor, que no se pueden enviar).
Future<List<Detection>> _runJob(_Job job) => Isolate.run(() => _infer(job));

/// Detector de personas y animales que corre en el teléfono (sin internet).
class Detector {
  Detector._();

  static final instance = Detector._();

  static const modelAsset = 'assets/models/detector.tflite';
  static const labelsAsset = 'assets/models/labels.txt';

  Interpreter? _interp;
  _ModelInfo? _info;
  Future<bool>? _loading;
  Future<void> _lock = Future.value();

  /// Por qué no se pudo cargar o revisar (para mostrarlo).
  String? error;

  /// Si el proceso aparte falla en este teléfono, se revisa en el principal.
  bool _inline = false;

  /// Resumen del modelo (para diagnóstico).
  String describe() {
    final i = _info;
    if (i == null) return 'sin modelo';
    return 'entrada ${i.inW}x${i.inH} ${i.floatInput ? 'decimal' : 'byte'} · salidas ${i.outShapes} ${i.outNames} · ${i.labels.length} etiquetas';
  }

  Future<bool> get ready => _loading ??= _load();

  Future<bool> _load() async {
    try {
      final options = InterpreterOptions()..threads = max(2, min(4, Platform.numberOfProcessors));
      final interp = await Interpreter.fromAsset(modelAsset, options: options);
      final input = interp.getInputTensor(0);
      final outs = interp.getOutputTensors();
      // Se necesita un modelo que entregue las detecciones ya listas
      // (cajas [1, N, 4] con N chico, clases, puntajes y cantidad).
      final hasBoxes = outs.any((o) => o.shape.length == 3 && o.shape.last == 4 && o.shape[1] <= 500);
      if (outs.length < 3 || !hasBoxes) {
        interp.close();
        throw StateError('modelo no compatible (${[for (final o in outs) o.shape]})');
      }
      var labels = cocoLabels.toList();
      try {
        final text = await rootBundle.loadString(labelsAsset);
        final lines = const LineSplitter().convert(text).map((l) => l.trim()).toList();
        while (lines.isNotEmpty && lines.last.isEmpty) {
          lines.removeLast();
        }
        if (lines.length > 20) labels = lines;
      } catch (_) {}
      _interp = interp;
      _info = _ModelInfo(
        address: interp.address,
        inH: input.shape[1],
        inW: input.shape[2],
        floatInput: input.type == TensorType.float32,
        outShapes: [for (final o in outs) o.shape],
        outNames: [for (final o in outs) o.name],
        labels: labels,
      );
      return true;
    } catch (e) {
      error = '$e';
      return false;
    }
  }

  /// Busca personas y animales en una foto (JPEG o PNG).
  Future<Finding?> detectImage(Uint8List bytes) async {
    if (!await ready) return null;
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final desc = await ui.ImageDescriptor.encoded(buffer);
      final aspect = desc.width / max(1, desc.height);
      final codec = await desc.instantiateCodec(targetWidth: min(960, desc.width));
      final frame = await codec.getNextFrame();
      final img = frame.image;
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final w = img.width;
      final h = img.height;
      img.dispose();
      codec.dispose();
      desc.dispose();
      buffer.dispose();
      if (data == null) return null;
      final items = await detectPixels(data.buffer.asUint8List(), w, h);
      return items == null ? null : Finding(items: items, aspect: aspect);
    } catch (e) {
      error = 'foto: $e';
      return null;
    }
  }

  /// Versión chica en gris de una foto (para ver qué cambió entre dos cuadros).
  static Future<(Uint8List, int, int)?> grayOf(Uint8List bytes, {int width = 192}) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final desc = await ui.ImageDescriptor.encoded(buffer);
      final codec = await desc.instantiateCodec(targetWidth: width);
      final frame = await codec.getNextFrame();
      final img = frame.image;
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final w = img.width, h = img.height;
      img.dispose();
      codec.dispose();
      desc.dispose();
      buffer.dispose();
      if (data == null) return null;
      final px = data.buffer.asUint8List();
      final g = Uint8List(w * h);
      for (var i = 0; i < w * h; i++) {
        g[i] = (px[i * 4] * 77 + px[i * 4 + 1] * 150 + px[i * 4 + 2] * 29) >> 8;
      }
      return (g, w, h);
    } catch (_) {
      return null;
    }
  }

  /// Pixeles de 4 bytes (RGBA, o BGRA del reproductor).
  Future<List<Detection>?> detectPixels(Uint8List px, int width, int height, {int? stride, bool bgra = false, bool fast = false}) async {
    final info = _info;
    if (info == null || _interp == null) return null;
    final job = _Job(info, px, width, height, stride ?? width * 4, bgra, fast);
    final done = Completer<List<Detection>?>();
    final t0 = DateTime.now();
    if (kDebugMode) debugPrint('[detector] en fila ${width}x$height');
    // Un cuadro a la vez: el modelo no se puede usar desde dos lugares juntos.
    _lock = _lock.then((_) async {
      if (!_inline) {
        try {
          done.complete(await _runJob(job));
          return;
        } catch (e) {
          error = 'aparte: $e';
          _inline = true;
        }
      }
      try {
        done.complete(_infer(job));
      } catch (e, st) {
        error = '$e ${st.toString().split('\n').take(4).join(' | ')}';
        done.complete(null);
      }
    });
    if (kDebugMode) {
      done.future.then((r) => debugPrint('[detector] ${r?.length ?? 'error'} en ${DateTime.now().difference(t0).inMilliseconds} ms'));
    }
    return done.future;
  }
}

/// Lo que ya se vio en cada movimiento (para no volver a revisarlo).
class FindingStore {
  FindingStore._();

  static final instance = FindingStore._();

  final _map = <String, Finding>{};
  Future<void>? _loading;
  Timer? _saveTimer;

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    // v3: con vehículos y con lo que se movió (lo anterior se vuelve a revisar).
    return File('${dir.path}/detecciones_v3.json');
  }

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final data = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final limit = DateTime.now().subtract(const Duration(days: 60));
      data.forEach((k, v) {
        final t = eventTimeOfKey(k);
        if (t != null && t.isBefore(limit)) return;
        try {
          _map[k] = Finding.fromJson(v as Map<String, dynamic>);
        } catch (_) {}
      });
    } catch (_) {}
  }

  Finding? peek(String key) => _map[key];

  static String _cameraOf(String key) => key.substring(0, key.lastIndexOf('#') + 1);

  /// Lo guardado de otros movimientos de la misma cámara (últimos días).
  List<Finding> sameCamera(String key, {int days = 7}) {
    final prefix = _cameraOf(key);
    final limit = DateTime.now().subtract(Duration(days: days));
    return [
      for (final e in _map.entries)
        if (e.key != key && e.key.startsWith(prefix) && !(eventTimeOfKey(e.key)?.isBefore(limit) ?? true)) e.value,
    ];
  }

  /// Lo que se muestra de un movimiento (sin lo que está quieto).
  Finding? visible(String key) {
    final f = _map[key];
    return f == null ? null : visibleFinding(f, sameCamera(key));
  }

  /// Lugares de una cámara donde siempre aparece algo quieto.
  List<Detection> staticSpotsOf(String cameraPrefix) => staticSpots([
        for (final e in _map.entries)
          if (e.key.startsWith(cameraPrefix)) e.value,
      ]);

  void put(String key, Finding f) {
    _map[key] = f;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), _save);
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode({for (final e in _map.entries) e.key: e.value.toJson()}));
    } catch (_) {}
  }
}
