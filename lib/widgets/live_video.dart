import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../services/camera_status.dart';
import '../services/frame_cache.dart';
import '../services/lag_guard.dart';
import '../services/stream_pool.dart';
import '../theme.dart';

/// Reproductor de video en vivo por RTSP.
/// - Muestra un indicador mientras conecta.
/// - Si el video se corta después de haber funcionado, se reconecta solo.
/// - Si no conecta la primera vez, prueba la ruta alternativa ([fallbackUrl])
///   y reintenta unas pocas veces más (muchas cámaras juntas pueden saturar
///   al grabador por un momento).
/// - Si la contraseña está mal (401), NO reintenta, para no bloquear la cuenta.
/// - Se detiene cuando la app pasa a segundo plano y vuelve al regresar.
/// - Carga rápida: si la cámara se acaba de ver queda "tibia" ([StreamPool])
///   y aparece al instante; si no, muestra su última imagen ([FrameCache])
///   mientras conecta.
class LiveVideo extends StatefulWidget {
  const LiveVideo({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.muted = true,
    this.compact = true,
    this.onStatus,
    this.fallbackUrl,
    this.previewUrl,
    this.cacheKey,
    this.onStruggling,
  });

  final String url;

  /// Otra dirección para la misma cámara si [url] no funciona
  /// (por ejemplo, el flujo principal si falla el secundario).
  final String? fallbackUrl;

  /// Misma cámara en otra calidad: si está tibia (se acaba de ver en el
  /// mosaico), se muestra al instante mientras conecta [url].
  final String? previewUrl;

  /// Clave para guardar la última imagen (por cámara, no por calidad).
  final String? cacheKey;
  final BoxFit fit;
  final bool muted;

  /// true = vista chica (mosaico): muestra el error de forma resumida.
  final bool compact;

  /// Avisa cuando la cámara pasa a conectando / en vivo / sin conexión.
  final ValueChanged<LiveStatus>? onStatus;

  /// Esta calidad se queda atrás una y otra vez aunque se reconecte
  /// (el teléfono o la red no dan para ella): conviene pasar a SD.
  final VoidCallback? onStruggling;

  @override
  State<LiveVideo> createState() => LiveVideoState();
}

class LiveVideoState extends State<LiveVideo> with WidgetsBindingObserver {
  late PooledStream _stream;

  /// La imagen anterior que sigue a la vista mientras conecta la nueva
  /// (por ejemplo, SD mientras carga HD).
  PooledStream? _preview;
  StreamSubscription<int?>? _previewSub;
  Timer? _previewTimer;

  Player get _player => _stream.player;
  VideoController get _controller => _stream.controller;

  final _subscriptions = <StreamSubscription<dynamic>>[];
  Timer? _retryTimer;
  Timer? _frameTimer;

  bool _hasVideo = false;
  bool _everPlayed = false;
  bool _suspended = false;
  bool _disposed = false;
  String? _error;
  LiveStatus? _lastStatus;

  /// Última imagen guardada de esta cámara (se ve mientras conecta).
  Uint8List? _frame;

  /// Dirección en uso (la normal o la alternativa).
  late String _url = widget.url;

  /// Intentos fallidos sin haber visto video nunca.
  int _failures = 0;
  static const _retryDelays = [Duration(seconds: 4), Duration(seconds: 10), Duration(seconds: 25)];
  static final _random = Random();

  String get _cacheKey => widget.cacheKey ?? FrameCache.keyForUrl(widget.url);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _stream = StreamPool.instance.acquire(widget.url);
    _stream.heavy = widget.previewUrl != null;
    _attach();
    _loadFrame();

    if (_stream.hasVideo) {
      // Estaba tibia: se ve al instante, sin conectar de nuevo.
      _hasVideo = true;
      _everPlayed = true;
      _applySound();
      _emitStatus();
      _scheduleFrames();
      return;
    }

