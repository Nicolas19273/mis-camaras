import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_store.dart';
import '../theme.dart';
import 'guide_art.dart';
import 'guide_cards.dart';
import 'guide_content.dart';

/// Texto con **negritas**.
List<TextSpan> richSpans(String text, {Color? boldColor}) {
  final parts = text.split('**');
  return [
    for (var i = 0; i < parts.length; i++)
      if (parts[i].isNotEmpty)
        TextSpan(
          text: parts[i],
          style: i.isOdd ? TextStyle(fontWeight: FontWeight.w700, color: boldColor ?? AppColors.text) : null,
        ),
  ];
}

/// Progreso guardado de cada guía (paso actual y lo marcado).
class GuideProgress {
  static String _stepKey(String id) => 'guia_${id}_paso';
  static String _checksKey(String id) => 'guia_${id}_marcas';

  static Future<int> step(String id) async => (await SharedPreferences.getInstance()).getInt(_stepKey(id)) ?? 0;

  static Future<Set<String>> checks(String id) async =>
      ((await SharedPreferences.getInstance()).getStringList(_checksKey(id)) ?? const []).toSet();

  static Future<void> save(String id, int step, Set<String> checks) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(_stepKey(id), step);
    await p.setStringList(_checksKey(id), checks.toList());
  }

  static Future<void> reset(String id) async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_stepKey(id));
    await p.remove(_checksKey(id));
  }
}

/// Guía paso a paso de una marca.
class GuideScreen extends StatefulWidget {
  const GuideScreen({super.key, required this.store, required this.guide});

  final AppStore store;
  final GuideInfo guide;

  @override
  State<GuideScreen> createState() => _GuideScreenState();
}

class _GuideScreenState extends State<GuideScreen> {
  late final GuideSession _session = GuideSession(widget.store, widget.guide);
  int _index = 0;
  bool _forward = true;
  Set<String> _checks = {};

  GuideInfo get g => widget.guide;
  List<GuideStep> get steps => g.steps;

  @override
  void initState() {
    super.initState();
    // Si el cliente tiene un solo equipo de la marca, queda elegido.
    final c = _session.candidates;
    if (c.length == 1) _session.device = c.first;
    _restore();
  }

