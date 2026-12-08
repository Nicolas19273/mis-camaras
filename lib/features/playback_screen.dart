import 'dart:async';
import 'dart:typed_data';
import 'dart:math';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/device.dart';
import '../theme.dart';
import 'day_summary.dart';
import 'detection.dart';
import 'detection_view.dart';
import 'detector.dart';

/// Ver lo grabado desde un momento: saltos, foto, seguimiento de personas y
/// animales con cajas, y línea de tiempo del día para ir a cualquier hora.
class PlaybackScreen extends StatefulWidget {
  const PlaybackScreen({super.key, required this.camera, required this.start});

  final CameraRef camera;
  final DateTime start;

  @override
  State<PlaybackScreen> createState() => _PlaybackScreenState();
}

class _PlaybackScreenState extends State<PlaybackScreen> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  final _subs = <StreamSubscription<dynamic>>[];
  late DateTime _base = widget.start;
  Duration _pos = Duration.zero;
  bool _hasVideo = false;
  bool _playing = true;
  String? _error;
  bool _controls = true;
  Timer? _hide;

  // Seguimiento.
  bool _tracking = true;
  bool? _detector;
  bool _loopRunning = false;
  final _tracker = SimpleTracker();
  List<TrackedBox> _tracks = const [];
  double _videoAspect = 16 / 9;

  // Línea de tiempo del día.
  DateTime? _timelineDay;
  List<MotionEvent> _dayEvents = const [];
  bool _dayLoading = false;
  double? _dragFrac;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _subs.add(_player.stream.position.listen((p) {
      if (mounted) setState(() => _pos = p);
    }));
    _subs.add(_player.stream.width.listen((w) {
      if (mounted) setState(() => _hasVideo = (w ?? 0) > 0);
    }));
    _subs.add(_player.stream.playing.listen((p) {
      if (mounted) setState(() => _playing = p);
    }));
    _subs.add(_player.stream.error.listen((e) {
      if (mounted && !_hasVideo) setState(() => _error = e);
    }));
    _open(widget.start);
    _scheduleHide();
    FindingStore.instance.load().then((_) {
      _staticSpots = FindingStore.instance.staticSpotsOf('evt:${widget.camera.device.id}#${widget.camera.channel}#');
    });
    Detector.instance.ready.then((ok) {
      if (!mounted) return;
      setState(() => _detector = ok);
      if (ok) _trackLoop();
    });
  }

  static DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

  /// Movimientos del día (para la línea de tiempo).
  Future<void> _loadDay(DateTime t) async {
    final day = _dayOf(t);
    if (_timelineDay == day || _dayLoading) return;
    setState(() {
      _timelineDay = day;
      _dayLoading = true;
      _dayEvents = const [];
    });
    try {
      final now = DateTime.now();
      final end = day.add(const Duration(days: 1));
      final found = await findMotion(widget.camera, day, end.isAfter(now) ? now : end);
      await FindingStore.instance.load();
      if (mounted && _timelineDay == day) setState(() => _dayEvents = found);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _dayLoading = false);
    }
  }

  /// Busca personas y animales en lo que se está viendo, unas dos veces por segundo.
  Future<void> _trackLoop() async {
    if (_loopRunning) return;
    _loopRunning = true;
    try {
      while (mounted && _tracking) {
        final t0 = DateTime.now();
        final w = _player.state.width ?? 0;
        final h = _player.state.height ?? 0;
        if (_hasVideo && _playing && w > 0 && h > 0) {
          Uint8List? raw;
          try {
            raw = await _player.screenshot(format: null);
          } catch (_) {}
          if (raw != null && raw.length >= h * 4 * 16 && mounted && _tracking) {
            // Ancho real de la foto (con pixeles no cuadrados no es el que se muestra).
            final stride = raw.length ~/ h;
            final dets = await Detector.instance.detectPixels(raw, stride ~/ 4, h, stride: stride, bgra: true, fast: true);
            if (dets != null && mounted && _tracking) {
              setState(() {
                _tracks = _shown(_tracker.update(dets));
                _videoAspect = w / h;
              });
            }
          }
        }
        final rest = const Duration(milliseconds: 450) - DateTime.now().difference(t0);
        await Future<void>.delayed(rest.isNegative ? const Duration(milliseconds: 80) : rest);
      }
    } finally {
      _loopRunning = false;
    }
  }

  /// Lugares de esta cámara donde siempre aparece algo quieto.
  List<Detection> _staticSpots = const [];

  /// Solo se marca lo que se mueve (o algo muy seguro) y que no esté en un
  /// lugar donde siempre aparece algo quieto (ropa colgada, bolsos, autos estacionados).
  List<TrackedBox> _shown(List<TrackedBox> tracks) => [
        for (final t in tracks)
          if ((t.hasMoved || t.score >= 0.85) &&
              !_staticSpots.any((s) => s.kind == t.kind && s.box.iou(t.box) >= 0.5))
            t,
      ];

  void _toggleTracking() {
    HapticFeedback.selectionClick();
    setState(() {
      _tracking = !_tracking;
      _tracker.clear();
      _tracks = const [];
    });
    if (_tracking && _detector == true) _trackLoop();
    _scheduleHide();
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _hide?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  Future<void> _open(DateTime t) async {
    final src = recordingSourceOf(widget.camera);
    if (src == null) return;
    setState(() {
      _base = t;
      _pos = Duration.zero;
      _hasVideo = false;
      _error = null;
      _tracker.clear();
      _tracks = const [];
    });
    _loadDay(t);
    final dynamic platform = _player.platform;
    try {
      await platform.setProperty('rtsp-transport', 'tcp');
      await platform.setProperty('network-timeout', '15');
    } catch (_) {}
    await _player.open(Media(playbackUrl(src.device, src.channel, t)));
  }

  DateTime get _now => _base.add(_pos);

  void _jump(int seconds) {
    HapticFeedback.selectionClick();
    _open(_now.add(Duration(seconds: seconds)));
    _scheduleHide();
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 5), () {
      if (mounted && _dragFrac == null) setState(() => _controls = false);
    });
  }

  /// Ir a un momento del día (desde la línea de tiempo).
  void _seekTo(DateTime t) {
    final latest = DateTime.now().subtract(const Duration(seconds: 20));
    HapticFeedback.mediumImpact();
    _open(t.isAfter(latest) ? latest : t);
    _scheduleHide();
  }

  Future<void> _photo() async {
    try {
      final bytes = await _player.screenshot();
      if (bytes == null) return;
      if (!await Gal.hasAccess()) await Gal.requestAccess();
      final t = _now;
      String two(int n) => n.toString().padLeft(2, '0');
      await Gal.putImageBytes(bytes,
          name: 'CamPro_grabacion_${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Foto guardada en la galería')));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    String two(int n) => n.toString().padLeft(2, '0');
    final t = _now;
    final time = '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
    final date = '${two(t.day)}/${two(t.month)}/${t.year}';
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () {
          setState(() => _controls = !_controls);
          if (_controls) _scheduleHide();
        },
        child: SizedBox.expand(
          child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 6,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Video(controller: _controller, fit: BoxFit.contain, controls: NoVideoControls),
                    if (_tracking && _hasVideo)
                      IgnorePointer(child: TrackingOverlay(tracks: _tracks, videoAspect: _videoAspect)),
                  ],
                ),
              ),
            ),
            if (!_hasVideo)
              Center(
                child: _error != null
                    ? Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          'No se pudo abrir la grabación de esa hora.\n${_error!.replaceAll(RegExp(r'//[^@/\s]+@'), '//')}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppColors.textMuted),
                        ),
                      )
                    : const CircularProgressIndicator(color: Colors.white54),
              ),
            // Arriba: cámara, fecha y hora de lo que se ve.
            AnimatedOpacity(
              opacity: _controls ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              child: IgnorePointer(
                ignoring: !_controls,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black87, Colors.transparent]),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 16, 24),
                      child: Row(
                        children: [
                          const BackButton(color: Colors.white),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(widget.camera.label,
                                    style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                                Text('Grabación · $date', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                if (_tracking && _tracks.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  FindingPills(
                                    finding: Finding(items: [
                                      for (final t in _tracks) Detection(kind: t.kind, label: t.label, score: t.score, box: t.box),
                                    ]),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (_detector == true)
                            IconButton(
                              tooltip: _tracking ? 'Quitar seguimiento' : 'Seguir personas y animales',
                              onPressed: _toggleTracking,
                              icon: Icon(
                                _tracking ? Icons.person_search_rounded : Icons.person_search_outlined,
                                color: _tracking ? personColor : Colors.white70,
                              ),
                            ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: const Color(0xFF9B8CFF).withValues(alpha: 0.25),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: const Color(0xFF9B8CFF)),
                            ),
                            child: Text(time,
                                style: const TextStyle(
                                    color: Colors.white, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()])),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Abajo: saltos, pausa y foto.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedOpacity(
                opacity: _controls ? 1 : 0,
                duration: const Duration(milliseconds: 220),
                child: IgnorePointer(
                  ignoring: !_controls,
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Colors.black87, Colors.transparent]),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 30, 16, 14),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _DayTimeline(
                              day: _timelineDay ?? _dayOf(t),
                              now: t,
                              events: _dayEvents,
                              loading: _dayLoading,
                              dragFrac: _dragFrac,
                              onDrag: (f) {
                                _hide?.cancel();
                                setState(() => _dragFrac = f);
                              },
                              onRelease: (f) {
                                setState(() => _dragFrac = null);
                                final day = _timelineDay ?? _dayOf(t);
                                _seekTo(day.add(Duration(seconds: (f * 86400).round())));
                              },
                            ),
                            const SizedBox(height: 14),
                            Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _Btn(icon: Icons.replay_30_rounded, onTap: () => _jump(-30)),
                            _Btn(icon: Icons.replay_10_rounded, onTap: () => _jump(-10)),
                            _Btn(
                              icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              big: true,
                              onTap: () {
                                _player.playOrPause();
                                _scheduleHide();
                              },
                            ),
                            _Btn(icon: Icons.forward_10_rounded, onTap: () => _jump(10)),
                            _Btn(icon: Icons.forward_30_rounded, onTap: () => _jump(30)),
                            _Btn(icon: Icons.photo_camera_outlined, onTap: _photo),
                          ],
                        ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          ),
        ),
      ),
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn({required this.icon, required this.onTap, this.big = false});

  final IconData icon;
  final VoidCallback onTap;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final size = big ? 64.0 : 46.0;
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: big ? 0.2 : 0.1),
          border: Border.all(color: Colors.white24),
        ),
        child: Icon(icon, color: Colors.white, size: big ? 36 : 24),
      ),
    );
  }
}


