import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Fondo vivo y suave: manchas de luz que se mueven despacio y partículas que
/// suben. Va detrás de las pantallas principales (no de las de video).
class AmbientBackground extends StatefulWidget {
  const AmbientBackground({super.key, required this.child, this.color});

  final Widget child;

  /// Color principal de las luces (por defecto, el de la app).
  final Color? color;

  @override
  State<AmbientBackground> createState() => _AmbientBackgroundState();
}

class _AmbientBackgroundState extends State<AmbientBackground> with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(vsync: this, duration: const Duration(seconds: 48));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Con "quitar animaciones" del teléfono, el fondo queda quieto.
    if (MediaQuery.of(context).disableAnimations) {
      _t.stop();
      _t.value = 0.3;
    } else if (!_t.isAnimating) {
      _t.repeat();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.color ?? Theme.of(context).colorScheme.primary;
    return ColoredBox(
      color: AppColors.background,
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _t,
                builder: (context, _) => CustomPaint(painter: AmbientPainter(_t.value, c)),
              ),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

class AmbientPainter extends CustomPainter {
  AmbientPainter(this.t, this.color);

  final double t;
  final Color color;

  static final _particles = () {
    final r = Random(3);
    return [for (var i = 0; i < 26; i++) (r.nextDouble(), r.nextDouble(), 0.6 + r.nextDouble() * 1.4, 0.5 + r.nextDouble(), r.nextDouble())];
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final a = t * 2 * pi;
    final s = size.shortestSide;
    final blobs = [
      (Offset(0.25 + 0.18 * cos(a), 0.18 + 0.10 * sin(a * 2)), s * 0.75, color.withValues(alpha: 0.10)),
      (Offset(0.85 + 0.12 * sin(a + 1.3), 0.55 + 0.15 * cos(a)), s * 0.7, const Color(0xFF9B8CFF).withValues(alpha: 0.08)),
      (Offset(0.35 + 0.15 * sin(a * 2 + 2.1), 0.92 + 0.06 * cos(a + 0.4)), s * 0.65, const Color(0xFF38BDF8).withValues(alpha: 0.06)),
    ];
    for (final (p, r, c) in blobs) {
      final center = Offset(p.dx * size.width, p.dy * size.height);
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..shader = RadialGradient(colors: [c, c.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: center, radius: r)),
      );
    }
    // Partículas que suben y se mecen.
    for (final (x, y, radius, speed, phase) in _particles) {
      final yy = (y - t * speed * 2) % 1.0;
      final xx = x + 0.015 * sin(a * 3 * speed + phase * 6);
      final fade = sin(yy * pi); // aparecen abajo y se apagan arriba
      canvas.drawCircle(
        Offset(xx * size.width, yy * size.height),
        radius,
        Paint()..color = Color.lerp(Colors.white, color, phase)!.withValues(alpha: 0.05 + 0.13 * fade),
      );
    }
  }

  @override
  bool shouldRepaint(AmbientPainter old) => old.t != t || old.color != color;
}
