import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';
import 'guide_content.dart';

/// Dibujo animado de cada paso.
class GuideArtView extends StatelessWidget {
  const GuideArtView({super.key, required this.step, required this.color});

  final GuideStep step;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return switch (step.art) {
      GuideArt.connect => ConnectDiagram(color: color),
      GuideArt.cloud => CloudDiagram(color: color),
      GuideArt.phone => PhoneScanArt(color: color),
      GuideArt.finish => FinishArt(color: color),
      GuideArt.icon => PulseIcon(icon: step.icon, color: color),
    };
  }
}

/// Mixin de "animación que se repite siempre".
mixin _Looping<T extends StatefulWidget> on State<T>, SingleTickerProviderStateMixin<T> {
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

/// Ícono en un círculo con ondas que se expanden.
class PulseIcon extends StatefulWidget {
  const PulseIcon({super.key, required this.icon, required this.color, this.size = 150});

  final IconData icon;
  final Color color;
  final double size;

  @override
  State<PulseIcon> createState() => _PulseIconState();
}

class _PulseIconState extends State<PulseIcon> with SingleTickerProviderStateMixin, _Looping {
  @override
  Duration get period => const Duration(milliseconds: 2400);

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox(
      height: s,
      child: Center(
        child: AnimatedBuilder(
          animation: loop,
          builder: (context, child) {
            return Stack(
              alignment: Alignment.center,
              children: [
                for (final phase in [0.0, 0.5])
                  Builder(builder: (context) {
                    final t = (loop.value + phase) % 1;
                    return Container(
                      width: s * (0.5 + 0.5 * t),
                      height: s * (0.5 + 0.5 * t),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: widget.color.withValues(alpha: 0.35 * (1 - t)), width: 2),
                      ),
                    );
                  }),
                child!,
              ],
            );
          },
          child: Container(
            width: s * 0.52,
            height: s * 0.52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [widget.color.withValues(alpha: 0.35), widget.color.withValues(alpha: 0.12)],
              ),
              border: Border.all(color: widget.color.withValues(alpha: 0.6)),
              boxShadow: [BoxShadow(color: widget.color.withValues(alpha: 0.25), blurRadius: 24)],
            ),
            child: Icon(widget.icon, size: s * 0.24, color: widget.color),
          ),
        ),
      ),
    );
  }
}

/// Un nodo del diagrama: ícono en una caja con nombre debajo.
class _Node extends StatelessWidget {
  const _Node(this.icon, this.label, this.color, {this.size = 46});

  final IconData icon;
  final String label;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: AppColors.surfaceHigh,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.6)),
            boxShadow: [BoxShadow(color: color.withValues(alpha: 0.18), blurRadius: 14)],
          ),
          child: Icon(icon, color: color, size: size * 0.5),
        ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 10.5, color: AppColors.textMuted)),
      ],
    );
  }
}

/// Líneas con puntos que viajan (datos fluyendo entre equipos).
class _FlowPainter extends CustomPainter {
  _FlowPainter({required this.lines, required this.t, required this.color});

  /// Pares de puntos en fracciones (0..1) del tamaño.
  final List<(Offset, Offset)> lines;
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final base = Paint()
      ..color = color.withValues(alpha: 0.22)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final dot = Paint()..color = color;
    final glow = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    for (var i = 0; i < lines.length; i++) {
      final a = Offset(lines[i].$1.dx * size.width, lines[i].$1.dy * size.height);
      final b = Offset(lines[i].$2.dx * size.width, lines[i].$2.dy * size.height);
      // Línea punteada.
      final len = (b - a).distance;
      const dash = 6.0;
      for (var d = 0.0; d < len; d += dash * 2) {
        final p1 = Offset.lerp(a, b, d / len)!;
        final p2 = Offset.lerp(a, b, min(1.0, (d + dash) / len))!;
        canvas.drawLine(p1, p2, base);
      }
      // Dos puntos por línea, desfasados.
      for (final phase in [0.0, 0.5]) {
        final f = (t + phase + i * 0.17) % 1;
        final p = Offset.lerp(a, b, f)!;
        canvas.drawCircle(p, 6, glow);
        canvas.drawCircle(p, 3.2, dot);
      }
    }
  }

  @override
  bool shouldRepaint(_FlowPainter old) => old.t != t || old.color != color;
}

