import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/device.dart';
import '../services/app_store.dart';
import '../theme.dart';
import '../widgets/client_ui.dart';
import '../widgets/ui_kit.dart';
import 'day_summary.dart';
import 'detection.dart';
import 'detection_view.dart';
import 'detector.dart';
import 'playback_screen.dart';
import 'review_report.dart';
import '../services/frame_cache.dart';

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

  /// Lo que se vio en cada movimiento (null = no se pudo revisar).
  final _found = <String, Finding?>{};
  final _checked = <String>{};
  _Filter _filter = _Filter.all;
  bool? _detector;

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
    Detector.instance.ready.then((ok) {
      if (mounted) setState(() => _detector = ok);
    });
    ReviewFlags.instance.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    EventThumbs.instance.cancelQueued();
    super.dispose();
  }

  final _pending = <MotionEvent>[];
  int _workers = 0;
  int _workersFor = -1;

  /// Revisa todos los movimientos encontrados, lo más nuevo primero y de a
  /// dos. Lo que está en pantalla se adelanta solo (ver [_EventTile]).
  void _analyze(List<MotionEvent> list, int id) {
    _pending
      ..addAll(list)
      ..sort((a, b) => b.start.compareTo(a.start));
    if (_workersFor != id) {
      // Búsqueda nueva: los trabajadores de la anterior terminan solos.
      _workersFor = id;
      _workers = 0;
    }
    while (_workers < 2) {
      _workers++;
      _work(id).whenComplete(() {
        if (_workersFor == id) _workers--;
      });
    }
  }

  Future<void> _work(int id) async {
    while (_pending.isNotEmpty && mounted && id == _search) {
      final e = _pending.removeAt(0);
      if (_checked.contains(e.key)) continue;
      final a = await EventThumbs.instance.analyze(e);
      _record(e, a, id);
    }
  }

  void _record(MotionEvent e, EventAnalysis a, int id) {
    if (!mounted || id != _search) return;
    setState(() {
      _found[e.key] = a.finding;
      _checked.add(e.key);
    });
  }

  // Lo que se muestra de cada movimiento: sin lo que está quieto (ropa
  // colgada, bolsos, autos estacionados), que se repite en la misma cámara.
  Map<String, Finding?> _vis = const {};
  int _visFor = -1;

  Map<String, Finding?> get _visible {
    if (_visFor != _checked.length) {
      _visFor = _checked.length;
      _vis = {
        for (final k in _checked) k: _found[k] == null ? null : (FindingStore.instance.visible(k) ?? _found[k]),
      };
    }
    return _vis;
  }

  /// Marcar un movimiento como mal detectado (o quitar la marca).
  Future<void> _flag(MotionEvent e) async {
    await ReviewFlags.instance.load();
    if (!mounted) return;
    final current = ReviewFlags.instance.reasonOf(e.key);
    final choice = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Text('¿Qué está mal?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Queda guardado para mandarlo con "Enviar a revisión".',
                  style: TextStyle(color: AppColors.textMuted)),
            ),
            for (final r in ReviewReason.values)
              ListTile(
                leading: Icon(r == current ? Icons.flag_rounded : Icons.flag_outlined,
                    color: r == current ? AppColors.offline : null),
                title: Text(r.label),
                onTap: () => Navigator.of(ctx).pop(r),
              ),
            if (current != null)
              ListTile(
                leading: const Icon(Icons.close_rounded),
                title: const Text('Quitar la marca'),
                onTap: () => Navigator.of(ctx).pop('quitar'),
              ),
          ],
        ),
      ),
    );
    if (choice is ReviewReason) {
      await ReviewFlags.instance.flag(e.key, choice, extra: {
        'camara': e.camera.label,
        'hora': e.start.toIso8601String(),
      });
    } else if (choice == 'quitar') {
      await ReviewFlags.instance.unflag(e.key);
    }
    if (mounted) setState(() {});
  }

  /// Junta los movimientos marcados (o, si no hay, todo lo detectado en el
  /// día) con sus fotos y lo que vio el detector, y abre "Compartir".
  Future<void> _sendReview() async {
    await ReviewFlags.instance.load();
    final flagged = ReviewFlags.instance.keys;
    final detected = [
      for (final e in _events)
        if (_found[e.key]?.any ?? false) e.key,
    ];
    if (!mounted) return;
    final which = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Text('Enviar a revisión', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Arma un archivo con las fotos y lo que creyó ver el detector. Mándalo por WhatsApp o Drive '
                'y adjúntalo en el chat con Claude.',
                style: TextStyle(color: AppColors.textMuted, height: 1.35),
              ),
            ),
            ListTile(
              enabled: flagged.isNotEmpty,
              leading: const Icon(Icons.flag_rounded),
              title: Text('Los marcados (${flagged.length})'),
              subtitle: flagged.isEmpty ? const Text('Toca la banderita de un movimiento para marcarlo.') : null,
              onTap: () => Navigator.of(ctx).pop('marcados'),
            ),
            ListTile(
              enabled: detected.isNotEmpty,
              leading: const Icon(Icons.collections_rounded),
              title: Text('Todo lo detectado en el día (${detected.length})'),
              onTap: () => Navigator.of(ctx).pop('dia'),
            ),
          ],
        ),
      ),
    );
    if (which == null) return;
    final keys = which == 'marcados' ? flagged : detected.take(60).toList();
    final files = <String, List<int>>{};
    final cases = <Map<String, Object?>>[];
    var n = 0;
    for (final key in keys) {
      n++;
      final name = 'caso_${n.toString().padLeft(2, '0')}';
      final photo = await FrameCache.instance.get(key);
      if (photo != null) files['$name.jpg'] = photo;
      final raw = FindingStore.instance.peek(key);
      cases.add({
        'archivo': photo == null ? null : '$name.jpg',
        'clave': key,
        ...?ReviewFlags.instance.infoOf(key),
        'detectado': raw?.toJson(),
        'mostrado': FindingStore.instance.visible(key)?.toJson(),
      });
    }
    files['informe.json'] = prettyJson({
      ...reviewHeader(),
      'dia': _day.toIso8601String(),
      'casos': cases,
    });
    try {
      await shareReview('CamPro_revision_${reviewStamp()}', files, text: 'Revisión CamPro (${keys.length} casos)');
      if (which == 'marcados' && mounted) {
        final clear = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('¿Quitar las marcas?'),
            content: const Text('Si ya lo mandaste, se limpian para empezar de nuevo.'),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Dejar')),
              FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Quitar')),
            ],
          ),
        );
        if (clear == true) await ReviewFlags.instance.clear();
        if (mounted) setState(() {});
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No se pudo armar el archivo.')));
      }
    }
  }

  bool _matches(MotionEvent e) => switch (_filter) {
        _Filter.all => true,
        _Filter.persons => _visible[e.key]?.hasPerson ?? false,
        _Filter.animals => _visible[e.key]?.hasAnimal ?? false,
        _Filter.vehicles => _visible[e.key]?.hasVehicle ?? false,
      };

  Future<void> _run() async {
    final id = ++_search;
    final cams = _cameras.where((c) => _cameraKey == null || _key(c) == _cameraKey).toList();
    EventThumbs.instance.cancelQueued();
    _pending.clear();
    setState(() {
      _events = [];
      _hourly = false;
      _loading = true;
      _errors.clear();
      _hour = null;
      _found.clear();
      _checked.clear();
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
        _analyze([...found]..sort((a, b) => b.start.compareTo(a.start)), id);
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
      _analyze(_events, id);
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
    final shown = _events.where((e) => (_hour == null || e.start.hour == _hour) && _matches(e)).toList();
    final vis = _visible;
    final persons = _events.where((e) => vis[e.key]?.hasPerson ?? false).length;
    final animals = _events.where((e) => vis[e.key]?.hasAnimal ?? false).length;
    final vehicles = _events.where((e) => vis[e.key]?.hasVehicle ?? false).length;
    final checking = _detector == true && _checked.length < _events.length;
    // Gráfico: cada movimiento cuenta una vez (persona > animal > vehículo > otro).
    final pH = List.filled(24, 0), aH = List.filled(24, 0), vH = List.filled(24, 0), oH = List.filled(24, 0);
    for (final e in _events) {
      final h = e.start.hour;
      switch (vis[e.key]?.primary) {
        case DetKind.person:
          pH[h]++;
        case DetKind.animal:
          aH[h]++;
        case DetKind.vehicle:
          vH[h]++;
        case null:
          if (!e.hourly) oH[h]++;
      }
    }
    final hours = [for (var h = 0; h < 24; h++) pH[h] + aH[h] + vH[h] + oH[h]];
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
        actions: [
          IconButton(
            tooltip: 'Enviar a revisión',
            onPressed: _sendReview,
            icon: Badge(
              isLabelVisible: ReviewFlags.instance.count > 0,
              label: Text('${ReviewFlags.instance.count}'),
              child: const Icon(Icons.outbox_rounded),
            ),
          ),
          IconButton(tooltip: 'Elegir día', onPressed: _pickDay, icon: const Icon(Icons.calendar_month_outlined)),
        ],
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
                                                : checking
                                                    ? 'Buscando personas y animales… ${_checked.length} de ${_events.length}'
                                                    : peak == null
                                                        ? '${_dayLabel()} · sin movimientos marcados'
                                                        : '${_dayLabel()} · más actividad a las ${peak.toString().padLeft(2, '0')}:00',
                                            style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (_loading || checking)
                                      const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                                  ],
                                ),
                                if (_detector == true) ...[
                                  const SizedBox(height: 14),
                                  Row(
                                    children: [
                                      Expanded(child: _CountBox(icon: Icons.person_rounded, color: personColor, count: persons, label: 'personas')),
                                      const SizedBox(width: 8),
                                      Expanded(child: _CountBox(icon: Icons.pets_rounded, color: animalColor, count: animals, label: 'animales')),
                                      const SizedBox(width: 8),
                                      Expanded(
                                          child: _CountBox(
                                              icon: Icons.directions_car_rounded, color: vehicleColor, count: vehicles, label: 'vehículos')),
                                    ],
                                  ),
                                  if (checking) ...[
                                    const SizedBox(height: 10),
                                    GlowBar(value: _events.isEmpty ? 0 : _checked.length / _events.length, color: _violet, height: 5),
                                  ],
                                ],
                                const SizedBox(height: 14),
                                _ActivityChart(
                                  person: pH,
                                  animal: aH,
                                  vehicle: vH,
                                  other: oH,
                                  selected: _hour,
                                  showOther: !_hourly,
                                  onTap: (h) => setState(() => _hour = _hour == h ? null : h),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_detector == true && _events.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final (f, label, icon, color, n) in [
                                  (_Filter.all, 'Todo', Icons.all_inclusive_rounded, _violet, _events.length),
                                  (_Filter.persons, 'Personas', Icons.person_rounded, personColor, persons),
                                  (_Filter.animals, 'Animales', Icons.pets_rounded, animalColor, animals),
                                  (_Filter.vehicles, 'Vehículos', Icons.directions_car_rounded, vehicleColor, vehicles),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      avatar: Icon(icon, size: 16, color: _filter == f ? color : AppColors.textMuted),
                                      label: Text('$label · $n'),
                                      selected: _filter == f,
                                      selectedColor: color.withValues(alpha: 0.18),
                                      side: BorderSide(color: _filter == f ? color.withValues(alpha: 0.7) : AppColors.border),
                                      onSelected: (_) => setState(() => _filter = f),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        if (_detector == false)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: GlowCard(
                              color: AppColors.connecting,
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                'No se pudo cargar el detector de personas y animales en este teléfono. '
                                'Los movimientos se ven igual, sin las cajas.${Detector.instance.error != null ? '\n(${Detector.instance.error})' : ''}',
                                style: const TextStyle(fontSize: 12.5, height: 1.4),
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
                if (_events.isNotEmpty && shown.isEmpty && _filter != _Filter.all)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        checking
                            ? 'Revisando los movimientos… van apareciendo aquí.'
                            : 'No se vieron ${switch (_filter) {
                                _Filter.persons => 'personas',
                                _Filter.animals => 'animales',
                                _ => 'vehículos',
                              }} ${_hour == null ? 'este día' : 'a esa hora'}.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textMuted),
                      ),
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
                          finding: vis[e.key],
                          flagged: ReviewFlags.instance.reasonOf(e.key),
                          onFlag: () => _flag(e),
                          onAnalyzed: (a) => _record(e, a, _search),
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

