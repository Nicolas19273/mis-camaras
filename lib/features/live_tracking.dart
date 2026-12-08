import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:media_kit/media_kit.dart';

import '../ptz/ptz.dart';
import '../services/lag_guard.dart';
import '../services/stream_pool.dart';
import '../widgets/live_video.dart' show configureForRtsp;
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
/// Si la cámara sabe "centrar un punto" (Hikvision, posición 3D), se le
/// manda el centro de la persona en un solo paso y, si se ve chica, el
/// rectángulo a encuadrar (hace zoom). Probado con el domo DS-2DF8236IX de
/// Nicolás: centra con precisión en un paso y vuelve exacto a su lugar.
///
/// Si no, da "pulsos" de giro proporcionales y espera a ver el resultado
/// (el video llega con retraso).
///
/// Al apagar el seguimiento, o si la persona se pierde un rato, la cámara
/// vuelve a donde estaba.
class PtzFollower {
  PtzFollower(this.support, {this.onCommand, DateTime Function()? clock}) : _now = clock ?? DateTime.now {
    support.driver.savePosition().then((p) => _home = p);
  }

  final PtzSupport support;

  /// Para el registro (Enviar a revisión).
  final void Function(String what, double pan, double tilt, int zoom, int ms)? onCommand;
  final DateTime Function() _now;

  DateTime _busyUntil = DateTime(0);
  DateTime? _lastSeen;
  Timer? _stopTimer;
  int _zoomInMs = 0;
  int _framings = 0;
  bool _moved = false;
  bool _disposed = false;
  Object? _home;

  /// Solo se corrige si la persona sale del tercio central (con 0,12 la
  /// cámara corregía demasiado seguido en la prueba real y se pasaba).
  static const deadZone = 0.18;

  /// Espera después de cada pulso para ver el resultado (retraso del video).
  static const settle = Duration(milliseconds: 900);

  /// Cuánto se espera sin ver a la persona antes de volver a la posición inicial.
  static const lostReturn = Duration(seconds: 8);

  /// Rectángulo para que una persona de alto [h] quede ocupando ~45% de la
  /// imagen, centrado en ([cx], [cy]) y sin salirse del cuadro.
  static (double, double, double, double) frameFor(double cx, double cy, double h) {
    final size = (h / 0.45).clamp(0.12, 1.0);
    var l = cx - size / 2, t = cy - size / 2;
    l = l.clamp(0.0, 1.0 - size);
    t = t.clamp(0.0, 1.0 - size);
    return (l, t, l + size, t + size);
  }