  Future<void> _restore() async {
    final step = await GuideProgress.step(g.id);
    final checks = await GuideProgress.checks(g.id);
    if (!mounted) return;
    setState(() {
      _checks = checks;
      _index = step.clamp(0, steps.length - 1);
    });
    if (step > 0 && step < steps.length) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Seguimos en el paso ${step + 1} de ${steps.length}'),
        action: SnackBarAction(label: 'Empezar de nuevo', onPressed: _restart),
      ));
    }
  }

  void _restart() {
    setState(() {
      _forward = false;
      _index = 0;
      _checks = {};
    });
    GuideProgress.reset(g.id);
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  void _go(int to) {
    if (to < 0 || to >= steps.length || to == _index) return;
    HapticFeedback.lightImpact();
    setState(() {
      _forward = to > _index;
      _index = to;
    });
    GuideProgress.save(g.id, to, _checks);
  }

  void _toggle(String key) {
    HapticFeedback.selectionClick();
    setState(() => _checks.contains(key) ? _checks.remove(key) : _checks.add(key));
    GuideProgress.save(g.id, _index, _checks);
  }

  Future<void> _finish() async {
    HapticFeedback.heavyImpact();
    await GuideProgress.reset(g.id);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(content: Text('Guía ${g.name} terminada. ¡Buen trabajo!')));
  }

  bool _stepDone(int i) {
    final s = steps[i];
    return s.checks.isNotEmpty && List.generate(s.checks.length, (j) => '$i:$j').every(_checks.contains);
  }

  void _showIndex() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Pasos de la guía ${g.name}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
            for (var i = 0; i < steps.length; i++)
              ListTile(
                leading: CircleAvatar(
                  radius: 15,
                  backgroundColor: i == _index
                      ? g.color
                      : _stepDone(i)
                          ? AppColors.live.withValues(alpha: 0.2)
                          : AppColors.surfaceHigh,
                  child: _stepDone(i) && i != _index
                      ? const Icon(Icons.check_rounded, size: 16, color: AppColors.live)
                      : Text('${i + 1}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: i == _index ? Colors.black : AppColors.text,
                          )),
                ),
                title: Text(steps[i].title, style: TextStyle(fontWeight: i == _index ? FontWeight.w700 : null)),
                trailing: steps[i].action != GuideAction.none
                    ? Icon(Icons.auto_awesome, size: 16, color: g.color.withValues(alpha: 0.8))
                    : null,
                onTap: () {
                  Navigator.of(ctx).pop();
                  _go(i);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final step = steps[_index];
    final last = _index == steps.length - 1;
    // Toda la guía con el color de la marca (botones, enlaces, barra).
    return Theme(
      data: buildTheme(g.color),
      child: Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Guía ${g.name}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: Text(
                'Paso ${_index + 1} de ${steps.length} · ${g.appName}',
                key: ValueKey(_index),
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(tooltip: 'Ver todos los pasos', icon: const Icon(Icons.format_list_numbered_rounded), onPressed: _showIndex),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: (_index + 1) / steps.length),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder: (context, v, _) => ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: v,
                  minHeight: 5,
                  color: g.color,
                  backgroundColor: AppColors.surfaceHigh,
                ),
              ),
            ),
          ),
        ),
      ),
      body: GestureDetector(
        // Deslizar de lado también cambia de paso.
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v < -350) _go(_index + 1);
          if (v > 350) _go(_index - 1);
        },
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 380),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, anim) {
            final incoming = child.key == ValueKey(_index);
            final dir = (_forward ? 1.0 : -1.0) * (incoming ? 1 : -1);
            return FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween(begin: Offset(0.18 * dir, 0), end: Offset.zero).animate(anim),
                child: child,
              ),
            );
          },
          child: _StepPage(
            key: ValueKey(_index),
            index: _index,
            total: steps.length,
            step: step,
            guide: g,
            session: _session,
            checks: _checks,
            onToggle: _toggle,
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            children: [
              SizedBox(
                height: 52,
                child: OutlinedButton(
                  onPressed: _index == 0 ? null : () => _go(_index - 1),
                  child: const Icon(Icons.arrow_back_rounded),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: last ? AppColors.live : g.color, foregroundColor: Colors.black),
                    onPressed: last ? _finish : () => _go(_index + 1),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: Row(
                        key: ValueKey(last),
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            last ? 'Terminar' : 'Siguiente',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(width: 8),
                          Icon(last ? Icons.check_rounded : Icons.arrow_forward_rounded),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

class _StepPage extends StatelessWidget {
  const _StepPage({
    super.key,
    required this.index,
    required this.total,
    required this.step,
    required this.guide,
    required this.session,
    required this.checks,
    required this.onToggle,
  });

  final int index;
  final int total;
  final GuideStep step;
  final GuideInfo guide;
  final GuideSession session;
  final Set<String> checks;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final c = guide.color;
    var delay = 120;
    int next([int by = 70]) => delay += by;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        FadeSlideIn(child: GuideArtView(step: step, color: c)),
        const SizedBox(height: 12),
        FadeSlideIn(
          delay: next(),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: c.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'PASO ${index + 1}',
                  style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.2),
                ),
              ),
              const SizedBox(width: 8),
              Icon(step.icon, size: 18, color: AppColors.textMuted),
            ],
          ),
        ),
        const SizedBox(height: 8),
        FadeSlideIn(
          delay: next(),
          child: Text(step.title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, height: 1.15)),
        ),
        const SizedBox(height: 6),
        FadeSlideIn(
          delay: next(),
          child: Text(step.subtitle, style: const TextStyle(fontSize: 15, color: AppColors.textMuted, height: 1.35)),
        ),
        if (step.action != GuideAction.none) ...[
          const SizedBox(height: 16),
          FadeSlideIn(delay: next(90), child: GuideActionCard(action: step.action, session: session)),
        ],
        if (step.instructions.isNotEmpty) ...[
          const SizedBox(height: 20),
          FadeSlideIn(delay: next(), child: const _SectionLabel('Cómo hacerlo')),
          const SizedBox(height: 8),
          for (var i = 0; i < step.instructions.length; i++)
            FadeSlideIn(
              delay: next(60),
              child: _Instruction(number: i + 1, text: step.instructions[i], color: c),
            ),
        ],
        if (step.warning != null) ...[
          const SizedBox(height: 10),
          FadeSlideIn(
            delay: next(),
            child: _Note(icon: Icons.warning_amber_rounded, color: AppColors.connecting, text: step.warning!),
          ),
        ],
        if (step.checks.isNotEmpty) ...[
          const SizedBox(height: 20),
          FadeSlideIn(delay: next(), child: const _SectionLabel('Marca lo que ya está listo')),
          const SizedBox(height: 8),
          for (var j = 0; j < step.checks.length; j++)
            FadeSlideIn(
              delay: next(50),
              child: _CheckRow(
                text: step.checks[j],
                checked: checks.contains('$index:$j'),
                color: c,
                onTap: () => onToggle('$index:$j'),
              ),
            ),
        ],
        for (final tip in step.tips) ...[
          const SizedBox(height: 10),
          FadeSlideIn(
            delay: next(),
            child: _Note(icon: Icons.lightbulb_outline_rounded, color: c, text: tip),
          ),
        ],
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: const TextStyle(fontSize: 12, letterSpacing: 1.1, fontWeight: FontWeight.w700, color: AppColors.textMuted),
    );
  }
}

class _Instruction extends StatelessWidget {
  const _Instruction({required this.number, required this.text, required this.color});

  final int number;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.15),
              border: Border.all(color: color.withValues(alpha: 0.5)),
            ),
            child: Text('$number', style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12.5)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text.rich(
                TextSpan(children: richSpans(text)),
                style: const TextStyle(fontSize: 15, height: 1.45, color: Color(0xFFD5D8DE)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.text, required this.checked, required this.color, required this.onTap});

  final String text;
  final bool checked;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        decoration: BoxDecoration(
          color: checked ? AppColors.live.withValues(alpha: 0.10) : AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: checked ? AppColors.live.withValues(alpha: 0.45) : AppColors.border),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                    child: Icon(
                      checked ? Icons.check_circle_rounded : Icons.circle_outlined,
                      key: ValueKey(checked),
                      color: checked ? AppColors.live : AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 220),
                      style: TextStyle(
                        fontSize: 14.5,
                        color: checked ? AppColors.textMuted : AppColors.text,
                        decoration: checked ? TextDecoration.lineThrough : null,
                        decorationColor: AppColors.textMuted,
                      ),
                      child: Text(text),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(children: richSpans(text)),
              style: const TextStyle(fontSize: 13.5, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
