import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'lag_guard.dart';

/// Un reproductor de cámara que puede quedar "tibio" (conectado y con imagen)
/// un rato después de dejar de verse, para volver a mostrarlo al instante.
class PooledStream {
  PooledStream._(this.url) : player = Player() {
    final vo = LiveTuning.videoOutput;
    controller = vo == null
        ? VideoController(player)
        : VideoController(player, configuration: VideoControllerConfiguration(vo: vo));
    guard = LagGuard(player)..start();
  }

  /// Dirección pedida (la cámara que muestra).
  String url;
  final Player player;
  late final VideoController controller;

  /// Vigila que no se quede atrás del vivo.
  late final LagGuard guard;

  /// Video pesado (HD a pantalla completa): queda tibio menos rato.
  bool heavy = false;

  Timer? _ttl;
  StreamSubscription<bool>? _watch;
  bool disposed = false;

  /// Ya hay imagen y la conexión sigue viva.
  bool get hasVideo => !disposed && (player.state.width ?? 0) > 0 && !player.state.completed;
}

/// Guarda por un rato los reproductores de las cámaras que se acaban de ver.
/// Al volver al mosaico, cambiar de página o pasar a otra cámara, las que
/// estaban tibias aparecen al instante en vez de conectarse desde cero.
class StreamPool with WidgetsBindingObserver {
  StreamPool._() {
    WidgetsBinding.instance.addObserver(this);
  }

  static final instance = StreamPool._();

  /// Cuánto sigue conectada una cámara después de dejar de verse.
  static const idleTime = Duration(seconds: 40);

  /// Máximo de cámaras tibias a la vez (para no gastar de más).
  static const maxIdle = 12;

  /// Las HD tibias se decodifican igual (pesan como 6 SD): pocas y poco rato,
  /// para que no le quiten fuerza a la que se está viendo.
  static const heavyIdleTime = Duration(seconds: 8);
  static const maxHeavyIdle = 1;

  /// Esperando, la más antigua primero.
  final _idle = <PooledStream>[];
  bool _background = false;

  /// Hay una tibia con imagen para esta dirección (sin tomarla).
  bool hasWarm(String url) => _idle.any((s) => s.url == url && s.hasVideo);

  /// Toma la tibia de esta dirección si la hay; si no, un reproductor nuevo.
  PooledStream acquire(String url) {
    final i = _idle.indexWhere((s) => s.url == url && s.hasVideo);
    if (i >= 0) {
      final s = _idle.removeAt(i);
      _wake(s);
      s.guard
        ..onReconnect = null
        ..onStruggling = null;
      return s;
    }
    return PooledStream._(url);
  }

  /// Devuelve un reproductor. Con [keep] y si tiene imagen, queda tibio un rato.
  void release(PooledStream s, {required bool keep, bool? heavy}) {
    if (s.disposed) return;
    if (heavy != null) s.heavy = heavy;
    if (!keep || _background || !s.hasVideo) {
      _dispose(s);
      return;
    }
    s.player.setVolume(0);
    muteAudio(s.player);
    // Si mientras espera se atrasa mucho, no sirve tibia: se descarta.
    s.guard
      ..onStruggling = null
      ..onReconnect = () {
        if (_idle.remove(s)) _dispose(s);
      };
    _idle.add(s);
    if (s.heavy) {
      final heavies = _idle.where((x) => x.heavy).toList();
      for (final x in heavies.take(heavies.length - maxHeavyIdle)) {
        _idle.remove(x);
        _dispose(x);
      }
    }
    s._ttl = Timer(s.heavy ? heavyIdleTime : idleTime, () {
      _idle.remove(s);
      _dispose(s);
    });
    // Si la conexión se corta mientras espera, se descarta.
    s._watch = s.player.stream.completed.listen((done) {
      if (done && _idle.remove(s)) _dispose(s);
    });
    while (_idle.length > maxIdle) {
      _dispose(_idle.removeAt(0));
    }
  }

  void _wake(PooledStream s) {
    s._ttl?.cancel();
    s._ttl = null;
    s._watch?.cancel();
    s._watch = null;
  }

  void _dispose(PooledStream s) {
    if (s.disposed) return;
    _wake(s);
    s.disposed = true;
    s.guard.stop();
    s.player.dispose();
  }

  /// Corta todas las tibias (por ejemplo, al salir de la app).
  void clear() {
    for (final s in [..._idle]) {
      _dispose(s);
    }
    _idle.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _background = true;
      clear();
    } else if (state == AppLifecycleState.resumed) {
      _background = false;
    }
  }
}

/// Sin sonido de verdad: además de volumen 0, no decodifica el audio de la
/// cámara (el reproductor se guía por el reloj y no por el audio, que en
/// cámaras suele llegar a saltos y atrasar la imagen).
Future<void> muteAudio(Player player) async {
  if (LiveTuning.legacy) return;
  try {
    final dynamic platform = player.platform;
    await platform.setProperty('aid', 'no');
  } catch (_) {}
}

/// Vuelve a decodificar el audio (al activar el sonido).
Future<void> unmuteAudio(Player player) async {
  try {
    final dynamic platform = player.platform;
    await platform.setProperty('aid', 'auto');
  } catch (_) {}
}