    // Mientras conecta, la misma cámara en SD: si está tibia se ve al
    // instante; si no, se abre igual (la SD llega antes que la HD, sobre todo
    // si la cámara manda pocos cuadros completos, como con H.265+).
    final preview = widget.previewUrl;
    if (preview != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || _hasVideo || _preview != null) return;
        final warm = StreamPool.instance.hasWarm(preview);
        final p = StreamPool.instance.acquire(preview);
        p.player.setVolume(0);
        if (!warm) {
          _configureForRtsp(p.player).then((_) {
            if (!p.disposed && !_disposed && !_hasVideo) p.player.open(Media(preview));
          });
        }
        _previewSub = p.player.stream.width.listen((_) {
          if (mounted) setState(() {});
        });
        setState(() => _preview = p);
      });
    }

    // Pequeña espera al azar: así no se conectan todas las cámaras en el
    // mismo instante (los grabadores rechazan conexiones si llegan juntas).
    _retryTimer = Timer(Duration(milliseconds: _random.nextInt(900)), () {
      if (!_disposed && !_suspended) _open();
    });
  }

  void _loadFrame() {
    final key = _cacheKey;
    _frame = FrameCache.instance.peek(key);
    if (_frame != null) return;
    FrameCache.instance.get(key).then((bytes) {
      if (bytes != null && mounted && !_hasVideo) setState(() => _frame = bytes);
    });
  }

  /// Volumen y audio según [LiveVideo.muted].
  Future<void> _applySound() async {
    await _player.setVolume(widget.muted ? 0 : 100);
    if (widget.muted) {
      await muteAudio(_player);
    } else {
      await unmuteAudio(_player);
    }
  }

  /// Vigilante del atraso de lo que se está viendo (para diagnóstico).
  LagGuard get guard => _stream.guard;

  /// Se quedó atrás y no se recupera: se reconecta mostrando el último cuadro
  /// mientras tanto (así no se ve negro).
  Future<void> _reconnectForLag() async {
    if (_disposed || _suspended) return;
    final bytes = await snapshot();
    if (_disposed) return;
    if (bytes != null && bytes.isNotEmpty) setState(() => _frame = bytes);
    _open();
  }

  /// Escucha el reproductor actual.
  void _attach() {
    _stream.guard
      ..name = _stream.heavy ? 'HD' : 'SD'
      ..onReconnect = _reconnectForLag
      ..onStruggling = _stream.heavy ? widget.onStruggling : null;
    // Cuando llega el primer cuadro, el video tiene ancho > 0.
    _subscriptions.add(_player.stream.width.listen((width) {
      if (!mounted) return;
      final hasVideo = (width ?? 0) > 0;
      setState(() {
        _hasVideo = hasVideo;
        if (hasVideo) {
          _everPlayed = true;
          _error = null;
        }
      });
      if (hasVideo) {
        _releasePreviewSoon();
        _scheduleFrames();
      }
      _emitStatus();
    }));

    _subscriptions.add(_player.stream.error.listen((message) {
      if (!mounted || _suspended || _hasVideo) return;
      setState(() => _error = message);
      _emitStatus();
      if (_everPlayed) {
        _scheduleRetry(const Duration(seconds: 5));
      } else {
        _onFirstFailure(message);
      }
    }));

    // En vivo, "terminado" significa que se cortó la conexión.
    _subscriptions.add(_player.stream.completed.listen((completed) {
      if (!completed || !mounted || _suspended) return;
      setState(() {
        _hasVideo = false;
        if (!_everPlayed) _error ??= 'Sin señal';
      });
      _emitStatus();
      if (_everPlayed) {
        _scheduleRetry(const Duration(seconds: 3));
      } else {
        _onFirstFailure(_error ?? '');
      }
    }));
  }

  void _detach() {
    _stream.guard
      ..onReconnect = null
      ..onStruggling = null;
    for (final s in _subscriptions) {
      s.cancel();
    }
    _subscriptions.clear();
  }

  /// Guarda una imagen al rato de empezar a verse y luego cada minuto.
  void _scheduleFrames() {
    _frameTimer?.cancel();
    _frameTimer = Timer(const Duration(milliseconds: 1500), () async {
      await _saveFrame();
      _frameTimer?.cancel();
      _frameTimer = Timer.periodic(const Duration(seconds: 60), (_) => _saveFrame());
    });
  }

  Future<void> _saveFrame() async {
    if (_disposed || !_hasVideo || _suspended) return;
    final bytes = await snapshot();
    if (bytes != null && bytes.isNotEmpty) await FrameCache.instance.save(_cacheKey, bytes);
  }

  void _releasePreviewSoon() {
    if (_preview == null) return;
    _previewTimer?.cancel();
    // Un momento más, para que la imagen nueva ya esté dibujada.
    _previewTimer = Timer(const Duration(milliseconds: 400), () {
      final p = _preview;
      if (p == null || _disposed) return;
      _previewSub?.cancel();
      _previewSub = null;
      setState(() => _preview = null);
      StreamPool.instance.release(p, keep: true);
    });
  }

  static bool _isAuthError(String message) {
    final m = message.toLowerCase();
    return m.contains('401') || m.contains('unauthorized') || m.contains('authoriz');
  }

  /// Nunca llegó video: prueba la ruta alternativa y luego reintenta
  /// unas pocas veces, salvo que sea la contraseña.
  void _onFirstFailure(String message) {
    if (_isAuthError(message) || (_retryTimer?.isActive ?? false)) return;
    final alt = widget.fallbackUrl;
    if (alt != null && _url != alt) {
      _url = alt;
      _scheduleRetry(const Duration(milliseconds: 300));
      return;
    }
    if (_failures >= _retryDelays.length) return;
    final delay = _retryDelays[_failures];
    _failures++;
    // Vuelve a la dirección normal en cada vuelta (la alternativa se prueba de nuevo si falla).
    if (alt != null) _url = widget.url;
    _scheduleRetry(delay);
  }

  @override
  void didUpdateWidget(LiveVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _switchTo(widget.url);
    } else if (oldWidget.muted != widget.muted) {
      _applySound();
    }
  }

  /// Cambia de dirección (por ejemplo SD ↔ HD) sin pasar por negro: la imagen
  /// actual sigue a la vista hasta que llega la nueva.
  void _switchTo(String url) {
    _retryTimer?.cancel();
    _detach();
    final old = _stream;
    if (_hasVideo) {
      final prev = _preview;
      if (prev != null) StreamPool.instance.release(prev, keep: true);
      _previewTimer?.cancel();
      old.player.setVolume(0);
      muteAudio(old.player);
      old.guard.onStruggling = null;
      _preview = old;
    } else {
      StreamPool.instance.release(old, keep: false);
    }
    _stream = StreamPool.instance.acquire(url);
    _stream.heavy = widget.previewUrl != null;
    _attach();
    _url = url;
    _failures = 0;
    _error = null;
    _hasVideo = _stream.hasVideo;
    _everPlayed = _hasVideo;
    if (_hasVideo) {
      _applySound();
      _releasePreviewSoon();
      _scheduleFrames();
      _emitStatus();
    } else {
      _open();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (_suspended) return;
      _suspended = true;
      _retryTimer?.cancel();
      _frameTimer?.cancel();
      final p = _preview;
      if (p != null) {
        _preview = null;
        StreamPool.instance.release(p, keep: false);
      }
      _player.stop();
    } else if (state == AppLifecycleState.resumed && _suspended) {
      _suspended = false;
      _open();
    }
  }

  LiveStatus get _status {
    if (_hasVideo) return LiveStatus.live;
    if (_error != null) return LiveStatus.offline;
    return LiveStatus.connecting;
  }

  /// Avisa el estado fuera del ciclo de dibujo (evita errores de Flutter
  /// al cambiar el estado de otra pantalla mientras se arma esta).
  void _emitStatus() {
    final status = _status;
    if (status == _lastStatus) return;
    _lastStatus = status;
    final callback = widget.onStatus;
    if (callback == null) return;
    scheduleMicrotask(() {
      if (!_disposed) callback(status);
    });
  }

  Future<void> _open() async {
    _retryTimer?.cancel();
    if (_disposed) return;
    if (_hasVideo || _error != null) {
      setState(() {
        _hasVideo = false;
        _error = null;
      });
    }
    _emitStatus();

    final player = _player;
    await _configureForRtsp(player);
    if (_disposed || player != _player) return;
    await _applySound();
    if (_disposed || player != _player) return;
    _stream.guard.restart();
    await player.open(Media(_url));
  }

  /// Foto del cuadro actual (JPEG), o null si todavía no hay video.
  Future<Uint8List?> snapshot() async {
    if (!_hasVideo) return null;
    try {
      return await _player.screenshot();
    } catch (_) {
      return null;
    }
  }

  /// Proporción del video que se está viendo (ancho / alto), si ya llegó.
  double? get videoAspect {
    final w = _player.state.width ?? 0;
    final h = _player.state.height ?? 0;
    return w > 0 && h > 0 ? w / h : null;
  }

  /// Cuadro actual sin comprimir (BGRA), con su ancho y alto: para buscar
  /// personas en vivo sin el costo de armar un JPEG.
  Future<(Uint8List, int, int)?> rawFrame() async {
    if (!_hasVideo) return null;
    final w = _player.state.width ?? 0;
    final h = _player.state.height ?? 0;
    if (w == 0 || h == 0) return null;
    try {
      final raw = await _player.screenshot(format: null);
      if (raw == null || raw.length < h * 4 * 16) return null;
      // La foto puede venir con el ancho guardado y no el que se muestra
      // (cámaras SD de 704×480 con pixeles no cuadrados): se usa el real.
      return (raw, raw.length ~/ (h * 4), h);
    } catch (_) {
      return null;
    }
  }

  void _scheduleRetry(Duration delay) {
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (!_disposed && !_suspended) _open();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _retryTimer?.cancel();
    _frameTimer?.cancel();
    _previewTimer?.cancel();
    _detach();
    _previewSub?.cancel();
    final p = _preview;
    if (p != null) StreamPool.instance.release(p, keep: true);
    // Si se estaba viendo bien, queda tibia un rato por si se vuelve a ella.
    StreamPool.instance.release(_stream, keep: _hasVideo && !_suspended);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final frame = _frame;
    final previewLive = preview != null && preview.hasVideo;
    final showFrame = !_hasVideo && !previewLive && frame != null;
    final covered = showFrame || (!_hasVideo && previewLive);

    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        Video(
          controller: _controller,
          fit: widget.fit,
          controls: NoVideoControls,
        ),
        // La otra calidad de la misma cámara, en vivo, mientras carga esta.
        if (preview != null && !preview.disposed)
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: _hasVideo ? 0 : 1,
              duration: const Duration(milliseconds: 250),
              child: Video(controller: preview.controller, fit: widget.fit, controls: NoVideoControls),
            ),
          ),
        // La última imagen vista, mientras conecta.
        if (frame != null)
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: showFrame ? (_error == null ? 1 : 0.3) : 0,
              duration: const Duration(milliseconds: 300),
              child: LayoutBuilder(
                builder: (context, box) {
                  final dpr = MediaQuery.devicePixelRatioOf(context);
                  final w = box.maxWidth.isFinite ? (box.maxWidth * dpr).round().clamp(64, 2560) : null;
                  return Image.memory(
                    frame,
                    fit: widget.fit,
                    gaplessPlayback: true,
                    cacheWidth: w,
                    errorBuilder: (context, error, stack) => const SizedBox.shrink(),
                  );
                },
              ),
            ),
          ),
        if (!_hasVideo)
          if (_error != null)
            Center(
              child: _ErrorView(
                compact: widget.compact,
                detail: _error!,
                onRetry: _open,
              ),
            )
          else if (covered)
            // Hay imagen: el aviso de "conectando" va chico, en una esquina.
            Align(
              alignment: Alignment.bottomRight,
              child: Container(
                margin: EdgeInsets.all(widget.compact ? 5 : 14),
                padding: const EdgeInsets.all(5),
                decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                child: SizedBox(
                  width: widget.compact ? 10 : 14,
                  height: widget.compact ? 10 : 14,
                  child: const CircularProgressIndicator(strokeWidth: 1.6, color: Colors.white70),
                ),
              ),
            )
          else
            Center(
              child: SizedBox(
                width: widget.compact ? 18 : 26,
                height: widget.compact ? 18 : 26,
                child: const CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white54,
                ),
              ),
            ),
      ],
    );
  }
}

