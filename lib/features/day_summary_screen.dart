import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/device.dart';
import '../services/app_store.dart';
import '../theme.dart';
import '../widgets/client_ui.dart';
import '../widgets/ui_kit.dart';
import 'day_summary.dart';
import 'playback_screen.dart';

const _violet = Color(0xFF9B8CFF);

/// Resumen del día: cada movimiento que grabó el NVR, en fotos.
class DaySummaryScreen extends StatefulWidget {
  const DaySummaryScreen({super.key, required this.store, this.initialCamera});

  final AppStore store;

  /// Para abrirla ya filtrada (por ejemplo, desde un comando de voz).
  final CameraRef? initialCamera;

  @override
  State<DaySummaryScreen> createState() => _DaySummaryScreenState();
}

class _DaySummaryScreenState extends State<DaySummaryScreen> {
  late DateTime _day = _today();
  String? _cameraKey;
  List<MotionEvent> _events = [];
  bool _hourly = false;
  bool _loading = false;
  String _progress = '';
  final _errors = <String>[];
  int? _hour;
  int _search = 0;

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  static String _key(CameraRef c) => '${c.device.id}#${c.channel}';

  /// Cámaras con grabaciones que se pueden buscar desde esta red.
  List<CameraRef> get _cameras => widget.store.cameras.where((c) {
        final src = recordingSourceOf(c);
        return src != null && widget.store.isHere(src.device);
      }).toList();

  static String _friendly(Object e) {
    if (e is MotionSearchException) return e.message;
    final t = e.toString().toLowerCase();
    if (t.contains('socket') || t.contains('connection') || t.contains('timeout') || t.contains('timed out')) {
      return 'no respondió (¿apagado o en otra red?)';
    }
    return 'no se pudo buscar';
  }

