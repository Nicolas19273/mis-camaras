import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_store.dart';
import '../theme.dart';
import '../widgets/ambient.dart';
import 'guide_art.dart';
import 'guide_content.dart';
import 'guide_screen.dart';

/// Menú de guías: elegir la marca y empezar.
class GuideHomeScreen extends StatefulWidget {
  const GuideHomeScreen({super.key, required this.store});

  final AppStore store;

  @override
  State<GuideHomeScreen> createState() => _GuideHomeScreenState();
}

class _GuideHomeScreenState extends State<GuideHomeScreen> {
  bool _others = false;
  final _progress = <String, int>{};

  @override
  void initState() {
    super.initState();
    _loadProgress();
  }

  Future<void> _loadProgress() async {
    for (final g in [hikvisionGuide, dahuaGuide, ...otherGuides]) {
      _progress[g.id] = await GuideProgress.step(g.id);
    }
    if (mounted) setState(() {});
  }

  Future<void> _open(GuideInfo g) async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, __, ___) => GuideScreen(store: widget.store, guide: g),
      transitionsBuilder: (_, anim, __, child) {
        final a = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(a),
            child: child,
          ),
        );
      },
    ));
    _loadProgress();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final client = widget.store.activeProfile;
    return AmbientBackground(
          child: Scaffold(
          backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        title: const Text('Guía de configuración'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          FadeSlideIn(child: PulseIcon(icon: Icons.menu_book_rounded, color: accent, size: 140)),
          const FadeSlideIn(
            delay: 80,
            child: Text(
              'Deja las cámaras listas en la app de su marca',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, height: 1.2),
            ),
          ),
          const SizedBox(height: 8),
          const FadeSlideIn(
            delay: 140,
            child: Text(
              'Paso a paso y desde cero. Donde se puede, CamPro lo hace por ti: busca el equipo, revisa la red, '
              'corrige la hora, deja grabando, activa la nube y te muestra el QR para la app.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textMuted, height: 1.45),
            ),
          ),
          const SizedBox(height: 14),
          FadeSlideIn(
            delay: 180,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (client == null ? AppColors.connecting : AppColors.live).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: (client == null ? AppColors.connecting : AppColors.live).withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Icon(
                    client == null ? Icons.info_outline_rounded : Icons.auto_awesome,
                    size: 20,
                    color: client == null ? AppColors.connecting : AppColors.live,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      client == null
                          ? 'Ábrela desde un cliente (pestaña Inicio) para que CamPro haga los pasos automáticos con sus equipos.'
                          : 'Configurando para "${client.name}": los pasos marcados con ✦ los hace CamPro.',
                      style: const TextStyle(fontSize: 13, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          FadeSlideIn(delay: 220, child: _GuideCard(guide: hikvisionGuide, step: _progress['hikvision'] ?? 0, big: true, onTap: () => _open(hikvisionGuide))),
          const SizedBox(height: 12),
          FadeSlideIn(delay: 300, child: _GuideCard(guide: dahuaGuide, step: _progress['dahua'] ?? 0, big: true, onTap: () => _open(dahuaGuide))),
          const SizedBox(height: 12),
          FadeSlideIn(
            delay: 380,
            child: Material(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _others = !_others);
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: AppColors.surfaceHigh,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(Icons.more_horiz_rounded, size: 28),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Otra marca', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                                SizedBox(height: 2),
                                Text(
                                  'Uniview, Hanwha, Vivotek, Axis u otra por ONVIF',
                                  style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                          AnimatedRotation(
                            turns: _others ? 0.5 : 0,
                            duration: const Duration(milliseconds: 250),
                            child: const Icon(Icons.expand_more_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutCubic,
                    child: _others
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                            child: Column(
                              children: [
                                for (var i = 0; i < otherGuides.length; i++)
                                  FadeSlideIn(
                                    delay: i * 60,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: _GuideCard(
                                        guide: otherGuides[i],
                                        step: _progress[otherGuides[i].id] ?? 0,
                                        onTap: () => _open(otherGuides[i]),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
        );
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard({required this.guide, required this.step, required this.onTap, this.big = false});

  final GuideInfo guide;
  final int step;
  final VoidCallback onTap;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final c = guide.color;
    final autos = guide.steps.where((s) => s.action != GuideAction.none).length;
    final started = step > 0;
    return Material(
      color: big ? AppColors.surface : AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            gradient: big
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [c.withValues(alpha: 0.22), Colors.transparent],
                  )
                : null,
            border: Border(left: BorderSide(color: c, width: 4)),
          ),
          padding: EdgeInsets.all(big ? 18 : 14),
          child: Row(
            children: [
              Container(
                width: big ? 56 : 44,
                height: big ? 56 : 44,
                decoration: BoxDecoration(
                  color: c.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(big ? 16 : 13),
                  border: Border.all(color: c.withValues(alpha: 0.5)),
                ),
                alignment: Alignment.center,
                child: Text(
                  guide.name.substring(0, 1),
                  style: TextStyle(color: c, fontWeight: FontWeight.w900, fontSize: big ? 26 : 20),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(guide.name, style: TextStyle(fontSize: big ? 20 : 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(guide.tagline, style: const TextStyle(color: AppColors.textMuted, fontSize: 13)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _Pill(icon: Icons.phone_iphone_rounded, text: guide.appName, color: c),
                        _Pill(icon: Icons.format_list_numbered_rounded, text: '${guide.steps.length} pasos', color: AppColors.textMuted),
                        if (autos > 0 && big) _Pill(icon: Icons.auto_awesome, text: '$autos automáticos', color: AppColors.live),
                        if (started) _Pill(icon: Icons.play_arrow_rounded, text: 'Vas en el paso ${step + 1}', color: AppColors.connecting),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color == AppColors.textMuted ? AppColors.text : color)),
        ],
      ),
    );
  }
}
