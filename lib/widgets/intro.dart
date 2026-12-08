import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';
import 'ambient.dart';

const _green = Color(0xFF2EE59D);
const _red = Color(0xFFFF4D4F);

/// Muestra la bienvenida animada encima de la app al abrirla.
class IntroGate extends StatefulWidget {
  const IntroGate({super.key, required this.child});

  final Widget child;

  /// Se puede apagar (por ejemplo, en pruebas).
  static bool enabled = true;

  @override
  State<IntroGate> createState() => _IntroGateState();
}

class _IntroGateState extends State<IntroGate> {
  late bool _show = IntroGate.enabled;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_show) Positioned.fill(child: IntroOverlay(onDone: () => setState(() => _show = false))),
      ],
    );
  }
}

/// El ícono de CamPro se arma solo: el anillo verde se dibuja, aparece el
/// lente, el brillo y el punto de grabación, y entra el nombre.
class IntroOverlay extends StatefulWidget {
  const IntroOverlay({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<IntroOverlay> createState() => _IntroOverlayState();
}

class _IntroOverlayState extends State<IntroOverlay> with TickerProviderStateMixin {
  // "preserve": dura lo mismo aunque el teléfono tenga las animaciones reducidas.
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2100), animationBehavior: AnimationBehavior.preserve);
  late final AnimationController _out = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 380), animationBehavior: AnimationBehavior.preserve);
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _c.forward().whenComplete(_leave);
  }

  void _leave() {
    if (_leaving || !mounted) return;
    _leaving = true;
    _out.forward().whenComplete(() {
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    _out.dispose();
    super.dispose();
  }

  double _seg(double t, double a, double b, [Curve curve = Curves.easeOutCubic]) =>
      curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _leave,
      child: AnimatedBuilder(
        animation: Listenable.merge([_c, _out]),
        builder: (context, _) {
          final t = _c.value;
          final out = Curves.easeIn.transform(_out.value);
          final badge = _seg(t, 0.0, 0.18, Curves.easeOutBack);
          final ring = _seg(t, 0.10, 0.45);
          final lens = _seg(t, 0.35, 0.55, Curves.easeOutBack);
          final dots = _seg(t, 0.50, 0.65, Curves.easeOutBack);
          final name = _seg(t, 0.52, 0.78);
          final sub = _seg(t, 0.66, 0.88);
          return Opacity(
            opacity: 1 - out,
            // Va encima del navegador: necesita su propio estilo de texto.
            child: Material(
              type: MaterialType.transparency,
              child: AmbientBackground(
              color: _green,
              child: Center(
                child: Transform.scale(
                  scale: 1 + 0.08 * out,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 150,
                        height: 150,
                        child: CustomPaint(painter: _LogoPainter(badge: badge, ring: ring, lens: lens, dots: dots, spin: t)),
                      ),
                      const SizedBox(height: 26),
                      Opacity(
                        opacity: name,
                        child: Transform.translate(
                          offset: Offset(0, 16 * (1 - name)),
                          child: Text(
                            'CamPro',
                            style: TextStyle(
                              fontSize: 38,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1 + 8 * (1 - name),
                              color: AppColors.text,
                              shadows: [Shadow(color: _green.withValues(alpha: 0.5 * name), blurRadius: 18)],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Opacity(
                        opacity: sub,
                        child: Text(
                          'INSTALLER',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 4 + 3 * (1 - sub),
                            color: _green,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            ),
          );
        },
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  _LogoPainter({required this.badge, required this.ring, required this.lens, required this.dots, required this.spin});

  final double badge;
  final double ring;
  final double lens;
  final double dots;
  final double spin;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final c = size.center(Offset.zero);
    if (badge <= 0) return;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(badge);
    canvas.translate(-c.dx, -c.dy);
    // Fondo redondeado del ícono.
    final rect = Rect.fromCenter(center: c, width: s, height: s);
    final rr = RRect.fromRectAndRadius(rect, Radius.circular(s * 0.24));
    canvas.drawRRect(
      rr.inflate(6),
      Paint()
        ..color = _green.withValues(alpha: 0.18 * ring)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1B1E25), Color(0xFF0B0D11)],
        ).createShader(rect),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: 0.08),
    );
    // Anillo verde que se dibuja.
    final lc = c + Offset(0, s * 0.04);
    final rOuter = s * 0.30;
    if (ring > 0) {
      final arcRect = Rect.fromCircle(center: lc, radius: rOuter);
      final start = -pi / 2 + spin * pi * 0.6;
      canvas.drawArc(
        arcRect,
        start,
        2 * pi * ring,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.075
          ..strokeCap = StrokeCap.round
          ..color = _green.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
      canvas.drawArc(
        arcRect,
        start,
        2 * pi * ring,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.06
          ..strokeCap = StrokeCap.round
          ..color = _green,
      );
    }
    // Lente: círculo oscuro y anillo interior.
    if (lens > 0) {
      canvas.drawCircle(lc, rOuter * 0.62 * lens, Paint()..color = const Color(0xFF0E1A16));
      canvas.drawCircle(
        lc,
        rOuter * 0.34 * lens,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.045
          ..color = _green,
      );
    }
    // Brillo blanco y punto rojo de grabación.
    if (dots > 0) {
      canvas.drawCircle(lc + Offset(-rOuter * 0.42, -rOuter * 0.42), s * 0.03 * dots, Paint()..color = Colors.white);
      final rec = Offset(c.dx + s * 0.33, c.dy - s * 0.33);
      final beat = 0.5 + 0.5 * sin(spin * 2 * pi * 3);
      canvas.drawCircle(rec, s * 0.07 * dots, Paint()..color = _red.withValues(alpha: 0.25 + 0.25 * beat));
      canvas.drawCircle(rec, s * 0.05 * dots, Paint()..color = _red);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LogoPainter old) => true;
}