/// Ajustes del reproductor pensados para cámaras (también los usa el seguimiento).
/// Si quieres ajustar latencia o estabilidad, este es el lugar.
Future<void> configureForRtsp(Player player) => _configureForRtsp(player);

Future<void> _configureForRtsp(Player player) async {
  // Se usa "dynamic" para no depender del nombre interno de la clase
  // del reproductor nativo, que puede cambiar entre versiones.
  final dynamic platform = player.platform;
  Future<void> set(String name, String value) async {
    try {
      await platform.setProperty(name, value);
    } catch (e) {
      debugPrint('Ajuste $name no aplicado: $e');
    }
  }

  // RTSP sobre TCP: más estable en WiFi y redes móviles que UDP.
  await set('rtsp-transport', 'tcp');
  // Detecta cortes a los 10 s.
  await set('network-timeout', '10');
  // Arranque más rápido: analiza el flujo 1 s como máximo (por defecto son
  // hasta 5 s, sobre todo si la cámara anuncia audio y no lo envía).
  await set('demuxer-lavf-analyzeduration', '1');
  // No junta video antes de mostrarlo y muestra cada cuadro apenas llega.
  await set('demuxer-lavf-o', 'fflags=+nobuffer');
  await set('video-latency-hacks', 'yes');

  if (LiveTuning.legacy) {
    await set('cache', 'no');
    return;
  }
  // Recibe todo lo que llega apenas llega (en vez de dejarlo esperando en la
  // red, donde no se ve): así se sabe cuánto video está esperando y el
  // vigilante del atraso (LagGuard) puede saltar a lo último o acelerar.
  // Nunca se detiene a "llenar" la memoria: eso agregaba atraso cada vez.
  await set('cache', 'yes');
  await set('cache-pause', 'no');
  await set('cache-pause-initial', 'no');
  await set('cache-secs', '30');
  await set('demuxer-readahead-secs', '30');
  await set('demuxer-max-bytes', '16MiB');
  await set('demuxer-max-back-bytes', '2MiB');
  // Sin audio mientras está en silencio (ver muteAudio).
  await set('aid', 'no');
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.compact,
    required this.detail,
    required this.onRetry,
  });

  final bool compact;
  final String detail;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    // Quita usuario y contraseña si el mensaje del reproductor incluye la URL.
    final safeDetail = detail.replaceAll(RegExp(r'//[^@/\s]+@'), '//');

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.videocam_off_outlined,
          color: AppColors.textMuted,
          size: compact ? 20 : 32,
        ),
        const SizedBox(height: 4),
        const Text(
          'Sin conexión',
          style: TextStyle(color: AppColors.textMuted, fontSize: 11),
        ),
        if (!compact) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
            child: Text(
              safeDetail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Reintentar')),
        ],
      ],
    );
  }
}
