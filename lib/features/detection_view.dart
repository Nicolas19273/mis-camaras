import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../widgets/ui_kit.dart';
import 'detection.dart';

const personColor = Color(0xFF38BDF8);
const animalColor = Color(0xFFFF9F43);
const vehicleColor = Color(0xFFF472B6);

Color colorOf(DetKind k) => switch (k) {
      DetKind.person => personColor,
      DetKind.animal => animalColor,
      DetKind.vehicle => vehicleColor,
    };

IconData iconOf(DetKind k) => switch (k) {
      DetKind.person => Icons.person_rounded,
      DetKind.animal => Icons.pets_rounded,
      DetKind.vehicle => Icons.directions_car_rounded,
    };

/// Una caja para dibujar.
class BoxMark {
  const BoxMark(this.box, this.kind, this.label, this.score);

  final Box box;
  final DetKind kind;
  final String label;
  final double score;
}

/// Pinta cajas con brillo, esquinas marcadas y su etiqueta.
class BoxesPainter extends CustomPainter {
  BoxesPainter(this.marks, {this.progress = 1, this.showScore = true});

  final List<BoxMark> marks;

  /// 0 a 1: aparición (las cajas crecen desde el centro).
  final double progress;
  final bool showScore;

  @override
  void paint(Canvas canvas, Size size) {
    for (final m in marks) {
      final c = colorOf(m.kind);
      var r = Rect.fromLTRB(m.box.l * size.width, m.box.t * size.height, m.box.r * size.width, m.box.b * size.height);
      if (progress < 1) {
        final s = 0.6 + 0.4 * progress;
        r = Rect.fromCenter(center: r.center, width: r.width * s, height: r.height * s);
      }
      final a = progress.clamp(0.0, 1.0);
      final rr = RRect.fromRectAndRadius(r, const Radius.circular(6));
      canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..color = c.withValues(alpha: 0.28 * a)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
      canvas.drawRRect(rr, Paint()..color = c.withValues(alpha: 0.08 * a));
      canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = c.withValues(alpha: 0.9 * a),
      );
      // Esquinas gruesas.
      final k = min(14.0, min(r.width, r.height) * 0.3);
      final corner = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round
        ..color = c.withValues(alpha: a);
      for (final (p, dx, dy) in [
        (r.topLeft, 1.0, 1.0),
        (r.topRight, -1.0, 1.0),
        (r.bottomLeft, 1.0, -1.0),
        (r.bottomRight, -1.0, -1.0),
      ]) {
        canvas.drawLine(p, p + Offset(k * dx, 0), corner);
        canvas.drawLine(p, p + Offset(0, k * dy), corner);
      }
      // Etiqueta.
      final text = showScore ? '${m.label} ${(m.score * 100).round()}%' : m.label;
      final tp = TextPainter(
        text: TextSpan(text: text, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
        textDirection: TextDirection.ltr,
      )..layout();
      final w = tp.width + 10;
      const h = 17.0;
      var top = r.top - h - 3;
      if (top < 0) top = r.top + 3;
      var left = r.left;
      if (left + w > size.width) left = size.width - w;
      final chip = RRect.fromRectAndRadius(Rect.fromLTWH(max(0, left), top, w, h), const Radius.circular(5));
      canvas.drawRRect(chip, Paint()..color = c.withValues(alpha: 0.92 * a));
      tp.paint(canvas, Offset(max(0, left) + 5, top + (h - tp.height) / 2));
    }
  }

  @override
  bool shouldRepaint(BoxesPainter old) => old.marks != marks || old.progress != progress;
}

/// Foto de un movimiento con las cajas de lo que se vio.
class DetectionImage extends StatelessWidget {
  const DetectionImage({super.key, required this.bytes, required this.finding, this.radius = 14});

  final Uint8List bytes;
  final Finding finding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final marks = [for (final d in finding.items) BoxMark(d.box, d.kind, d.label, d.score)];
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: AspectRatio(
        aspectRatio: finding.aspect,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(bytes, fit: BoxFit.fill, gaplessPlayback: true, cacheWidth: 900),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.0, end: 1.0),
              duration: const Duration(milliseconds: 650),
              curve: Curves.easeOutBack,
              builder: (context, v, _) => CustomPaint(painter: BoxesPainter(marks, progress: v)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pastillas "2 personas · 1 animal".
class FindingPills extends StatelessWidget {
  const FindingPills({super.key, required this.finding});

  final Finding finding;

  @override
  Widget build(BuildContext context) {
    final counts = <String, (DetKind, int)>{};
    for (final d in finding.items) {
      final c = counts[d.label];
      counts[d.label] = (d.kind, (c?.$2 ?? 0) + 1);
    }
    final keys = counts.keys.toList()..sort(compareLabels);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final k in keys)
          Pill(icon: iconOf(counts[k]!.$1), text: countLabel(k, counts[k]!.$2), color: colorOf(counts[k]!.$1)),
      ],
    );
  }
}

/// Cajas que siguen a cada persona o animal sobre el video: entre una
/// detección y la siguiente se deslizan suavemente.
class TrackingOverlay extends StatefulWidget {
  const TrackingOverlay({super.key, required this.tracks, required this.videoAspect});

  final List<TrackedBox> tracks;
  final double videoAspect;

  @override
  State<TrackingOverlay> createState() => _TrackingOverlayState();
}

class _TrackingOverlayState extends State<TrackingOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  Map<int, BoxMark> _from = {};
  Map<int, BoxMark> _to = {};

  @override
  void initState() {
    super.initState();
    _to = _marks(widget.tracks);
    _from = _to;
    _anim.value = 1;
  }

  Map<int, BoxMark> _marks(List<TrackedBox> t) => {for (final x in t) x.id: BoxMark(x.box, x.kind, x.label, x.score)};

  @override
  void didUpdateWidget(TrackingOverlay old) {
    super.didUpdateWidget(old);
    if (!identical(old.tracks, widget.tracks)) {
      _from = _current();
      _to = _marks(widget.tracks);
      _anim.forward(from: 0);
    }
  }

  Map<int, BoxMark> _current() {
    final v = Curves.easeOut.transform(_anim.value);
    return {
      for (final e in _to.entries)
        e.key: _from[e.key] == null ? e.value : BoxMark(_from[e.key]!.box.lerp(e.value.box, v), e.value.kind, e.value.label, e.value.score),
    };
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      // El video se ve completo (contain): las cajas van sobre ese rectángulo.
      final bw = box.maxWidth;
      final bh = box.maxHeight;
      var w = bw;
      var h = bw / widget.videoAspect;
      if (h > bh) {
        h = bh;
        w = bh * widget.videoAspect;
      }
      return Center(
        child: SizedBox(
          width: w,
          height: h,
          child: AnimatedBuilder(
            animation: _anim,
            builder: (context, _) {
              final marks = _current().values.toList();
              final appear = {for (final e in _to.keys) e: _from.containsKey(e) ? 1.0 : _anim.value};
              return CustomPaint(
                painter: BoxesPainter(
                  marks,
                  progress: appear.values.isEmpty ? 1 : appear.values.reduce(min).clamp(0.3, 1.0),
                  showScore: false,
                ),
              );
            },
          ),
        ),
      );
    });
  }
}
