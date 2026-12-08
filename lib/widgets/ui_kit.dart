import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../guide/guide_art.dart';
import '../theme.dart';

export '../guide/guide_art.dart' show FadeSlideIn, PulseIcon;

/// Tarjeta con brillo de color: degradado suave + borde del color.
/// Es la pieza base del diseño (como las tarjetas de la guía).
class GlowCard extends StatelessWidget {
  const GlowCard({
    super.key,
    required this.child,
    this.color,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.all(16),
    this.radius = 20,
    this.strong = false,
    this.accentEdge = false,
  });

  final Widget child;

  /// Color del brillo (null = tarjeta neutra).
  final Color? color;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// Brillo más marcado (tarjetas principales).
  final bool strong;

  /// Borde izquierdo grueso del color (como las tarjetas de marca).
  final bool accentEdge;

  @override
  Widget build(BuildContext context) {
    final c = color;
    final r = BorderRadius.circular(radius);
    return Material(
      color: AppColors.surface,
      borderRadius: r,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        onLongPress: onLongPress,
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: r,
            gradient: c == null
                ? null
                : LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [c.withValues(alpha: strong ? 0.24 : 0.12), c.withValues(alpha: 0.0)],
                  ),
            border: accentEdge && c != null
                ? Border(left: BorderSide(color: c, width: 4))
                : Border.all(color: c == null ? AppColors.border : c.withValues(alpha: strong ? 0.45 : 0.25)),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Ícono en un cuadrado redondeado del color (con degradado y sombra suave).
class IconTile extends StatelessWidget {
  const IconTile({super.key, required this.icon, required this.color, this.size = 42});

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.32),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withValues(alpha: 0.30), color.withValues(alpha: 0.10)],
        ),
        border: Border.all(color: color.withValues(alpha: 0.45)),
        boxShadow: [BoxShadow(color: color.withValues(alpha: 0.18), blurRadius: 12)],
      ),
      child: Icon(icon, color: color, size: size * 0.5),
    );
  }
}

/// Etiqueta chica con ícono (equipos, pasos, estado...).
class Pill extends StatelessWidget {
  const Pill({super.key, required this.text, required this.color, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final muted = color == AppColors.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: muted ? AppColors.text : color),
          ),
        ],
      ),
    );
  }
}

/// Título de sección en mayúsculas, con acción opcional a la derecha.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing, this.padding = const EdgeInsets.fromLTRB(4, 24, 4, 10)});

  final String text;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              text.toUpperCase(),
              style: const TextStyle(
                fontSize: 12,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w800,
                color: AppColors.textMuted,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Número que sube contando (para los totales).
class AnimatedCount extends StatelessWidget {
  const AnimatedCount(this.value, {super.key, this.style});

  final int value;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Text('${v.round()}', style: style),
    );
  }
}

/// Envuelve una lista de widgets para que entren uno tras otro.
List<Widget> staggered(List<Widget> children, {int start = 0, int step = 60}) => [
      for (var i = 0; i < children.length; i++) FadeSlideIn(delay: start + i * step, child: children[i]),
    ];

/// Botón grande de acción con ícono, título y descripción (cuadrícula de herramientas).
class ActionTile extends StatelessWidget {
  const ActionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  /// Texto chico arriba a la derecha (ej. "Nuevo").
  final String? badge;

  @override
  Widget build(BuildContext context) {
    return GlowCard(
      color: color,
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconTile(icon: icon, color: color, size: 40),
              const Spacer(),
              if (badge != null) Pill(text: badge!, color: color),
            ],
          ),
          const SizedBox(height: 12),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.3),
          ),
        ],
      ),
    );
  }
}

/// Estado vacío con ícono animado, título, texto y botones.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.color,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String text;
  final Color? color;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: staggered([
          PulseIcon(icon: icon, color: c, size: 130),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 18),
            child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted, height: 1.45)),
          ),
          for (final a in actions) Padding(padding: const EdgeInsets.only(bottom: 8), child: a),
        ]),
      ),
    );
  }
}

/// Tarjeta base con borde (reemplaza a las tarjetas planas antiguas).
/// Con [tint] toma un brillo suave de ese color.
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({super.key, required this.child, this.radius = 18, this.tint, this.clipBehavior = Clip.antiAlias});

  final Widget child;
  final double radius;
  final Color? tint;

  /// Se acepta por compatibilidad: la tarjeta siempre recorta su contenido.
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final t = tint;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(radius),
        gradient: t == null
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.alphaBlend(t.withValues(alpha: 0.14), AppColors.surface), AppColors.surface],
              ),
        border: Border.all(color: t == null ? AppColors.border : t.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// Círculo con el número de paso, con brillo (como los pasos de la guía).
/// Con [done] muestra un check.
class StepNumber extends StatelessWidget {
  const StepNumber(this.number, {super.key, required this.color, this.done = false, this.dim = false, this.size = 30});

  final int number;
  final Color color;
  final bool done;
  final bool dim;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = dim ? AppColors.textMuted : color;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? c : c.withValues(alpha: 0.15),
        border: Border.all(color: c.withValues(alpha: dim ? 0.4 : 0.8), width: 1.5),
        boxShadow: dim ? null : [BoxShadow(color: c.withValues(alpha: 0.3), blurRadius: 10)],
      ),
      alignment: Alignment.center,
      child: done
          ? Icon(Icons.check_rounded, size: size * 0.6, color: AppColors.background)
          : Text('$number', style: TextStyle(color: c, fontWeight: FontWeight.w900, fontSize: size * 0.45)),
    );
  }
}

/// Título de un paso numerado dentro de un formulario.
class StepHeader extends StatelessWidget {
  const StepHeader(this.number, this.title, {super.key, this.subtitle, this.padding = const EdgeInsets.fromLTRB(0, 22, 0, 12)});

  final int number;
  final String title;
  final String? subtitle;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        children: [
          StepNumber(number, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                if (subtitle != null)
                  Text(subtitle!, style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Barra que se llena animada, con degradado y brillo.
class GlowBar extends StatelessWidget {
  const GlowBar({super.key, required this.value, required this.color, this.height = 8});

  final double value;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Container(
        height: height,
        decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(height)),
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: v,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(height),
              gradient: LinearGradient(colors: [color.withValues(alpha: 0.6), color]),
              boxShadow: [BoxShadow(color: color.withValues(alpha: 0.45), blurRadius: 8)],
            ),
          ),
        ),
      ),
    );
  }
}
