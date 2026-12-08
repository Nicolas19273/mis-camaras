import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/device.dart';
import '../services/app_store.dart';
import '../theme.dart';
import '../widgets/ui_kit.dart';
import 'plate_ocr.dart';
import 'plates_screen.dart';
import 'snapshot.dart';

/// Foto en la máxima resolución de la cámara, con zoom y lupa.
class PhotoHdScreen extends StatefulWidget {
  const PhotoHdScreen({super.key, required this.store, required this.camera, this.fallback});

  /// null cuando se abre sin cliente (no se pueden registrar patentes).
  final AppStore? store;
  final CameraRef camera;

  /// Cuadro del video, por si la cámara no entrega su foto HD.
  final Uint8List? fallback;

  @override
  State<PhotoHdScreen> createState() => _PhotoHdScreenState();
}

class _PhotoHdScreenState extends State<PhotoHdScreen> {
  Uint8List? _bytes;
  bool _loading = true;
  bool _fromVideo = false;
  String? _size;
  DateTime _taken = DateTime.now();
  final _zoom = TransformationController();

  /// Dónde está el dedo de la lupa (null = sin lupa).
  Offset? _loupe;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _fromVideo = false;
    });
    var bytes = await HdSnapshot.fetch(widget.camera);
    var fromVideo = false;
    if (bytes == null && widget.fallback != null) {
      bytes = widget.fallback;
      fromVideo = true;
    }
    String? size;
    if (bytes != null) {
      try {
        final img = await decodeImageFromList(bytes);
        size = '${img.width}×${img.height}';
        img.dispose();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _fromVideo = fromVideo;
      _size = size;
      _taken = DateTime.now();
      _loading = false;
    });
    if (bytes != null) HapticFeedback.lightImpact();
  }

  String get _stamp {
    final t = _taken;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  String get _fileStamp {
    final t = _taken;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  /// La foto con una franja abajo: cámara, cliente, fecha y hora (PNG).
  Future<Uint8List?> _stamped() async {
    final bytes = _bytes;
    if (bytes == null) return null;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final img = (await codec.getNextFrame()).image;
      final w = img.width.toDouble();
      final h = img.height.toDouble();
      final band = (h * 0.06).clamp(28.0, 120.0);
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.drawImage(img, Offset.zero, Paint());
      c.drawRect(Rect.fromLTWH(0, h - band, w, band), Paint()..color = const Color(0xB3000000));
      final text = '${widget.camera.label} · ${widget.store?.activeProfile?.name ?? ''} · $_stamp';
      final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: band * 0.45, maxLines: 1, ellipsis: '…'))
        ..pushStyle(ui.TextStyle(color: const Color(0xFFFFFFFF), fontWeight: FontWeight.w700))
        ..addText(text);
      final para = pb.build()..layout(ui.ParagraphConstraints(width: w - band));
      c.drawParagraph(para, Offset(band / 2, h - band + (band - para.height) / 2));
      final out = await rec.endRecording().toImage(img.width, img.height);
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      out.dispose();
      return data?.buffer.asUint8List();
    } catch (_) {
      return bytes;
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final data = await _stamped();
      if (data == null) return;
      if (!await Gal.hasAccess()) await Gal.requestAccess();
      final name = widget.camera.label.replaceAll(RegExp(r'[^\w]+'), '_');
      await Gal.putImageBytes(data, name: 'CamPro_HD_${name}_$_fileStamp');
      _snack('Foto HD guardada en la galería');
    } catch (_) {
      _snack('No se pudo guardar la foto.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final data = await _stamped();
      if (data == null) return;
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/CamPro_HD_$_fileStamp.png');
      await f.writeAsBytes(data);
      await Share.shareXFiles([XFile(f.path)], text: '${widget.camera.label} · $_stamp');
    } catch (_) {
      _snack('No se pudo compartir.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readPlates() async {
    final bytes = _bytes;
    if (bytes == null || _busy) return;
    setState(() => _busy = true);
    List<PlateHit> hits = const [];
    try {
      hits = await PlateOcr.read(bytes);
    } catch (_) {}
    final crops = <String, Uint8List?>{};
    for (final h in hits) {
      crops[h.plate] = await PlateOcr.crop(bytes, h.box);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final store = widget.store;
    final hasClient = store?.activeProfile != null;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                hits.isEmpty ? 'No encontré patentes' : plural2(hits.length),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              if (hits.isEmpty)
                const Text(
                  'La lectura usa la foto completa: funciona mejor si la patente se ve grande y derecha. '
                  'Prueba con una cámara más cerca de la entrada o de día.',
                  style: TextStyle(color: AppColors.textMuted, height: 1.4),
                ),
              for (final h in hits)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: GlowCard(
                    color: const Color(0xFFFFB020),
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        if (crops[h.plate] != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.memory(crops[h.plate]!, width: 96, height: 60, fit: BoxFit.cover),
                          ),
                        const SizedBox(width: 10),
                        Expanded(child: Align(alignment: Alignment.centerLeft, child: PlateBadge(plate: h.plate, size: 0.9))),
                        IconButton(
                          tooltip: 'Copiar',
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: h.plate));
                            Navigator.of(ctx).pop();
                            _snack('${h.plate} copiada');
                          },
                          icon: const Icon(Icons.copy_rounded),
                        ),
                        if (hasClient && store != null)
                          IconButton.filledTonal(
                            tooltip: 'Registrar',
                            onPressed: () async {
                              Navigator.of(ctx).pop();
                              await registerPlate(context, store, h.plate, widget.camera.label, photo: crops[h.plate]);
                            },
                            icon: const Icon(Icons.bookmark_add_outlined),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String plural2(int n) => n == 1 ? '1 patente encontrada' : '$n patentes encontradas';

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final bytes = _bytes;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: _loading
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PulseIcon(icon: Icons.hd_rounded, color: accent, size: 120),
                        const Text('Pidiendo la foto en máxima resolución…', style: TextStyle(color: AppColors.textMuted)),
                      ],
                    ),
                  )
                : bytes == null
                    ? const Center(
                        child: EmptyState(
                          icon: Icons.no_photography_outlined,
                          title: 'No llegó la foto',
                          text: 'La cámara no respondió. Revisa que esté en esta red y vuelve a intentar.',
                        ),
                      )
                    : GestureDetector(
                        onLongPressStart: (d) => setState(() => _loupe = d.localPosition),
                        onLongPressMoveUpdate: (d) => setState(() => _loupe = d.localPosition),
                        onLongPressEnd: (_) => setState(() => _loupe = null),
                        onDoubleTap: () => _zoom.value = Matrix4.identity(),
                        child: InteractiveViewer(
                          transformationController: _zoom,
                          minScale: 1,
                          maxScale: 12,
                          child: Center(
                            child: Image.memory(bytes, fit: BoxFit.contain, filterQuality: FilterQuality.high, gaplessPlayback: true),
                          ),
                        ),
                      ),
          ),
          // Lupa: se ve arriba del dedo y agranda lo que está debajo.
          if (_loupe != null)
            Positioned(
              left: _loupe!.dx - 80,
              top: _loupe!.dy - 80 - 110,
              child: RawMagnifier(
                size: const Size(160, 160),
                magnificationScale: 3,
                focalPointOffset: const Offset(0, 110),
                decoration: MagnifierDecoration(
                  shape: CircleBorder(side: BorderSide(color: accent, width: 3)),
                  shadows: const [BoxShadow(color: Colors.black54, blurRadius: 16)],
                ),
              ),
            ),
          // Barra de arriba.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black87, Colors.transparent]),
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 12, 18),
                  child: Row(
                    children: [
                      const BackButton(color: Colors.white),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.camera.label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white)),
                            Text(
                              [_stamp, if (_size != null) _size!, if (_fromVideo) 'cuadro del video'].join(' · '),
                              style: const TextStyle(fontSize: 12, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      if (!_loading)
                        IconButton(
                          tooltip: 'Otra foto',
                          onPressed: _load,
                          icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Acciones abajo.
          if (bytes != null && !_loading)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Colors.black87, Colors.transparent]),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 24, 12, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Pellizca para hacer zoom · mantén presionado para la lupa',
                            style: TextStyle(color: Colors.white60, fontSize: 12)),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _RoundAction(icon: Icons.download_rounded, label: 'Guardar', onTap: _busy ? null : _save),
                            _RoundAction(icon: Icons.share_rounded, label: 'Compartir', onTap: _busy ? null : _share),
                            _RoundAction(
                              icon: Icons.directions_car_filled_outlined,
                              label: 'Patente',
                              color: const Color(0xFFFFB020),
                              onTap: _busy ? null : _readPlates,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (_busy) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 3)),
        ],
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({required this.icon, required this.label, required this.onTap, this.color});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Colors.white;
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.withValues(alpha: 0.16),
                  border: Border.all(color: c.withValues(alpha: 0.5)),
                ),
                child: Icon(icon, color: c),
              ),
              const SizedBox(height: 4),
              Text(label, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

