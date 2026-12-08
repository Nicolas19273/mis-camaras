import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';

import '../brands/brand_adapter.dart';
import '../features/detection.dart';
import '../features/detection_view.dart';
import '../features/detector.dart';
import '../features/live_tracking.dart';
import '../features/photo_hd_screen.dart';
import '../features/review_report.dart';
import '../brands/brands.dart';
import '../models/device.dart';
import '../ptz/ptz.dart';
import '../services/app_store.dart';
import '../services/camera_status.dart';
import '../services/lag_guard.dart';
import '../widgets/brand_badge.dart';
import '../widgets/live_clock.dart';
import '../widgets/live_video.dart';
import '../widgets/ptz_pad.dart';
import '../widgets/status_dot.dart';
import '../widgets/rec_badge.dart';

/// Una cámara en pantalla completa.
/// - Desliza a los lados para pasar a la cámara siguiente o anterior.
/// - Pellizca para hacer zoom. Doble toque para volver al tamaño normal.
/// - Toca para mostrar u ocultar los controles.
/// - Si la cámara es PTZ, aparece un joystick para moverla.
/// - Seguimiento: marca personas, animales y vehículos con cajas y puede
///   seguir a la persona acercando la imagen o moviendo la cámara PTZ.
class CameraViewScreen extends StatefulWidget {
  const CameraViewScreen({
    super.key,
    required this.cameras,
    required this.initialIndex,
    this.restoreSystemUi = true,
    this.store,
    this.initialFollow,
    this.initialStats = false,
  });

  /// Para pruebas: empieza con este seguimiento ya prendido.
  final FollowMode? initialFollow;

  /// Empieza mostrando "Datos del video".
  final bool initialStats;

  final List<CameraRef> cameras;
  final int initialIndex;

  /// Para guardar ajustes por cámara (por ejemplo, "no es PTZ").
  final AppStore? store;

  /// false cuando se abre desde el mosaico (que ya está en pantalla completa).
  final bool restoreSystemUi;

  @override
  State<CameraViewScreen> createState() => _CameraViewScreenState();
}

class _CameraViewScreenState extends State<CameraViewScreen> {
  late final PageController _pages = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  final _statuses = <int, LiveStatus>{};
  StreamQuality _quality = StreamQuality.main;
  bool _muted = true;
  bool _controls = true;
  bool _zoomed = false;
  Timer? _hideTimer;

  /// Resultado de revisar si cada cámara es PTZ (null = no lo es / aún no se sabe).
  final _ptz = <int, PtzSupport?>{};
  bool _ptzVisible = true;
  final _videoKeys = <int, GlobalKey<LiveVideoState>>{};
  bool _savingPhoto = false;

  // Seguimiento en vivo.
  FollowMode _follow = FollowMode.off;
  LiveTracker? _live;
  SubStreamFeed? _feed;
  PtzFollower? _ptzFollower;
  final _picker = TargetPicker();
  List<TrackedBox> _tracks = const [];
  TrackedBox? _target;
  double _aspect = 16 / 9;
  bool? _detector;