/// Router ↔ grabador ↔ cámaras, con datos en movimiento.
class ConnectDiagram extends StatefulWidget {
  const ConnectDiagram({super.key, required this.color});

  final Color color;

  @override
  State<ConnectDiagram> createState() => _ConnectDiagramState();
}

class _ConnectDiagramState extends State<ConnectDiagram> with SingleTickerProviderStateMixin, _Looping {
  @override
  Widget build(BuildContext context) {
    final c = widget.color;
    return SizedBox(
      height: 190,
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: loop,
              builder: (context, _) => CustomPaint(
                painter: _FlowPainter(
                  t: loop.value,
                  color: c,
                  lines: const [
                    (Offset(0.5, 0.17), Offset(0.5, 0.47)),
                    (Offset(0.5, 0.53), Offset(0.18, 0.80)),
                    (Offset(0.5, 0.53), Offset(0.5, 0.80)),
                    (Offset(0.5, 0.53), Offset(0.82, 0.80)),
                  ],
                ),
              ),
            ),
          ),
          Align(alignment: const Alignment(0, -1), child: _Node(Icons.router_rounded, 'Router', c)),
          Align(alignment: const Alignment(0, -0.05), child: _Node(Icons.dns_rounded, 'Grabador', c, size: 52)),
          Align(alignment: const Alignment(-0.68, 1), child: _Node(Icons.videocam_rounded, 'Cámara', c, size: 40)),
          Align(alignment: const Alignment(0, 1), child: _Node(Icons.videocam_rounded, 'Cámara', c, size: 40)),
          Align(alignment: const Alignment(0.68, 1), child: _Node(Icons.videocam_rounded, 'Cámara', c, size: 40)),
        ],
      ),
    );
  }
}

/// Grabador → router → nube → celular.
class CloudDiagram extends StatefulWidget {
  const CloudDiagram({super.key, required this.color});

  final Color color;

  @override
  State<CloudDiagram> createState() => _CloudDiagramState();
}

class _CloudDiagramState extends State<CloudDiagram> with SingleTickerProviderStateMixin, _Looping {
  @override
  Widget build(BuildContext context) {
    final c = widget.color;
    return SizedBox(
      height: 170,
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: loop,
              builder: (context, _) => CustomPaint(
                painter: _FlowPainter(
                  t: loop.value,
                  color: c,
                  lines: const [
                    (Offset(0.16, 0.72), Offset(0.38, 0.72)),
                    (Offset(0.44, 0.62), Offset(0.5, 0.30)),
                    (Offset(0.56, 0.30), Offset(0.62, 0.62)),
                    (Offset(0.66, 0.72), Offset(0.84, 0.72)),
                  ],
                ),
              ),
            ),
          ),
          Align(alignment: const Alignment(-0.9, 0.55), child: _Node(Icons.dns_rounded, 'Grabador', c, size: 42)),
          Align(alignment: const Alignment(-0.27, 0.55), child: _Node(Icons.router_rounded, 'Router', c, size: 42)),
          Align(
            alignment: const Alignment(0.05, -0.95),
            child: AnimatedBuilder(
              animation: loop,
              builder: (context, child) => Transform.translate(
                offset: Offset(0, sin(loop.value * 2 * pi) * 3),
                child: child,
              ),
              child: _Node(Icons.cloud_rounded, 'Nube', c, size: 50),
            ),
          ),
          Align(alignment: const Alignment(0.33, 0.55), child: _Node(Icons.public_rounded, 'Internet', c, size: 42)),
          Align(alignment: const Alignment(0.9, 0.55), child: _Node(Icons.phone_iphone_rounded, 'Celular', c, size: 42)),
        ],
      ),
    );
  }
}

/// Celular escaneando un QR (línea que sube y baja).
class PhoneScanArt extends StatefulWidget {
  const PhoneScanArt({super.key, required this.color});

  final Color color;

  @override
  State<PhoneScanArt> createState() => _PhoneScanArtState();
}

class _PhoneScanArtState extends State<PhoneScanArt> with SingleTickerProviderStateMixin, _Looping {
  @override
  Duration get period => const Duration(milliseconds: 1800);

