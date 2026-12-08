import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';
import 'ui_kit.dart';

/// Encabezado de cada herramienta, como los pasos de la guía: dibujo animado,
/// título grande y explicación corta.
class HeroHeader extends StatelessWidget {
  const HeroHeader({super.key, required this.art, required this.title, this.subtitle, this.trailing});

  final Widget art;
  final String title;
  final String? subtitle;

  /// Algo debajo del texto (botón, chips...).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FadeSlideIn(child: art),
        const SizedBox(height: 8),
        FadeSlideIn(
          delay: 90,
          child: Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, height: 1.2)),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          FadeSlideIn(
            delay: 150,
            child: Text(subtitle!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted, height: 1.4)),
          ),
        ],
        if (trailing != null) ...[
          const SizedBox(height: 12),
          FadeSlideIn(delay: 200, child: trailing!),
        ],
      ],
    );
  }
}

mixin _Loop<T extends StatefulWidget> on State<T>, SingleTickerProviderStateMixin<T> {
  late final AnimationController loop;
  Duration get period => const Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    loop = AnimationController(vsync: this, duration: period)..repeat();
  }

  @override
  void dispose() {
    loop.dispose();
    super.dispose();
  }
}

// --- Radar (buscar en la red) -------------------------------------------------------

/// Radar que barre mientras busca; los equipos encontrados aparecen como puntos.
class ScanRadar extends StatefulWidget {
  const ScanRadar({super.key, required this.color, required this.active, this.found = 0, this.size = 170});

  final Color color;
  final bool active;
  final int found;
  final double size;

  @override
  State<ScanRadar> createState() => _ScanRadarState();
}

