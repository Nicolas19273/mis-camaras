import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Size;

import '../ptz/ptz.dart';
import 'detection.dart';
import 'detector.dart';

/// Cómo se sigue lo que se ve en vivo.
enum FollowMode {
  /// Sin seguimiento.
  off,

  /// Solo marcar con cajas.
  boxes,

  /// Marcar y acercar la imagen (zoom digital) a la persona.
  zoom,

  /// Marcar y mover la cámara PTZ para que la persona quede al centro.
  ptz,
}

/// Solo se marca lo que se mueve (o algo muy seguro) y que no esté en un
/// lugar donde siempre aparece algo quieto (ropa colgada, bolsos, autos estacionados).
List<TrackedBox> filterTracks(List<TrackedBox> tracks, List<Detection> staticSpots) => [
      for (final t in tracks)
        // Visto en al menos dos cuadros seguidos (no un destello), que se haya
        // movido (o muy seguro) y que no esté en un lugar donde siempre aparece algo.
        if (t.seen >= 2 &&
            (t.hasMoved || t.score >= 0.85) &&
            !staticSpots.any((s) => s.kind == t.kind && s.box.iou(t.box) >= 0.5))
          t,
    ];

/// Elige a quién seguir: la persona que ya se venía siguiendo mientras se
/// vea; si no, la más grande y segura.
class TargetPicker {
  int? _locked;

  int? get lockedId => _locked;

  void reset() => _locked = null;

  TrackedBox? pick(List<TrackedBox> tracks) {
    final persons = tracks.where((t) => t.kind == DetKind.person).toList();
    for (final t in persons) {
      if (t.id == _locked) return t;
    }
    final fresh = persons.where((t) => t.missed == 0).toList();
    if (fresh.isEmpty) {
      _locked = null;
      return null;
    }
    fresh.sort((a, b) => (b.score * b.box.area).compareTo(a.score * a.box.area));
    _locked = fresh.first.id;
    return fresh.first;
  }
}

/// Zoom digital para que [box] (normalizada al video) quede al centro de una
/// vista de tamaño [view], con el video ajustado sin recortar (contain).
/// [fill] es cuánto de la altura de la vista ocupa la persona.
({double scale, double tx, double ty}) followTransform(Box box, Size view, double aspect,
    {double fill = 0.55, double maxScale = 4}) {
  var w = view.width;
  var h = view.width / aspect;
  if (h > view.height) {
    h = view.height;
    w = view.height * aspect;
  }
  final left = (view.width - w) / 2;
  final top = (view.height - h) / 2;
  final px = left + box.cx * w;
  final py = top + box.cy * h;
  final byH = fill * view.height / max(1.0, box.h * h);
  final byW = 0.85 * view.width / max(1.0, box.w * w);
  final s = min(byH, byW).clamp(1.0, maxScale);
  final tx = (view.width / 2 - s * px).clamp(view.width - s * view.width, 0.0);
  final ty = (view.height / 2 - s * py).clamp(view.height - s * view.height, 0.0);
  return (scale: s, tx: tx, ty: ty);
}