enum _Filter { all, persons, animals, vehicles }

class _CountBox extends StatelessWidget {
  const _CountBox({required this.icon, required this.color, required this.count, required this.label});

  final IconData icon;
  final Color color;
  final int count;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(width: 6),
              AnimatedCount(count, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: color)),
            ],
          ),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
        ],
      ),
    );
  }
}

/// Gráfico de actividad: barras de las 24 horas, apiladas por lo que se vio
/// (personas, animales, otro movimiento). Se tocan para ver solo esa hora.
class _ActivityChart extends StatelessWidget {
  const _ActivityChart({
    required this.person,
    required this.animal,
    required this.vehicle,
    required this.other,
    required this.selected,
    required this.onTap,
    this.showOther = true,
  });

  final List<int> person;
  final List<int> animal;
  final List<int> vehicle;
  final List<int> other;
  final int? selected;
  final ValueChanged<int> onTap;
  final bool showOther;

  @override
  Widget build(BuildContext context) {
    final totals = [for (var h = 0; h < 24; h++) person[h] + animal[h] + vehicle[h] + other[h]];
    final maxV = totals.fold<int>(0, (a, b) => a > b ? a : b);
    Widget legend(Color c, String t) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 9, height: 9, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 5),
            Text(t, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
          ],
        );
    return Column(
      children: [
        SizedBox(
          height: 84,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var h = 0; h < 24; h++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: totals[h] == 0 ? null : () => onTap(h),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.2),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: maxV == 0 ? 0 : totals[h] / maxV),
                        duration: Duration(milliseconds: 500 + h * 20),
                        curve: Curves.easeOutCubic,
                        builder: (context, v, _) {
                          final dim = selected != null && selected != h;
                          final full = 80 * v;
                          Widget seg(int n, Color c, {bool top = false, bool bottom = false}) => n == 0 || totals[h] == 0
                              ? const SizedBox.shrink()
                              : Container(
                                  height: full * n / totals[h],
                                  decoration: BoxDecoration(
                                    color: dim ? c.withValues(alpha: 0.3) : c,
                                    borderRadius: BorderRadius.vertical(
                                      top: top ? const Radius.circular(3) : Radius.zero,
                                      bottom: bottom ? const Radius.circular(3) : Radius.zero,
                                    ),
                                    boxShadow: dim || n == 0 ? null : [BoxShadow(color: c.withValues(alpha: 0.35), blurRadius: 6)],
                                  ),
                                );
                          if (totals[h] == 0) {
                            return Container(
                              height: 4,
                              decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(3)),
                            );
                          }
                          final parts = [(other[h], _violet), (vehicle[h], vehicleColor), (animal[h], animalColor), (person[h], personColor)]
                              .where((p) => p.$1 > 0)
                              .toList();
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              for (var i = 0; i < parts.length; i++)
                                seg(parts[i].$1, parts[i].$2, top: i == 0, bottom: i == parts.length - 1),
                            ],
                          );
                        },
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
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            legend(personColor, 'Personas'),
            legend(animalColor, 'Animales'),
            legend(vehicleColor, 'Vehículos'),
            if (showOther) legend(_violet, 'Otro movimiento'),
          ],
        ),
      ],
    );
  }
}