  void update(TrackedBox? target) {
    if (_disposed) return;
    final now = _now();
    final d = support.driver;
    if (target == null) {
      final seen = _lastSeen;
      if (seen == null || now.isBefore(_busyUntil) || now.difference(seen) < lostReturn) return;
      final home = _home;
      if (_moved && home != null) {
        // Se perdió: vuelve a su lugar de vigilancia.
        d.restorePosition(home);
        _moved = false;
        _framings = 0;
        _zoomInMs = 0;
        onCommand?.call('volver', 0, 0, 0, 0);
        _busyUntil = now.add(const Duration(milliseconds: 2500));
      } else if (_zoomInMs > 0) {
        final ms = min(_zoomInMs, 3000);
        _zoomInMs = 0;
        d.zoom(-1);
        _pulse(ms);
        onCommand?.call('alejar', 0, 0, -1, ms);
        _busyUntil = now.add(Duration(milliseconds: ms) + settle);
      }
      return;
    }
    _lastSeen = now;
    if (now.isBefore(_busyUntil)) return;
    final b = target.box;
    final ex = b.cx - 0.5;
    final ey = b.cy - 0.5;
    final off = ex.abs() > deadZone || ey.abs() > deadZone;

    if (d.canCenter) {
      // Si la caja toca el borde, la persona se ve cortada (va entrando o
      // saliendo): se centra pero no se hace zoom.
      final partial = b.l < 0.02 || b.t < 0.02 || b.r > 0.98 || b.b > 0.98;
      final small = support.zoom && b.h < 0.22 && _framings < 4 && !partial;
      if (small) {
        d.centerOn(b.cx, b.cy, frame: frameFor(b.cx, b.cy, b.h));
        _framings++;
        _moved = true;
        onCommand?.call('encuadrar', ex, -ey, 1, 0);
        _busyUntil = now.add(const Duration(milliseconds: 3000));
      } else if (off) {
        d.centerOn(b.cx, b.cy);
        _moved = true;
        onCommand?.call('centrar', ex, -ey, 0, 0);
        _busyUntil = now.add(const Duration(milliseconds: 2500));
      } else if (support.zoom && b.h > 0.8) {
        d.zoom(-1);
        _pulse(350);
        onCommand?.call('alejar', 0, 0, -1, 350);
        _busyUntil = now.add(const Duration(milliseconds: 350) + settle);
      }
      return;
    }

    if (support.panTilt && off) {
      final pan = ex.abs() > deadZone ? (ex * 1.4).clamp(-0.7, 0.7) : 0.0;
      // En la imagen, más abajo es "y" mayor; en la cámara, tilt positivo es arriba.
      final tilt = ey.abs() > deadZone ? (-ey * 1.4).clamp(-0.7, 0.7) : 0.0;
      final ms = (180 + 500 * max(ex.abs(), ey.abs())).round();
      d.move(pan, tilt);
      _pulse(ms);
      _moved = true;
      onCommand?.call('girar', pan, tilt, 0, ms);
      _busyUntil = now.add(Duration(milliseconds: ms) + settle);
      return;
    }
    if (!support.zoom) return;
    final h = b.h;
    if (h < 0.28 && _zoomInMs < 6000) {
      const ms = 350;
      d.zoom(1);
      _pulse(ms);
      _zoomInMs += ms;
      _moved = true;
      onCommand?.call('acercar', 0, 0, 1, ms);
      _busyUntil = now.add(const Duration(milliseconds: ms) + settle);
    } else if (h > 0.75) {
      const ms = 350;
      d.zoom(-1);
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

  /// Detiene la cámara y la devuelve a donde estaba (al salir, cambiar de
  /// cámara o apagar el seguimiento).
  /// Con [restore] en false se queda donde está (por ejemplo, si la persona
  /// tomó el joystick).
  void dispose({bool restore = true}) {
    if (_disposed) return;
    _disposed = true;
    _stopTimer?.cancel();
    support.driver.stop();
    final home = _home;
    if (restore && _moved && home != null) support.driver.restorePosition(home);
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
        // Descanso: al menos la mitad de lo que tardó en buscar, para que el
        // teléfono siempre tenga fuerza libre para mostrar el video fluido.
        final took = DateTime.now().difference(t0);
        var rest = const Duration(milliseconds: 380) - took;
        final half = took ~/ 2;
        if (rest < half) rest = half;
        await Future<void>.delayed(rest);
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

/// Video liviano (calidad SD) solo para buscar personas, sin mostrarlo.
/// Sacar cuadros del video HD a pantalla completa pesa unas 6 veces más y
/// hacía que la imagen se trabara mientras se seguía a alguien.
/// Si la SD de esta cámara está tibia (se acaba de ver), se usa esa misma
/// conexión en vez de abrir otra.
class SubStreamFeed {
  SubStreamFeed(this.url);

  final String url;
  PooledStream? _stream;
  bool _disposed = false;

  /// Vigilante del atraso de este video (para diagnóstico).
  LagGuard? get guard => _stream?.guard;

  Future<void> open() async {
    if (_stream != null || _disposed) return;
    final s = StreamPool.instance.acquire(url);
    _stream = s;
    s.heavy = false;
    s.guard
      ..name = 'SD (detección)'
      ..onReconnect = () {
        if (_disposed || s.disposed) return;
        s.guard.restart();
        s.player.open(Media(url));
      };
    if (s.hasVideo) return;
    await configureForRtsp(s.player);
    if (_disposed) return;
    await s.player.setVolume(0);
    s.guard.restart();
    await s.player.open(Media(url));
  }

  /// Cuadro actual en BGRA (o null si todavía no llega video).
  Future<(Uint8List, int, int)?> grab() async {
    final s = _stream;
    if (_disposed || s == null || s.disposed) return null;
    final w = s.player.state.width ?? 0;
    final h = s.player.state.height ?? 0;
    if (w == 0 || h == 0) return null;
    try {
      final raw = await s.player.screenshot(format: null);
      if (raw == null || raw.length < h * 4 * 16) return null;
      // La foto puede venir con el ancho guardado y no el que se muestra
      // (cámaras SD de 704×480 con pixeles no cuadrados): se usa el real.
      return (raw, raw.length ~/ (h * 4), h);
    } catch (_) {
      return null;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final s = _stream;
    _stream = null;
    if (s != null) {
      s.guard.onReconnect = null;
      // Queda tibia: al volver al mosaico o prender de nuevo el seguimiento aparece al instante.
      StreamPool.instance.release(s, keep: s.hasVideo);
    }
  }
}