/// Mueve una cámara PTZ para mantener a la persona al centro.
///
/// El video llega con algo de retraso, así que no se mueve de forma
/// continua: da un "pulso" proporcional a cuánto está corrida, se detiene y
/// espera a ver el resultado antes de corregir de nuevo. Si la persona está
/// centrada y se ve chica, acerca el zoom; si se pierde un rato, lo devuelve.
class PtzFollower {
  PtzFollower(this.support, {this.onCommand, DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final PtzSupport support;

  /// Para el registro (Enviar a revisión).
  final void Function(String what, double pan, double tilt, int zoom, int ms)? onCommand;
  final DateTime Function() _now;

  DateTime _busyUntil = DateTime(0);
  DateTime? _lastSeen;
  Timer? _stopTimer;
  int _zoomInMs = 0;
  bool _disposed = false;

  static const deadZone = 0.10;

  /// Espera después de cada pulso para ver el resultado (retraso del video).
  static const settle = Duration(milliseconds: 900);

  void update(TrackedBox? target) {
    if (_disposed) return;
    final now = _now();
    if (target == null) {
      // Se perdió: tras unos segundos, deshace el zoom que se haya dado.
      final seen = _lastSeen;
      if (seen != null && now.difference(seen) > const Duration(seconds: 5) && _zoomInMs > 0 && now.isAfter(_busyUntil)) {
        final ms = min(_zoomInMs, 3000);
        _zoomInMs = 0;
        support.driver.zoom(-1);
        _pulse(ms);
        onCommand?.call('alejar', 0, 0, -1, ms);
        _busyUntil = now.add(Duration(milliseconds: ms) + settle);
      }
      return;
    }
    _lastSeen = now;
    if (now.isBefore(_busyUntil)) return;
    final ex = target.box.cx - 0.5;
    final ey = target.box.cy - 0.5;
    if (support.panTilt && (ex.abs() > deadZone || ey.abs() > deadZone)) {
      final pan = ex.abs() > deadZone ? (ex * 1.4).clamp(-0.7, 0.7) : 0.0;
      // En la imagen, más abajo es "y" mayor; en la cámara, tilt positivo es arriba.
      final tilt = ey.abs() > deadZone ? (-ey * 1.4).clamp(-0.7, 0.7) : 0.0;
      final ms = (180 + 500 * max(ex.abs(), ey.abs())).round();
      support.driver.move(pan, tilt);
      _pulse(ms);
      onCommand?.call('girar', pan, tilt, 0, ms);
      _busyUntil = now.add(Duration(milliseconds: ms) + settle);
      return;
    }
    if (!support.zoom) return;
    final h = target.box.h;
    if (h < 0.28 && _zoomInMs < 6000) {
      const ms = 350;
      support.driver.zoom(1);
      _pulse(ms);
      _zoomInMs += ms;
      onCommand?.call('acercar', 0, 0, 1, ms);
      _busyUntil = now.add(const Duration(milliseconds: ms) + settle);
    } else if (h > 0.75) {
      const ms = 350;
      support.driver.zoom(-1);
      _pulse(ms);
      _zoomInMs = max(0, _zoomInMs - ms);
      onCommand?.call('alejar', 0, 0, -1, ms);
      _busyUntil = now.add(const Duration(milliseconds: ms) + settle);
    }
  }

  void _pulse(int ms) {
    _stopTimer?.cancel();
    _stopTimer = Timer(Duration(milliseconds: ms), () => support.driver.stop());
  }

  /// Detiene la cámara (al salir, cambiar de cámara o apagar el seguimiento).
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stopTimer?.cancel();
    support.driver.stop();
  }
}

/// Busca personas, animales y vehículos en lo que se ve en vivo, unas dos
/// veces por segundo, y mantiene a cada uno con su caja.
class LiveTracker {
  LiveTracker({required this.cameraPrefix, required this.grab, required this.onUpdate});

  /// Inicio de las claves de movimientos de esta cámara ("evt:equipo#canal#").
  final String cameraPrefix;

  /// Un cuadro del video: pixeles BGRA, ancho y alto.
  final Future<(Uint8List, int, int)?> Function() grab;

  final void Function(List<TrackedBox> tracks, double aspect) onUpdate;

  final _tracker = SimpleTracker();
  List<Detection> _static = const [];
  bool _running = false;
  bool _stop = false;

  /// Lo último que pasó (para "Enviar a revisión").
  final log = <Map<String, Object>>[];

  void note(Map<String, Object> entry) {
    log.add({'t': DateTime.now().toIso8601String(), ...entry});
    if (log.length > 240) log.removeRange(0, log.length - 240);
  }

  bool get running => _running;

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _stop = false;
    try {
      if (!await Detector.instance.ready) return;
      await FindingStore.instance.load();
      _static = FindingStore.instance.staticSpotsOf(cameraPrefix);
      while (!_stop) {
        final t0 = DateTime.now();
        final frame = await grab();
        if (frame != null && !_stop) {
          final (px, w, h) = frame;
          final dets = await Detector.instance.detectPixels(px, w, h, stride: px.length ~/ h, bgra: true, fast: true);
          if (dets != null && !_stop) {
            final all = _tracker.update(dets);
            final shown = filterTracks(all, _static);
            note({
              'tipo': 'cuadro',
              'ms': DateTime.now().difference(t0).inMilliseconds,
              'detecciones': [for (final d in dets) d.toJson()],
              'mostradas': [
                for (final t in shown) {'id': t.id, 'l': t.label, 's': (t.score * 100).round(), 'b': t.box.toList(), 'movida': t.hasMoved},
              ],
            });
            onUpdate(shown, w / h);
          }
        }
        final rest = const Duration(milliseconds: 380) - DateTime.now().difference(t0);
        await Future<void>.delayed(rest.isNegative ? const Duration(milliseconds: 60) : rest);
      }
    } finally {
      _running = false;
    }
  }

  void stop() {
    _stop = true;
    _tracker.clear();
  }
}
