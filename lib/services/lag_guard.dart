import 'dart:async';

import 'package:media_kit/media_kit.dart';

import '../features/latency.dart';

/// Ajustes generales del video en vivo.
class LiveTuning {
  /// true = como funcionaba hasta la versión 1.1.49 (sin vigilar el atraso).
  /// Solo para comparar en las pruebas automáticas.
  static bool legacy = false;

  /// Para pruebas: recibe cada 2 s el estado interno de cada reproductor.
  static void Function(String line)? debugLog;

  /// Para pruebas en emulador: salida de video del reproductor ('null' =
  /// decodifica pero no dibuja; el emulador no puede dibujar con 'gpu').
  static String? videoOutput;
}

/// Vigila un reproductor en vivo para que no se quede atrás:
/// mide el atraso cada medio segundo y, si hace falta, acelera un poco,
/// salta a lo último o pide reconectar (ver [CatchUp]).
/// También junta datos para "Ver datos del video" y "Enviar a revisión".
class LagGuard {
  LagGuard(this.player, {this.name = 'video'});

  final Player player;

  /// Para mostrar: "HD", "SD", "SD (detección)".
  String name;

  final policy = CatchUp();

  /// Qué hacer cuando hay que reconectar (lo define quien muestra el video).
  void Function()? onReconnect;

  /// Esta calidad se atrasa seguido (conviene pasar a SD).
  void Function()? onStruggling;

  /// Todos los que están corriendo (para pruebas y diagnóstico).
  static final all = <LagGuard>{};

  Timer? _timer;
  bool _busy = false;
  double _applied = 1.0;
  int _ticks = 0;

  /// Últimos datos del reproductor (decodificador, cuadros por segundo...).
  final info = <String, String>{};

  /// Atraso medido como al principio (s): sirve para comparar en las pruebas.
  double get lag => policy.lag;

  void start() {
    if (_timer != null) return;
    all.add(this);
    final log = LiveTuning.debugLog;
    if (log != null) {
      player.stream.log.listen((l) => log('$name mpv ${l.level} ${l.prefix}: ${l.text.trim()}'));
      player.stream.error.listen((e) => log('$name error: $e'));
    }
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _tick());
  }

  /// Empieza a medir de nuevo (al abrir o reabrir la conexión).
  void restart() {
    policy.reset();
    if (_applied != 1.0) _setSpeed(1.0);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    all.remove(this);
  }

  Future<String?> _get(String property) async {
    try {
      final dynamic platform = player.platform;
      final String value = await platform.getProperty(property);
      return value;
    } catch (_) {
      return null;
    }
  }

  Future<void> _setSpeed(double speed) async {
    _applied = speed;
    try {
      final dynamic platform = player.platform;
      await platform.setProperty('speed', speed.toStringAsFixed(2));
    } catch (_) {}
  }

  int _busySince = 0;

  Future<void> _tick() async {
    final log = LiveTuning.debugLog;
    if (_busy) {
      final ms = DateTime.now().millisecondsSinceEpoch - _busySince;
      if (log != null && ms > 2500) log('$name ocupado hace $ms ms');
      return;
    }
    if (log != null && _ticks % 4 == 0) {
      _busy = true;
      _busySince = DateTime.now().millisecondsSinceEpoch;
      try {
        final parts = <String>['$name w=${player.state.width}'];
        for (final p in const [
          'time-pos',
          'demuxer-cache-duration',
          'paused-for-cache',
          'core-idle',
          'idle-active',
          'pause',
          'eof-reached',
          'vid',
          'aid',
          'video-codec',
          'hwdec-current',
          'current-vo',
          'video-params/w',
          'speed',
          'cache',
          'frame-drop-count',
        ]) {
          parts.add('$p=${await _get(p)}');
        }
        log(parts.join(' '));
      } finally {
        _busy = false;
      }
    }
    if ((player.state.width ?? 0) == 0) {
      _ticks++;
      return; // todavía sin imagen
    }
    _busy = true;
    _busySince = DateTime.now().millisecondsSinceEpoch;
    try {
      final pos = double.tryParse(await _get('time-pos') ?? '');
      if (pos == null) return;
      final cache = double.tryParse(await _get('demuxer-cache-duration') ?? '') ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      final action = policy.update(nowMs: now, posS: pos, cacheS: cache);

      if (_ticks++ % 4 == 0) await _refreshInfo();
      if (LiveTuning.legacy) return; // solo mide

      if (policy.speed != _applied) await _setSpeed(policy.speed);
      switch (action) {
        case CatchUpAction.none:
          break;
        case CatchUpAction.jump:
          try {
            final dynamic platform = player.platform;
            await platform.command(['seek', policy.jumpBy.toStringAsFixed(2), 'relative+exact']);
          } catch (_) {}
        case CatchUpAction.reconnect:
          _applied = 1.0;
          await _setSpeed(1.0);
          onReconnect?.call();
          if (policy.strugglingAt(now)) onStruggling?.call();
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _refreshInfo() async {
    for (final p in const [
      'hwdec-current',
      'video-codec',
      'estimated-vf-fps',
      'frame-drop-count',
      'decoder-frame-drop-count',
      'aid',
      'cache',
    ]) {
      final v = await _get(p);
      if (v != null) info[p] = v;
    }
  }

  /// Resumen para mostrar o enviar.
  Map<String, Object?> toJson() => {
        'nombre': name,
        'ancho': player.state.width,
        'alto': player.state.height,
        'atraso_s': double.parse(policy.lag.toStringAsFixed(2)),
        'en_espera_s': double.parse(policy.cache.toStringAsFixed(2)),
        'retraso_s': double.parse(policy.drift.toStringAsFixed(2)),
        'peor_s': double.parse(policy.worst.toStringAsFixed(2)),
        'velocidad': _applied,
        'saltos': policy.jumps,
        'reconexiones': policy.reconnects,
        'decodificador': info['hwdec-current'],
        'codec': info['video-codec'],
        'cps': info['estimated-vf-fps'],
        'perdidos': info['frame-drop-count'],
        'perdidos_decodificar': info['decoder-frame-drop-count'],
        'audio': info['aid'],
        'antiguo': LiveTuning.legacy,
      };
}