  @override
  Widget build(BuildContext context) {
    final c = widget.color;
    return SizedBox(
      height: 170,
      child: Center(
        child: Container(
          width: 100,
          height: 160,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppColors.surfaceHigh,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: c.withValues(alpha: 0.6), width: 2),
            boxShadow: [BoxShadow(color: c.withValues(alpha: 0.2), blurRadius: 18)],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              children: [
                const Positioned.fill(child: ColoredBox(color: Colors.black)),
                Center(child: Icon(Icons.qr_code_2_rounded, size: 60, color: c.withValues(alpha: 0.85))),
                AnimatedBuilder(
                  animation: loop,
                  builder: (context, _) {
                    // Sube y baja suave.
                    final y = (1 - cos(loop.value * 2 * pi)) / 2;
                    return Align(
                      alignment: Alignment(0, -0.8 + 1.6 * y),
                      child: Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: c,
                          boxShadow: [BoxShadow(color: c, blurRadius: 10)],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Final: check grande que aparece con rebote + confeti.
class FinishArt extends StatefulWidget {
  const FinishArt({super.key, required this.color});

  final Color color;

  @override
  State<FinishArt> createState() => _FinishArtState();
}

class _FinishArtState extends State<FinishArt> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))
    ..forward();
  final _particles = List.generate(46, (i) => _Particle(Random(i * 7 + 3)));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.color;
    return SizedBox(
      height: 180,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final pop = Curves.elasticOut.transform((_c.value / 0.45).clamp(0.0, 1.0));
          return Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(child: CustomPaint(painter: _ConfettiPainter(_particles, _c.value))),
              Transform.scale(
                scale: 0.3 + 0.7 * pop,
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.live.withValues(alpha: 0.18),
                    border: Border.all(color: AppColors.live, width: 3),
                    boxShadow: [BoxShadow(color: AppColors.live.withValues(alpha: 0.4), blurRadius: 26)],
                  ),
                  child: Icon(Icons.check_rounded, color: AppColors.live, size: 58 * pop.clamp(0.0, 1.2)),
                ),
              ),
              Positioned(
                bottom: 0,
                child: Opacity(
                  opacity: ((_c.value - 0.35) / 0.3).clamp(0.0, 1.0),
                  child: Text('¡Instalación completa!', style: TextStyle(color: c, fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Particle {
  _Particle(Random r)
      : angle = -pi / 2 + (r.nextDouble() - 0.5) * pi * 1.3,
        speed = 0.45 + r.nextDouble() * 0.6,
        size = 3 + r.nextDouble() * 4,
        spin = (r.nextDouble() - 0.5) * 12,
        color = const [
          Color(0xFF2EE59D),
          Color(0xFF4C9AFF),
          Color(0xFFFFB020),
          Color(0xFFFF5C7A),
          Color(0xFF9B8CFF),
          Color(0xFF22D3EE),
        ][r.nextInt(6)];

  final double angle;
  final double speed;
  final double size;
  final double spin;
  final Color color;
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.particles, this.t);

  final List<_Particle> particles;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final origin = Offset(size.width / 2, size.height / 2);
    final scale = size.shortestSide * 0.9;
    for (final p in particles) {
      // Sale disparado y cae con "gravedad".
      final dx = cos(p.angle) * p.speed * t * scale;
      final dy = sin(p.angle) * p.speed * t * scale + 0.9 * t * t * scale;
      final paint = Paint()..color = p.color.withValues(alpha: (1 - t).clamp(0.0, 1.0));
      canvas.save();
      canvas.translate(origin.dx + dx, origin.dy + dy);
      canvas.rotate(p.spin * t);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: p.size * 1.6, height: p.size), const Radius.circular(1.5)),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.t != t;
}

/// Hace aparecer un widget deslizándose hacia arriba, con un retraso.
class FadeSlideIn extends StatelessWidget {
  const FadeSlideIn({super.key, required this.child, this.delay = 0, this.duration = 420});

  final Widget child;

  /// En milisegundos.
  final int delay;
  final int duration;

  @override
  Widget build(BuildContext context) {
    final total = delay + duration;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      builder: (context, v, child) {
        final local = total == 0 ? 1.0 : ((v * total - delay) / duration).clamp(0.0, 1.0);
        final e = Curves.easeOutCubic.transform(local);
        return Opacity(
          opacity: e,
          child: Transform.translate(offset: Offset(0, 16 * (1 - e)), child: child),
        );
      },
      child: child,
    );
  }
}