/// Línea de tiempo de 24 h: tramos con movimiento, marcas de personas y
/// animales, y dónde va la reproducción. Se toca o arrastra para ir a esa hora.
class _DayTimeline extends StatelessWidget {
  const _DayTimeline({
    required this.day,
    required this.now,
    required this.events,
    required this.loading,
    required this.dragFrac,
    required this.onDrag,
    required this.onRelease,
  });

  final DateTime day;
  final DateTime now;
  final List<MotionEvent> events;
  final bool loading;
  final double? dragFrac;
  final ValueChanged<double> onDrag;
  final ValueChanged<double> onRelease;

  double _frac(DateTime t) => (t.difference(day).inSeconds / 86400).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    String two(int n) => n.toString().padLeft(2, '0');
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      double fracAt(double dx) => (dx / w).clamp(0.0, 1.0);
      final head = dragFrac ?? _frac(now);
      final headTime = day.add(Duration(seconds: (head * 86400).round()));
      final marks = <(double, Color)>[];
      for (final e in events) {
        final f = FindingStore.instance.visible(e.key);
        final k = f?.primary;
        if (k == null) continue;
        marks.add((_frac(e.start), colorOf(k)));
      }
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => onRelease(fracAt(d.localPosition.dx)),
        onHorizontalDragStart: (d) => onDrag(fracAt(d.localPosition.dx)),
        onHorizontalDragUpdate: (d) => onDrag(fracAt(d.localPosition.dx)),
        onHorizontalDragEnd: (_) => onRelease(dragFrac ?? head),
        child: SizedBox(
          height: 58,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Hora del cabezal (más grande al arrastrar).
              Positioned(
                left: (head * w - 34).clamp(0.0, max(0.0, w - 68)),
                top: 0,
                width: 68,
                child: AnimatedScale(
                  scale: dragFrac != null ? 1.15 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    decoration: BoxDecoration(
                      color: dragFrac != null ? personColor : Colors.white24,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${two(headTime.hour)}:${two(headTime.minute)}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: dragFrac != null ? Colors.black : Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 24,
                height: 18,
                child: CustomPaint(
                  painter: _TimelinePainter(
                    spans: [for (final e in events) (_frac(e.start), _frac(e.end))],
                    marks: marks,
                    head: head,
                    nowFrac: _frac(DateTime.now()),
                    loading: loading,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 44,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final h in ['0', '6', '12', '18', '24'])
                      Text('$h h', style: const TextStyle(color: Colors.white54, fontSize: 10)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({required this.spans, required this.marks, required this.head, required this.nowFrac, required this.loading});

  final List<(double, double)> spans;
  final List<(double, Color)> marks;
  final double head;
  final double nowFrac;
  final bool loading;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final cy = size.height / 2;
    final track = RRect.fromLTRBR(0, cy - 4, w, cy + 4, const Radius.circular(4));
    canvas.drawRRect(track, Paint()..color = Colors.white.withValues(alpha: 0.14));
    // Lo que todavía no pasa (hoy) va más apagado.
    if (nowFrac < 1) {
      canvas.drawRRect(
        RRect.fromLTRBR(nowFrac * w, cy - 4, w, cy + 4, const Radius.circular(4)),
        Paint()..color = Colors.black.withValues(alpha: 0.35),
      );
    }
    const violet = Color(0xFF9B8CFF);
    final span = Paint()..color = violet;
    for (final (a, b) in spans) {
      final x0 = a * w;
      final x1 = max(x0 + 2, b * w);
      canvas.drawRRect(RRect.fromLTRBR(x0, cy - 4, x1, cy + 4, const Radius.circular(2)), span);
    }
    for (final (f, c) in marks) {
      final p = Offset(f * w, cy);
      canvas.drawCircle(p, 6, Paint()..color = c.withValues(alpha: 0.35));
      canvas.drawCircle(p, 3.6, Paint()..color = c);
    }
    for (var h = 1; h < 24; h++) {
      final x = w * h / 24;
      canvas.drawLine(Offset(x, cy + 6), Offset(x, cy + (h % 6 == 0 ? 10 : 8)), Paint()
        ..color = Colors.white.withValues(alpha: h % 6 == 0 ? 0.5 : 0.22)
        ..strokeWidth = 1);
    }
    // Cabezal.
    final hx = head * w;
    canvas.drawLine(Offset(hx, -2), Offset(hx, size.height + 2), Paint()
      ..color = personColor.withValues(alpha: 0.4)
      ..strokeWidth = 6
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawLine(Offset(hx, -2), Offset(hx, size.height + 2), Paint()
      ..color = Colors.white
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round);
    if (loading) {
      canvas.drawCircle(Offset(hx, cy), 5, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      old.head != head || old.spans.length != spans.length || old.marks.length != marks.length || old.loading != loading;
}