class _EventTile extends StatefulWidget {
  const _EventTile({
    super.key,
    required this.event,
    required this.onTap,
    this.finding,
    this.onAnalyzed,
    this.flagged,
    this.onFlag,
  });

  /// Marcado como mal detectado (para enviar a revisión).
  final ReviewReason? flagged;
  final VoidCallback? onFlag;

  final MotionEvent event;
  final VoidCallback onTap;

  /// Lo que se muestra (ya sin lo que está quieto); viene del resumen.
  final Finding? finding;
  final ValueChanged<EventAnalysis>? onAnalyzed;

  @override
  State<_EventTile> createState() => _EventTileState();
}

class _EventTileState extends State<_EventTile> {
  Uint8List? _thumb;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    EventThumbs.instance.analyze(widget.event, priority: true).then((a) {
      if (mounted) {
        setState(() {
          _thumb = a.thumb;
          _done = true;
        });
        widget.onAnalyzed?.call(a);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.event;
    String two(int n) => n.toString().padLeft(2, '0');
    final t = '${two(e.start.hour)}:${two(e.start.minute)}:${two(e.start.second)}';
    final secs = e.duration.inSeconds;
    final dur = secs < 60 ? '$secs s' : '${secs ~/ 60} min ${secs % 60} s';
    final f = widget.finding;
    final big = _thumb != null && f != null && f.any;
    final tint = !big ? null : colorOf(f!.primary!);

    return AnimatedSize(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: big
          ? GlowCard(
              onTap: widget.onTap,
              color: tint,
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Stack(
                    children: [
                      DetectionImage(bytes: _thumb!, finding: f!, radius: 12),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(30)),
                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                        ),
                      ),
                      Positioned(
                        right: 4,
                        top: 4,
                        child: _FlagButton(flagged: widget.flagged, onTap: widget.onFlag),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(e.camera.label,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.textMuted)),
                        ),
                        if (!e.hourly) Pill(icon: Icons.timer_outlined, text: dur, color: _violet),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: FindingPills(finding: f!)),
                  const SizedBox(height: 2),
                ],
              ),
            )
          : GlowCard(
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
                        Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text(e.camera.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.textMuted)),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (!e.hourly) Pill(icon: Icons.timer_outlined, text: dur, color: _violet),
                            if (_done && f != null && !f.any) const Pill(text: 'Nada detectado', color: AppColors.textMuted),
                          ],
                        ),
                      ],
                    ),
                  ),
                  _FlagButton(flagged: widget.flagged, onTap: widget.onFlag, dark: false),
                  const Icon(Icons.play_circle_outline_rounded, color: _violet, size: 30),
                  const SizedBox(width: 6),
                ],
              ),
            ),
    );
  }
}

/// Banderita para marcar un movimiento mal detectado.
class _FlagButton extends StatelessWidget {
  const _FlagButton({required this.flagged, required this.onTap, this.dark = true});

  final ReviewReason? flagged;
  final VoidCallback? onTap;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final on = flagged != null;
    return IconButton(
      tooltip: on ? flagged!.label : 'Algo está mal',
      visualDensity: VisualDensity.compact,
      style: dark ? IconButton.styleFrom(backgroundColor: Colors.black45) : null,
      onPressed: onTap,
      icon: Icon(on ? Icons.flag_rounded : Icons.outlined_flag_rounded,
          size: 20, color: on ? AppColors.offline : (dark ? Colors.white : AppColors.textMuted)),
    );
  }
}
