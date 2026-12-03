import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme.dart';

/// Una línea de una pista: ícono + texto.
class HintLine {
  const HintLine(this.icon, this.text);

  final IconData icon;
  final String text;
}

/// Tarjeta de ayuda que aparece hasta que el instalador toca «Entendido».
/// Se usa para enseñar los gestos que no se ven (toque largo, deslizar...).
/// Cada pista se recuerda por su [id]: una vez cerrada, no vuelve a salir.
class FirstTimeHint extends StatefulWidget {
  const FirstTimeHint({super.key, required this.id, required this.title, required this.lines});

  final String id;
  final String title;
  final List<HintLine> lines;

  @override
  State<FirstTimeHint> createState() => _FirstTimeHintState();
}

class _FirstTimeHintState extends State<FirstTimeHint> {
  // null = todavía no se sabe (se lee al abrir): no se muestra nada para no parpadear.
  bool? _visible;

  String get _key => 'pista_${widget.id}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var seen = false;
    try {
      seen = (await SharedPreferences.getInstance()).getBool(_key) ?? false;
    } catch (_) {}
    if (mounted) setState(() => _visible = !seen);
  }

  Future<void> _dismiss() async {
    HapticFeedback.selectionClick();
    setState(() => _visible = false);
    try {
      await (await SharedPreferences.getInstance()).setBool(_key, true);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      child: _visible != true
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 6, 6),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: accent.withValues(alpha: 0.25)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.lightbulb_outline, size: 18, color: accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final l in widget.lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7, right: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(l.icon, size: 18, color: AppColors.textMuted),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(l.text, style: const TextStyle(color: AppColors.textMuted, height: 1.3)),
                            ),
                          ],
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(onPressed: _dismiss, child: const Text('Entendido')),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