  @override
  void initState() {
    super.initState();
    final init = widget.initialCamera;
    if (init != null) _cameraKey = _key(init);
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    final id = ++_search;
    final cams = _cameras.where((c) => _cameraKey == null || _key(c) == _cameraKey).toList();
    setState(() {
      _events = [];
      _hourly = false;
      _loading = true;
      _errors.clear();
      _hour = null;
    });
    final from = _day;
    final isToday = _day == _today();
    final to = isToday ? DateTime.now() : DateTime(_day.year, _day.month, _day.day, 23, 59, 59);
    for (var i = 0; i < cams.length; i++) {
      if (id != _search || !mounted) return;
      setState(() => _progress = 'Buscando en ${cams[i].label} (${i + 1} de ${cams.length})…');
      try {
        final found = await findMotion(cams[i], from, to);
        if (id != _search || !mounted) return;
        setState(() => _events = [..._events, ...found]..sort((a, b) => b.start.compareTo(a.start)));
      } catch (e) {
        if (id == _search && mounted) setState(() => _errors.add('${cams[i].label}: ${_friendly(e)}'));
      }
    }
    if (id != _search || !mounted) return;
    // Sin movimientos marcados: el día hora por hora (de una cámara).
    if (_events.isEmpty && cams.isNotEmpty) {
      final cam = cams.first;
      setState(() {
        _events = hourlySamples(cam, _day);
        _hourly = true;
      });
    }
    setState(() => _loading = false);
  }

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: _today().subtract(const Duration(days: 90)),
      lastDate: _today(),
    );
    if (picked != null) {
      setState(() => _day = DateTime(picked.year, picked.month, picked.day));
      _run();
    }
  }

  String _dayLabel() {
    final d = _today().difference(_day).inDays;
    if (d == 0) return 'Hoy';
    if (d == 1) return 'Ayer';
    return '${_day.day}/${_day.month}/${_day.year}';
  }

  @override
  Widget build(BuildContext context) {
    final cams = _cameras;
    final shown = _hour == null ? _events : _events.where((e) => e.start.hour == _hour).toList();
    final hours = perHour(_events);
    final peak = hours.every((h) => h == 0) ? null : hours.indexOf(hours.reduce((a, b) => a > b ? a : b));

    // Lista: encabezado por hora + movimientos.
    final items = <Object>[];
    int? lastHour;
    for (final e in shown) {
      if (e.start.hour != lastHour) {
        lastHour = e.start.hour;
        items.add(lastHour);
      }
      items.add(e);
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        title: ClientAppBarTitle(store: widget.store, subtitle: const Text('Resumen del día')),
        actions: [IconButton(tooltip: 'Elegir día', onPressed: _pickDay, icon: const Icon(Icons.calendar_month_outlined))],
      ),
      body: cams.isEmpty
          ? const Center(
              child: EmptyState(
                icon: Icons.view_timeline_outlined,
                color: _violet,
                title: 'No hay grabaciones que revisar',
                text: 'El resumen funciona con grabadores y cámaras Hikvision o Dahua de este cliente, conectado a su misma red.',
              ),
            )
          : CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Día.
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final (label, days) in [('Hoy', 0), ('Ayer', 1), ('Anteayer', 2)])
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    label: Text(label),
                                    selected: _day == _today().subtract(Duration(days: days)),
                                    onSelected: (_) {
                                      setState(() => _day = _today().subtract(Duration(days: days)));
                                      _run();
                                    },
                                  ),
                                ),
                              ActionChip(
                                avatar: const Icon(Icons.event, size: 16),
                                label: Text(_today().difference(_day).inDays > 2 ? _dayLabel() : 'Otro día'),
                                onPressed: _pickDay,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        // Cámara.
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: const Text('Todas'),
                                  selected: _cameraKey == null,
                                  onSelected: (_) {
                                    setState(() => _cameraKey = null);
                                    _run();
                                  },
                                ),
                              ),
                              for (final c in cams)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    label: Text(c.label),
                                    selected: _cameraKey == _key(c),
                                    onSelected: (_) {
                                      setState(() => _cameraKey = _key(c));
                                      _run();
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        FadeSlideIn(
                          child: GlowCard(
                            color: _violet,
                            strong: true,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const IconTile(icon: Icons.directions_run_rounded, color: _violet, size: 40),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment: CrossAxisAlignment.baseline,
                                            textBaseline: TextBaseline.alphabetic,
                                            children: [
                                              AnimatedCount(_hourly ? 0 : _events.length,
                                                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
                                              const SizedBox(width: 6),
                                              Text(_hourly || _events.length != 1 ? 'movimientos' : 'movimiento',
                                                  style: const TextStyle(color: AppColors.textMuted)),
                                            ],
                                          ),
                                          Text(
                                            _loading
                                                ? _progress
                                                : peak == null
                                                    ? '${_dayLabel()} · sin movimientos marcados'
                                                    : '${_dayLabel()} · más actividad a las ${peak.toString().padLeft(2, '0')}:00',
                                            style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (_loading) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                _HourChart(
                                  hours: hours,
                                  selected: _hour,
                                  onTap: (h) => setState(() => _hour = _hour == h ? null : h),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_hourly && !_loading)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: GlowCard(
                              color: AppColors.connecting,
                              padding: const EdgeInsets.all(12),
                              child: const Text(
                                'El grabador no marcó movimientos este día: te muestro cómo estuvo hora por hora. '
                                'Para ver cada movimiento, deja la grabación con detección de movimiento activada.',
                                style: TextStyle(fontSize: 13, height: 1.4),
                              ),
                            ),
                          ),
                        for (final e in _errors)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(e, style: const TextStyle(color: AppColors.danger, fontSize: 12.5)),
                          ),
                        if (_hour != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: InputChip(
                                label: Text('Solo de ${_hour.toString().padLeft(2, '0')}:00 a ${_hour.toString().padLeft(2, '0')}:59'),
                                onDeleted: () => setState(() => _hour = null),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (!_loading && _events.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('No hay nada grabado en ese día.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
                    ),
                  ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                  sliver: SliverList.builder(
                    itemCount: items.length,
                    itemBuilder: (context, i) {
                      final it = items[i];
                      if (it is int) {
                        final n = shown.where((e) => e.start.hour == it).length;
                        return SectionTitle(
                          '${it.toString().padLeft(2, '0')}:00 – ${it.toString().padLeft(2, '0')}:59',
                          trailing: _hourly ? null : Text(plural(n, 'movimiento', 'movimientos'),
                              style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
                        );
                      }
                      final e = it as MotionEvent;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _EventTile(
                          key: ValueKey(e.key),
                          event: e,
                          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => PlaybackScreen(
                              camera: e.camera,
                              start: e.hourly ? e.start : e.start.subtract(const Duration(seconds: 3)),
                            ),
                          )),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

/// Barras de las 24 horas (se tocan para ver solo esa hora).
class _HourChart extends StatelessWidget {
  const _HourChart({required this.hours, required this.selected, required this.onTap});

  final List<int> hours;
  final int? selected;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final maxV = hours.fold<int>(0, (a, b) => a > b ? a : b);
    return Column(
      children: [
        SizedBox(
          height: 70,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var h = 0; h < 24; h++)
                Expanded(
                  child: GestureDetector(
                    onTap: hours[h] == 0 ? null : () => onTap(h),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.2),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: maxV == 0 ? 0 : hours[h] / maxV),
                        duration: Duration(milliseconds: 500 + h * 20),
                        curve: Curves.easeOutCubic,
                        builder: (context, v, _) => Container(
                          height: 4 + 66 * v,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: hours[h] == 0
                                ? AppColors.surfaceHigh
                                : (selected == null || selected == h ? _violet : _violet.withValues(alpha: 0.35)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('0 h', style: TextStyle(fontSize: 10.5, color: AppColors.textMuted)),
            Text('6 h', style: TextStyle(fontSize: 10.5, color: AppColors.textMuted)),
            Text('12 h', style: TextStyle(fontSize: 10.5, color: AppColors.textMuted)),
            Text('18 h', style: TextStyle(fontSize: 10.5, color: AppColors.textMuted)),
            Text('23 h', style: TextStyle(fontSize: 10.5, color: AppColors.textMuted)),
          ],
        ),
      ],
    );
  }
}

class _EventTile extends StatefulWidget {
  const _EventTile({super.key, required this.event, required this.onTap});

  final MotionEvent event;
  final VoidCallback onTap;

  @override
  State<_EventTile> createState() => _EventTileState();
}

class _EventTileState extends State<_EventTile> {
  Uint8List? _thumb;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    EventThumbs.instance.get(widget.event).then((b) {
      if (mounted) {
        setState(() {
          _thumb = b;
          _done = true;
        });
      }
    });
  }

  @override
  void dispose() {
    if (!_done) EventThumbs.instance.cancel(widget.event);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.event;
    String two(int n) => n.toString().padLeft(2, '0');
    final t = '${two(e.start.hour)}:${two(e.start.minute)}:${two(e.start.second)}';
    final secs = e.duration.inSeconds;
    final dur = secs < 60 ? '$secs s' : '${secs ~/ 60} min ${secs % 60} s';
    return GlowCard(
      onTap: widget.onTap,
      padding: const EdgeInsets.all(8),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 132,
              height: 74,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: _thumb != null
                    ? Image.memory(_thumb!, key: const ValueKey('img'), fit: BoxFit.cover, width: 132, height: 74, cacheWidth: 300)
                    : Container(
                        key: const ValueKey('ph'),
                        color: AppColors.surfaceHigh,
                        child: Center(
                          child: _done
                              ? const Icon(Icons.image_not_supported_outlined, color: AppColors.textMuted)
                              : const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, fontFeatures: [])),
                const SizedBox(height: 2),
                Text(e.camera.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.textMuted)),
                const SizedBox(height: 4),
                if (!e.hourly) Pill(icon: Icons.timer_outlined, text: dur, color: _violet),
              ],
            ),
          ),
          const Icon(Icons.play_circle_outline_rounded, color: _violet, size: 30),
          const SizedBox(width: 6),
        ],
      ),
    );
  }
}
