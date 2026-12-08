import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/device.dart';
import '../theme.dart';
import 'day_summary.dart';

/// Ver lo grabado desde un momento, con saltos de 30 s y foto.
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
    });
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
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controls = false);
    });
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
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 6,
                child: Video(controller: _controller, fit: BoxFit.contain, controls: NoVideoControls),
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
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(widget.camera.label,
                                    style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                                Text('Grabación · $date', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                              ],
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
                        child: Row(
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
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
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