  /// Muestra los datos del video (atraso, decodificador, cuadros por segundo).
  late bool _stats = widget.initialStats;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _scheduleHide();
    _detectPtz(widget.initialIndex);
    Detector.instance.ready.then((ok) {
      if (mounted) setState(() => _detector = ok);
    });
    final follow = widget.initialFollow;
    if (follow != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setFollow(follow);
      });
    }
  }

  /// La HD se queda atrás una y otra vez (el teléfono o la red no dan):
  /// se pasa a SD, que llega al día, y se avisa.
  void _onHdStruggling() {
    if (!mounted || _quality != StreamQuality.main) return;
    setState(() => _quality = StreamQuality.sub);
    _snack('La HD venía con atraso en este teléfono o red: cambié a SD para verla al día. Toca SD para volver a HD.');
  }

  /// Vigilantes del video que se ve y del que se usa para detectar.
  List<LagGuard> _guards() => [
        if (_videoKeys[_index]?.currentState case final v?) v.guard,
        if (_feed?.guard case final g?) g,
      ];

  String _prefixOf(CameraRef c) => 'evt:${c.device.id}#${c.channel}#';

  /// Prende, cambia o apaga el seguimiento de la cámara que se está viendo.
  void _setFollow(FollowMode mode, {bool restoreHome = true}) {
    _live?.stop();
    _live = null;
    _feed?.dispose();
    _feed = null;
    _ptzFollower?.dispose(restore: restoreHome);
    _ptzFollower = null;
    _picker.reset();
    final ptz = _ptz[_index];
    if (mode == FollowMode.ptz && ptz == null) mode = FollowMode.boxes;
    setState(() {
      _follow = mode;
      _tracks = const [];
      _target = null;
    });
    if (mode == FollowMode.off) return;
    if (mode == FollowMode.ptz) {
      _ptzFollower = PtzFollower(ptz!, onCommand: (what, pan, tilt, zoom, ms) {
        _live?.note({'tipo': 'ptz', 'accion': what, 'pan': pan, 'tilt': tilt, 'zoom': zoom, 'ms': ms});
      });
      setState(() => _ptzVisible = false);
    }
    final index = _index;
    final cam = widget.cameras[index];
    // Se busca en la SD (liviana); mientras no llegue, en lo que se ve.
    final feed = SubStreamFeed(adapterFor(cam.device.brand).rtspUrl(cam.device, cam.channel, StreamQuality.sub));
    _feed = feed;
    feed.open();
    final live = LiveTracker(
      cameraPrefix: _prefixOf(cam),
      grab: () async => await feed.grab() ?? await _videoKeys[index]?.currentState?.rawFrame(),
      onUpdate: (tracks, frameAspect) {
        if (!mounted || _live == null || index != _index) return;
        // Las cajas van sobre el video que se ve (la SD puede tener otra proporción,
        // pero muestra lo mismo: las cajas en 0..1 calzan igual).
        final aspect = _videoKeys[index]?.currentState?.videoAspect ?? frameAspect;
        final target = _follow == FollowMode.zoom || _follow == FollowMode.ptz ? _picker.pick(tracks) : null;
        _ptzFollower?.update(target);
        setState(() {
          _tracks = tracks;
          _aspect = aspect;
          _target = target;
        });
      },
    );
    _live = live;
    live.note({'tipo': 'inicio', 'modo': mode.name, 'camara': widget.cameras[index].label});
    live.start();
  }

  Future<void> _followMenu() async {
    _hideTimer?.cancel();
    final ptz = _ptz[_index];
    final accent = Theme.of(context).colorScheme.primary;
    final choice = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget option(FollowMode m, IconData icon, String title, String text, {bool enabled = true}) => ListTile(
              enabled: enabled,
              leading: Icon(icon, color: _follow == m ? accent : null),
              title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(text),
              trailing: _follow == m ? Icon(Icons.check_circle_rounded, color: accent) : null,
              onTap: () => Navigator.of(ctx).pop(m),
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text('Seguimiento', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ),
                option(FollowMode.boxes, Icons.crop_free_rounded, 'Marcar',
                    'Cajas sobre personas, animales y vehículos que se mueven.'),
                option(FollowMode.zoom, Icons.zoom_in_rounded, 'Seguir con zoom',
                    'Acerca la imagen a la persona y la acompaña. Funciona en cualquier cámara.'),
                option(
                  FollowMode.ptz,
                  Icons.control_camera_rounded,
                  'Seguir moviendo la cámara',
                  ptz == null
                      ? 'Solo en cámaras PTZ (esta no se mueve).'
                      : 'Gira${ptz.zoom ? ' y hace zoom' : ''} para mantener a la persona al centro. '
                          'Al apagarlo vuelve a donde estaba.',
                  enabled: ptz != null,
                ),
                option(FollowMode.off, Icons.block_rounded, 'Apagado', 'Sin cajas ni seguimiento.'),
                const Divider(),
                ListTile(
                  leading: Icon(Icons.speed_rounded, color: _stats ? accent : null),
                  title: const Text('Ver datos del video', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Atraso, decodificador y cuadros por segundo, para revisar si va al día.'),
                  trailing: _stats ? Icon(Icons.check_circle_rounded, color: accent) : null,
                  onTap: () => Navigator.of(ctx).pop('datos'),
                ),
                ListTile(
                  leading: const Icon(Icons.outbox_rounded),
                  title: const Text('Enviar a revisión', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Foto de ahora y lo último que detectó, para mandárselo a Claude.'),
                  onTap: () => Navigator.of(ctx).pop('revision'),
                ),
              ],
            ),
          ),
        );
      },
    );
    _scheduleHide();
    if (!mounted) return;
    if (choice is FollowMode) {
      _setFollow(choice);
    } else if (choice == 'revision') {
      await _sendReview();
    } else if (choice == 'datos') {
      setState(() => _stats = !_stats);
    }
  }

  /// Foto actual + registro del seguimiento, en un .zip para compartir.
  Future<void> _sendReview() async {
    final camera = widget.cameras[_index];
    final photo = await _videoKeys[_index]?.currentState?.snapshot();
    final ptz = _ptz[_index];
    try {
      await shareReview('CamPro_revision_vivo_${reviewStamp()}', {
        if (photo != null) 'foto.jpg': photo,
        'registro.json': prettyJson({
          ...reviewHeader(),
          'camara': camera.label,
          'marca': camera.device.brand.name,
          'canal': camera.channel,
          'modo': _follow.name,
          if (ptz != null) 'ptz': {'giro': ptz.panTilt, 'zoom': ptz.zoom},
          'cajas_ahora': [
            for (final t in _tracks) {'l': t.label, 's': (t.score * 100).round(), 'b': t.box.toList(), 'movida': t.hasMoved},
          ],
          'video': [for (final g in _guards()) g.toJson()],
          'registro': _live?.log ?? const [],
        }),
      }, text: 'Revisión CamPro · ${camera.label}');
    } catch (_) {
      _snack('No se pudo armar el archivo para enviar.');
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// Guarda en la galería una foto del cuadro que se está viendo.
  Future<void> _takePhoto() async {
    if (_savingPhoto) return;
    _savingPhoto = true;
    try {
      final bytes = await _videoKeys[_index]?.currentState?.snapshot();
      if (bytes == null) {
        _snack('Espera a que se vea el video para tomar la foto.');
        return;
      }
      if (!await Gal.hasAccess()) await Gal.requestAccess();
      final camera = widget.cameras[_index];
      final now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final stamp = '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}';
      final safeName = camera.label.replaceAll(RegExp(r'[^\w]+'), '_');
      await Gal.putImageBytes(bytes, name: 'CamPro_${safeName}_$stamp');
      _snack('Foto guardada en la galería.');
    } catch (e) {
      _snack('No se pudo guardar la foto.');
    } finally {
      _savingPhoto = false;
    }
  }

  /// Foto en máxima resolución, con zoom, lupa y lectura de patentes.
  Future<void> _openHdPhoto() async {
    final fallback = await _videoKeys[_index]?.currentState?.snapshot();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PhotoHdScreen(store: widget.store, camera: widget.cameras[_index], fallback: fallback),
    ));
  }

  /// Menú del distintivo PTZ: permite marcar la cámara como fija.
  Future<void> _ptzMenu() async {
    final camera = widget.cameras[_index];
    final store = widget.store;
    final notPtz = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('¿Esta cámara no se mueve?',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              const Text(
                'Si es una cámara fija y el joystick no hace nada, márcala como "No es PTZ" '
                'y no volverá a aparecer. Lo puedes deshacer en Equipos → Herramientas → Cámaras.',
                style: TextStyle(height: 1.4),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: store == null ? null : () => Navigator.of(ctx).pop(true),
                  child: const Text('No es PTZ'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (notPtz != true || store == null) return;
    await store.setNoPtz(camera.device.id, camera.channel, true);
    if (!mounted) return;
    _ptz[_index]?.driver.stop();
    setState(() => _ptz[_index] = null);
    _snack('Listo: no se mostrará el joystick en ${camera.label}.');
  }

  void _detectPtz(int index) {
    if (_ptz.containsKey(index)) return;
    final camera = widget.cameras[index];
    PtzService.detect(camera.device, camera.channel).then((support) {
      if (mounted) setState(() => _ptz[index] = support);
    });
  }

  @override
  void dispose() {
    _live?.stop();
    _feed?.dispose();
    _ptzFollower?.dispose();
    _hideTimer?.cancel();
    _pages.dispose();
    if (widget.restoreSystemUi) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _scheduleHide();
  }

  void _touch(VoidCallback action) {
    action();
    _scheduleHide();
  }

  void _goTo(int delta) {
    final target = _index + delta;
    if (target < 0 || target >= widget.cameras.length) return;
    _pages.animateToPage(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final camera = widget.cameras[_index];
    final status = _statuses[_index] ?? LiveStatus.connecting;
    final count = widget.cameras.length;
    final ptz = _ptz[_index];
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PageView.builder(
            controller: _pages,
            // Deja lista la cámara de cada lado (en SD y sin sonido): al
            // deslizar, la siguiente ya está en vivo.
            allowImplicitScrolling: true,
            physics: _zoomed
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            itemCount: count,
            onPageChanged: (i) {
              final mode = _follow;
              setState(() {
                _index = i;
                _zoomed = false;
              });
              _detectPtz(i);
              // El seguimiento pasa a la cámara nueva (con PTZ solo si se mueve).
              if (mode != FollowMode.off) _setFollow(mode);
            },
            itemBuilder: (context, i) => _CameraPage(
              videoKey: _videoKeys.putIfAbsent(i, () => GlobalKey<LiveVideoState>()),
              camera: widget.cameras[i],
              quality: i == _index ? _quality : StreamQuality.sub,
              muted: i == _index ? _muted : true,
              tracks: i == _index && _follow != FollowMode.off
                  ? [
                      for (final t in _tracks)
                        t.id == _target?.id ? (TrackedBox(t.id, t.kind, 'Siguiendo', t.box, t.score)..hasMoved = t.hasMoved) : t,
                    ]
                  : null,
              aspect: _aspect,
              followBox: i == _index && _follow == FollowMode.zoom ? _target?.box : null,
              followActive: i == _index && _follow == FollowMode.zoom,
              onTap: _toggleControls,
              onZoomChanged: (z) {
                if (i == _index && z != _zoomed) setState(() => _zoomed = z);
              },
              onStatus: (s) {
                if (mounted) setState(() => _statuses[i] = s);
              },
              onStruggling: i == _index ? _onHdStruggling : null,
            ),
          ),

          // Datos del video (si se pidieron en el menú de seguimiento).
          if (_stats)
            Positioned(
              left: 8,
              top: 96,
              child: SafeArea(
                child: IgnorePointer(child: _StatsPanel(guards: _guards)),
              ),
            ),

          // Barra superior: volver, nombre, estado y reloj.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: _Fade(
              visible: _controls,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 12, 24),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_back, color: Colors.white),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        BrandBadge(brand: camera.device.brand, size: 28),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                camera.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              const LiveClock(
                                style: TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                              if (_follow != FollowMode.off && _tracks.isNotEmpty) ...[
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
                            tooltip: 'Seguimiento',
                            onPressed: _followMenu,
                            icon: Icon(
                              switch (_follow) {
                                FollowMode.off => Icons.person_search_outlined,
                                FollowMode.boxes => Icons.crop_free_rounded,
                                FollowMode.zoom => Icons.zoom_in_rounded,
                                FollowMode.ptz => Icons.control_camera_rounded,
                              },
                              color: _follow == FollowMode.off ? Colors.white : personColor,
                            ),
                          ),
                        RecBadge(
                          device: camera.recordingSource.device,
                          channel: camera.recordingSource.channel,
                        ),
                        const SizedBox(width: 8),
                        if (ptz != null) ...[
                          GestureDetector(
                            onTap: _ptzMenu,
                            child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'PTZ',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1,
                              ),
                            ),
                          ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        LiveBadge(status: status),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Barra inferior: anterior, calidad, sonido, siguiente.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _Fade(
              visible: _controls,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 24, 12, 8),
                    child: Row(
                      children: [
                        _ControlButton(
                          icon: Icons.chevron_left,
                          enabled: _index > 0,
                          onTap: () => _touch(() => _goTo(-1)),
                        ),
                        const Spacer(),
                        _ControlButton(
                          label: _quality == StreamQuality.main ? 'HD' : 'SD',
                          onTap: () => _touch(() => setState(() {
                                _quality = _quality == StreamQuality.main
                                    ? StreamQuality.sub
                                    : StreamQuality.main;
                              })),
                        ),
                        const SizedBox(width: 8),
                        _ControlButton(
                          icon: _muted ? Icons.volume_off : Icons.volume_up,
                          onTap: () => _touch(() => setState(() => _muted = !_muted)),
                        ),
                        if (ptz != null) ...[
                          const SizedBox(width: 8),
                          _ControlButton(
                            icon: Icons.open_with,
                            highlighted: _ptzVisible,
                            onTap: () => _touch(() => setState(() => _ptzVisible = !_ptzVisible)),
                          ),
                        ],
                        const SizedBox(width: 8),
                        _ControlButton(
                          icon: Icons.photo_camera_outlined,
                          onTap: () => _touch(_takePhoto),
                        ),
                        const SizedBox(width: 8),
                        _ControlButton(
                          icon: Icons.hd_outlined,
                          onTap: () => _touch(_openHdPhoto),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${_index + 1} / $count',
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        const Spacer(),
                        _ControlButton(
                          icon: Icons.chevron_right,
                          enabled: _index < count - 1,
                          onTap: () => _touch(() => _goTo(1)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Joystick PTZ: solo si la cámara se puede mover.
          if (ptz != null && _ptzVisible)
            Positioned(
              left: landscape ? null : 0,
              right: landscape ? 24 : 0,
              bottom: landscape ? 80 : 110,
              child: SafeArea(
                top: false,
                child: Center(
                  child: PtzPad(
                    key: ValueKey('ptz-$_index'),
                    support: ptz,
                    size: landscape ? 132 : 150,
                    onInteract: () {
                      _scheduleHide();
                      // Si la persona mueve el joystick, manda ella: el seguimiento PTZ se pausa.
                      if (_follow == FollowMode.ptz) {
                        _setFollow(FollowMode.boxes, restoreHome: false);
                        _snack('Seguimiento con PTZ en pausa (usaste el joystick).');
                      }
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Una página: video con zoom.
class _CameraPage extends StatefulWidget {
  const _CameraPage({
    required this.videoKey,
    required this.camera,
    required this.quality,
    required this.muted,
    required this.onTap,
    required this.onZoomChanged,
    required this.onStatus,
    this.tracks,
    this.aspect = 16 / 9,
    this.followBox,
    this.followActive = false,
    this.onStruggling,
  });

  final VoidCallback? onStruggling;
  final GlobalKey<LiveVideoState> videoKey;
  final CameraRef camera;
  final StreamQuality quality;
  final bool muted;

  /// Cajas a dibujar (null = seguimiento apagado).
  final List<TrackedBox>? tracks;
  final double aspect;

  /// Persona a seguir con zoom digital (null = no se ve ahora).
  final Box? followBox;
  final bool followActive;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomChanged;
  final ValueChanged<LiveStatus> onStatus;

  @override
  State<_CameraPage> createState() => _CameraPageState();
}

class _CameraPageState extends State<_CameraPage> with SingleTickerProviderStateMixin {
  final _zoom = TransformationController();
  bool _zoomed = false;

  // Zoom digital que sigue a la persona.
  Ticker? _ticker;
  Duration _lastTick = Duration.zero;
  Size _view = Size.zero;
  ({double scale, double tx, double ty}) _cur = (scale: 1, tx: 0, ty: 0);
  ({double scale, double tx, double ty})? _goal;
  DateTime _goalAt = DateTime(0);
  DateTime _userUntil = DateTime(0);

  @override
  void initState() {
    super.initState();
    _zoom.addListener(_onZoom);
  }

  @override
  void didUpdateWidget(_CameraPage old) {
    super.didUpdateWidget(old);
    final box = widget.followBox;
    if (box != null && _view != Size.zero) {
      _goal = followTransform(box, _view, widget.aspect);
      _goalAt = DateTime.now();
    }
    final ticker = _ticker ??= createTicker(_tick);
    if ((widget.followActive || old.followActive) && !ticker.isActive) {
      final m = _zoom.value.storage;
      _cur = (scale: m[0], tx: m[12], ty: m[13]);
      _lastTick = Duration.zero;
      ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    if (DateTime.now().isBefore(_userUntil)) {
      _lastTick = elapsed;
      return;
    }
    final dt = _lastTick == Duration.zero ? 0.016 : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    // Se mantiene un momento en el último lugar si la persona se pierde; luego vuelve.
    final hold = widget.followActive && _goal != null && DateTime.now().difference(_goalAt) < const Duration(milliseconds: 2500);
    final goal = hold ? _goal! : (scale: 1.0, tx: 0.0, ty: 0.0);
    final k = 1 - math.exp(-dt / 0.45);
    _cur = (
      scale: _cur.scale + (goal.scale - _cur.scale) * k,
      tx: _cur.tx + (goal.tx - _cur.tx) * k,
      ty: _cur.ty + (goal.ty - _cur.ty) * k,
    );
    final done = !widget.followActive && (_cur.scale - 1).abs() < 0.005 && _cur.tx.abs() < 0.5 && _cur.ty.abs() < 0.5;
    if (done) _cur = (scale: 1, tx: 0, ty: 0);
    _zoom.value = Matrix4(_cur.scale, 0, 0, 0, 0, _cur.scale, 0, 0, 0, 0, 1, 0, _cur.tx, _cur.ty, 0, 1);
    if (done) _ticker?.stop();
  }

  void _onZoom() {
    final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _zoomed) {
      setState(() => _zoomed = zoomed);
      widget.onZoomChanged(zoomed);
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _zoom.removeListener(_onZoom);
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camera = widget.camera;
    final url = adapterFor(camera.device.brand)
        .rtspUrl(camera.device, camera.channel, widget.quality);
    final nvr = camera.recordedBy;
    final fallback = nvr != null
        ? adapterFor(nvr.device.brand).rtspUrl(nvr.device, nvr.channel, widget.quality)
        : widget.quality == StreamQuality.main
            ? adapterFor(camera.device.brand).rtspUrl(camera.device, camera.channel, StreamQuality.sub)
            : null;

    final tracks = widget.tracks;
    return GestureDetector(
      onTap: widget.onTap,
      onDoubleTap: () {
        _zoom.value = Matrix4.identity();
        _cur = (scale: 1, tx: 0, ty: 0);
      },
      child: LayoutBuilder(builder: (context, box) {
        _view = Size(box.maxWidth, box.maxHeight);
        return InteractiveViewer(
        transformationController: _zoom,
        minScale: 1,
        maxScale: 6,
        panEnabled: _zoomed,
        // Si la persona hace zoom con los dedos, el seguimiento espera.
        onInteractionStart: (_) => _userUntil = DateTime.now().add(const Duration(seconds: 4)),
        onInteractionEnd: (_) {
          final m = _zoom.value.storage;
          _cur = (scale: m[0], tx: m[12], ty: m[13]);
          _userUntil = DateTime.now().add(const Duration(seconds: 4));
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            LiveVideo(
          key: widget.videoKey,
          url: url,
          fallbackUrl: fallback,
          // La imagen SD del mosaico aparece al instante mientras carga la HD.
          previewUrl: widget.quality == StreamQuality.main
              ? adapterFor(camera.device.brand).rtspUrl(camera.device, camera.channel, StreamQuality.sub)
              : null,
          cacheKey: '${camera.device.id}#${camera.channel}',
          fit: BoxFit.contain,
          muted: widget.muted,
          compact: false,
          onStatus: widget.onStatus,
          onStruggling: widget.onStruggling,
        ),
            if (tracks != null)
              IgnorePointer(child: TrackingOverlay(tracks: tracks, videoAspect: widget.aspect)),
          ],
        ),
      );
      }),
    );
  }
}

class _Fade extends StatelessWidget {
  const _Fade({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: child,
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    this.icon,
    this.label,
    required this.onTap,
    this.enabled = true,
    this.highlighted = false,
  });

  final IconData? icon;
  final String? label;
  final VoidCallback onTap;
  final bool enabled;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final color = highlighted ? Colors.black : (enabled ? Colors.white : Colors.white24);
    return Material(
      color: highlighted ? accent : Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 44,
          height: 40,
          child: Center(
            child: icon != null
                ? Icon(icon, color: color)
                : Text(
                    label ?? '',
                    style: TextStyle(color: color, fontWeight: FontWeight.w800),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Datos del video en vivo, para ver si va al día.
class _StatsPanel extends StatefulWidget {
  const _StatsPanel({required this.guards});

  final List<LagGuard> Function() guards;

  @override
  State<_StatsPanel> createState() => _StatsPanelState();
}

class _StatsPanelState extends State<_StatsPanel> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static String _num(String? v, {int digits = 0}) {
    final d = double.tryParse(v ?? '');
    return d == null ? '–' : d.toStringAsFixed(digits);
  }

  @override
  Widget build(BuildContext context) {
    final guards = widget.guards();
    const small = TextStyle(color: Colors.white70, fontSize: 11, height: 1.35);
    return Container(
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (guards.isEmpty) const Text('Esperando video…', style: small),
          for (final g in guards) ...[
            Builder(builder: (context) {
              final lag = g.policy.lag;
              final color = lag < 0.5
                  ? const Color(0xFF4ADE80)
                  : lag < 1.5
                      ? const Color(0xFFFBBF24)
                      : const Color(0xFFF87171);
              final w = g.player.state.width ?? 0, h = g.player.state.height ?? 0;
              final hw = g.info['hwdec-current'];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '${g.name}  ', style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
                      TextSpan(text: 'atraso ${lag.toStringAsFixed(1)} s', style: TextStyle(fontWeight: FontWeight.w800, color: color)),
                      if (g.policy.speed > 1) TextSpan(text: '  ⏩ ${g.policy.speed}×', style: const TextStyle(color: Colors.white)),
                    ]),
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  Text(
                    '${w}×$h · ${g.info['video-codec']?.split(' ').first ?? '–'} · '
                    '${hw == null || hw.isEmpty || hw == 'no' ? 'decodifica el procesador' : 'decodifica el chip ($hw)'}',
                    style: small,
                  ),
                  Text(
                    '${_num(g.info['estimated-vf-fps'])} cuadros/s · perdidos ${g.info['frame-drop-count'] ?? '–'}'
                    ' · saltos ${g.policy.jumps} · reconexiones ${g.policy.reconnects}'
                    ' · peor ${g.policy.worst.toStringAsFixed(1)} s',
                    style: small,
                  ),
                ],
              );
            }),
            if (g != guards.last) const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}