class _ScanRadarState extends State<ScanRadar> with SingleTickerProviderStateMixin, _Loop {
  @override
  Duration get period => const Duration(milliseconds: 2200);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.size,
      child: Center(
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: AnimatedBuilder(
            animation: loop,
            builder: (context, _) => CustomPaint(
              painter: _RadarPainter(
                color: widget.color,
                t: loop.value,
                active: widget.active,
                found: widget.found,
              ),
              child: Center(
                child: Container(
                  width: widget.size * 0.28,
                  height: widget.size * 0.28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.surfaceHigh,
                    border: Border.all(color: widget.color.withValues(alpha: 0.6)),
                    boxShadow: [BoxShadow(color: widget.color.withValues(alpha: 0.3), blurRadius: 18)],
                  ),
                  child: Icon(Icons.wifi_find_rounded, color: widget.color, size: widget.size * 0.14),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({required this.color, required this.t, required this.active, required this.found});

  final Color color;
  final double t;
  final bool active;
  final int found;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = color.withValues(alpha: 0.22);
    for (final f in [0.45, 0.72, 1.0]) {
      canvas.drawCircle(c, r * f - 1, ring);
    }
    canvas.drawLine(Offset(c.dx - r, c.dy), Offset(c.dx + r, c.dy), ring);
    canvas.drawLine(Offset(c.dx, c.dy - r), Offset(c.dx, c.dy + r), ring);
    if (active) {
      final angle = t * 2 * pi;
      final sweep = Paint()
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: 2 * pi,
          colors: [color.withValues(alpha: 0), color.withValues(alpha: 0.0), color.withValues(alpha: 0.45)],
          stops: const [0, 0.75, 1],
          transform: GradientRotation(angle - 2 * pi),
        ).createShader(Rect.fromCircle(center: c, radius: r));
      canvas.drawCircle(c, r - 1, sweep);
      final line = Paint()
        ..color = color
        ..strokeWidth = 2;
      canvas.drawLine(c, c + Offset(cos(angle), sin(angle)) * (r - 1), line);
    }
    // Puntos: uno por equipo encontrado (posiciones fijas pseudoaleatorias).
    final rnd = Random(7);
    final dot = Paint()..color = color;
    final glow = Paint()
      ..color = color.withValues(alpha: 0.4)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    for (var i = 0; i < min(found, 14); i++) {
      final a = rnd.nextDouble() * 2 * pi;
      final d = r * (0.38 + rnd.nextDouble() * 0.55);
      final p = c + Offset(cos(a), sin(a)) * d;
      canvas.drawCircle(p, 6, glow);
      canvas.drawCircle(p, 3.2, dot);
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) => old.t != t || old.found != found || old.active != active || old.color != color;
}

// --- Anillo de salud (chequeo general) --------------------------------------------

/// Anillo que se llena hasta [value] (0 a 1), con el texto al centro.
class HealthRing extends StatefulWidget {
  const HealthRing({super.key, required this.value, required this.color, required this.label, this.busy = false, this.size = 170});

  final double value;
  final Color color;
  final String label;
  final bool busy;
  final double size;

  @override
  State<HealthRing> createState() => _HealthRingState();
}

class _HealthRingState extends State<HealthRing> with SingleTickerProviderStateMixin, _Loop {
  @override
  Duration get period => const Duration(milliseconds: 1400);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.size,
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: widget.value.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => AnimatedBuilder(
            animation: loop,
            builder: (context, _) => SizedBox(
              width: widget.size,
              height: widget.size,
              child: CustomPaint(
                painter: _RingPainter(value: v, color: widget.color, spin: widget.busy ? loop.value : null),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.busy ? '…' : '${(v * 100).round()}%',
                        style: TextStyle(fontSize: widget.size * 0.2, fontWeight: FontWeight.w900, color: widget.color, height: 1),
                      ),
                      const SizedBox(height: 4),
                      Text(widget.label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.value, required this.color, this.spin});

  final double value;
  final Color color;
  final double? spin;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 10;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 12
        ..color = AppColors.surfaceHigh,
    );
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: 0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: [color.withValues(alpha: 0.6), color],
        transform: const GradientRotation(-pi / 2),
      ).createShader(rect);
    if (spin != null) {
      final start = spin! * 2 * pi - pi / 2;
      canvas.drawArc(rect, start, pi * 0.6, false, glow);
      canvas.drawArc(rect, start, pi * 0.6, false, arc);
    } else if (value > 0) {
      canvas.drawArc(rect, -pi / 2, 2 * pi * value, false, glow);
      canvas.drawArc(rect, -pi / 2, 2 * pi * value, false, arc);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.spin != spin || old.color != color;
}

// --- REC que late (grabación) ------------------------------------------------------

class RecPulse extends StatefulWidget {
  const RecPulse({super.key, required this.recording, this.label, this.size = 160});

  final bool recording;
  final String? label;
  final double size;

  @override
  State<RecPulse> createState() => _RecPulseState();
}

class _RecPulseState extends State<RecPulse> with SingleTickerProviderStateMixin, _Loop {
  @override
  Duration get period => const Duration(milliseconds: 1600);

  @override
  Widget build(BuildContext context) {
    final c = widget.recording ? AppColors.danger : AppColors.textMuted;
    final s = widget.size;
    return SizedBox(
      height: s,
      child: Center(
        child: AnimatedBuilder(
          animation: loop,
          builder: (context, _) {
            final t = loop.value;
            final beat = widget.recording ? (0.5 + 0.5 * sin(t * 2 * pi)) : 0.0;
            return Stack(
              alignment: Alignment.center,
              children: [
                if (widget.recording)
                  for (final phase in [0.0, 0.5])
                    Builder(builder: (context) {
                      final p = (t + phase) % 1;
                      return Container(
                        width: s * (0.45 + 0.55 * p),
                        height: s * (0.45 + 0.55 * p),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: c.withValues(alpha: 0.4 * (1 - p)), width: 2),
                        ),
                      );
                    }),
                Container(
                  width: s * 0.5,
                  height: s * 0.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: c.withValues(alpha: 0.14),
                    border: Border.all(color: c.withValues(alpha: 0.6), width: 2),
                    boxShadow: [BoxShadow(color: c.withValues(alpha: 0.25 + 0.25 * beat), blurRadius: 16 + 14 * beat)],
                  ),
                  padding: EdgeInsets.all(s * 0.07),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: s * (0.12 + 0.02 * beat),
                        height: s * (0.12 + 0.02 * beat),
                        decoration: BoxDecoration(shape: BoxShape.circle, color: c),
                      ),
                      const SizedBox(height: 6),
                      Text(widget.label ?? (widget.recording ? 'REC' : 'SIN GRABAR'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c, fontWeight: FontWeight.w900, fontSize: s * 0.075, letterSpacing: 1.5)),
                    ],
                  ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// --- Diagrama de enlace (cámara ↔ grabador, teléfono ↔ equipo) -----------------

class LinkNode {
  const LinkNode(this.icon, this.label);
  final IconData icon;
  final String label;
}

/// Nodos en fila con datos que viajan entre ellos. Con [broken], el enlace
/// del medio aparece cortado (en rojo, con una X).
class LinkDiagram extends StatefulWidget {
  const LinkDiagram({super.key, required this.nodes, required this.color, this.broken = false, this.height = 150});

  final List<LinkNode> nodes;
  final Color color;
  final bool broken;
  final double height;

  @override
  State<LinkDiagram> createState() => _LinkDiagramState();
}

class _LinkDiagramState extends State<LinkDiagram> with SingleTickerProviderStateMixin, _Loop {
  @override
  Widget build(BuildContext context) {
    final n = widget.nodes.length;
    final c = widget.color;
    return SizedBox(
      height: widget.height,
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        double x(int i) => n == 1 ? w / 2 : w * (0.14 + 0.72 * i / (n - 1));
        final y = widget.height * 0.42;
        return Stack(
          children: [
            Positioned.fill(
              child: AnimatedBuilder(
                animation: loop,
                builder: (context, _) => CustomPaint(
                  painter: _LinkPainter(
                    xs: [for (var i = 0; i < n; i++) x(i)],
                    y: y,
                    t: loop.value,
                    color: c,
                    brokenIndex: widget.broken && n > 1 ? (n - 1) ~/ 2 : null,
                  ),
                ),
              ),
            ),
            for (var i = 0; i < n; i++)
              Positioned(
                left: x(i) - 40,
                top: y - 27,
                width: 80,
                child: Column(
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceHigh,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: c.withValues(alpha: 0.6)),
                        boxShadow: [BoxShadow(color: c.withValues(alpha: 0.2), blurRadius: 14)],
                      ),
                      child: Icon(widget.nodes[i].icon, color: c, size: 27),
                    ),
                    const SizedBox(height: 6),
                    Text(widget.nodes[i].label,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                  ],
                ),
              ),
          ],
        );
      }),
    );
  }
}

class _LinkPainter extends CustomPainter {
  _LinkPainter({required this.xs, required this.y, required this.t, required this.color, this.brokenIndex});

  final List<double> xs;
  final double y;
  final double t;
  final Color color;
  final int? brokenIndex;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i + 1 < xs.length; i++) {
      final broken = i == brokenIndex;
      final c = broken ? AppColors.danger : color;
      final a = Offset(xs[i] + 30, y);
      final b = Offset(xs[i + 1] - 30, y);
      final base = Paint()
        ..color = c.withValues(alpha: broken ? 0.5 : 0.25)
        ..strokeWidth = 2;
      final len = (b - a).distance;
      for (var d = 0.0; d < len; d += 12) {
        canvas.drawLine(Offset.lerp(a, b, d / len)!, Offset.lerp(a, b, min(1.0, (d + 6) / len))!, base);
      }
      if (broken) {
        final m = Offset.lerp(a, b, 0.5)!;
        canvas.drawCircle(m, 12, Paint()..color = AppColors.background);
        canvas.drawCircle(m, 12, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = AppColors.danger);
        final x = Paint()
          ..color = AppColors.danger
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(m + const Offset(-5, -5), m + const Offset(5, 5), x);
        canvas.drawLine(m + const Offset(5, -5), m + const Offset(-5, 5), x);
        // Los datos llegan hasta el corte y se pierden.
        final f = (t * 2) % 1;
        final p = Offset.lerp(a, m - const Offset(14, 0), f)!;
        canvas.drawCircle(p, 3.2, Paint()..color = color.withValues(alpha: 1 - f));
        continue;
      }
      for (final phase in [0.0, 0.5]) {
        final f = (t + phase + i * 0.2) % 1;
        final p = Offset.lerp(a, b, f)!;
        canvas.drawCircle(p, 6, Paint()
          ..color = color.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
        canvas.drawCircle(p, 3.2, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_LinkPainter old) => old.t != t || old.brokenIndex != brokenIndex || old.color != color || old.xs != xs;
}

// --- Halo que respira detrás de un avatar o ícono ----------------------------------

class GlowHalo extends StatefulWidget {
  const GlowHalo({super.key, required this.color, required this.child, this.size = 130});

  final Color color;
  final Widget child;
  final double size;

  @override
  State<GlowHalo> createState() => _GlowHaloState();
}

class _GlowHaloState extends State<GlowHalo> with SingleTickerProviderStateMixin, _Loop {
  @override
  Duration get period => const Duration(milliseconds: 2600);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: loop,
        builder: (context, child) {
          final t = loop.value;
          final b = 0.5 + 0.5 * sin(t * 2 * pi);
          return Stack(
            alignment: Alignment.center,
            children: [
              for (final phase in [0.0, 0.5])
                Builder(builder: (context) {
                  final p = (t + phase) % 1;
                  final d = widget.size * (0.62 + 0.38 * p);
                  return Container(
                    width: d,
                    height: d,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: widget.color.withValues(alpha: 0.35 * (1 - p)), width: 1.5),
                    ),
                  );
                }),
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: widget.size * 0.6,
                height: widget.size * 0.6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: widget.color.withValues(alpha: 0.25 + 0.25 * b), blurRadius: 20 + 12 * b)],
                ),
              ),
              child!,
            ],
          );
        },
        child: widget.child,
      ),
    );
  }
}
