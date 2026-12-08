import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_store.dart';
import '../theme.dart';
import '../widgets/client_ui.dart';
import '../widgets/text_prompt.dart';
import '../widgets/ui_kit.dart';
import 'plate_reader.dart';
import 'plates.dart';

/// Patente dibujada como una placa chilena (blanca, letras negras).
class PlateBadge extends StatelessWidget {
  const PlateBadge({super.key, required this.plate, this.size = 1});

  final String plate;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(10 * size, 3 * size, 10 * size, 5 * size),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F7F2),
        borderRadius: BorderRadius.circular(7 * size),
        border: Border.all(color: Colors.black87, width: 2 * size),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 6)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('CHILE',
              style: TextStyle(color: Colors.black54, fontSize: 7 * size, fontWeight: FontWeight.w800, letterSpacing: 2 * size)),
          Text(
            formatPlate(plate),
            style: TextStyle(
              color: Colors.black,
              fontSize: 20 * size,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.5 * size,
              fontFamily: 'monospace',
              height: 1.05,
            ),
          ),
        ],
      ),
    );
  }
}

class PlatesScreen extends StatefulWidget {
  const PlatesScreen({super.key, required this.store});

  final AppStore store;

  @override
  State<PlatesScreen> createState() => _PlatesScreenState();
}

class _PlatesScreenState extends State<PlatesScreen> {
  final _reader = PlateReaderService.instance;
  final _search = TextEditingController();
  List<PlateRecord> _list = [];
  bool _loading = true;

  String? get _profileId => widget.store.activeProfile?.id;

  @override
  void initState() {
    super.initState();
    _reader.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _reader.removeListener(_load);
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = _profileId;
    if (id == null) return;
    final list = await PlateStore.load(id);
    if (mounted) {
      setState(() {
        _list = list;
        _loading = false;
      });
    }
  }

  Future<void> _pickCameras() async {
    final cams = widget.store.allCameras;
    final selected = {..._reader.cameraKeys};
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Text('¿Qué cámaras leen patentes?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    'Elige las que miran la entrada o el estacionamiento, con la patente a la vista. Funciona mejor si la patente se ve grande (de día o con infrarrojo).',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 13, height: 1.35),
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final c in cams)
                        CheckboxListTile(
                          value: selected.contains(PlateReaderService.cameraKey(c)),
                          onChanged: (v) => setLocal(() => v == true
                              ? selected.add(PlateReaderService.cameraKey(c))
                              : selected.remove(PlateReaderService.cameraKey(c))),
                          title: Text(c.label),
                          subtitle: Text('${c.device.name} · ${c.device.host}', style: const TextStyle(color: AppColors.textMuted)),
                          secondary: const Icon(Icons.videocam_outlined),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(onPressed: () => Navigator.of(ctx).pop(selected), child: const Text('Listo')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (result != null) await _reader.setCameras(result.toList());
  }

  Future<void> _openRecord(PlateRecord r) async {
    final id = _profileId;
    if (id == null) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Center(child: PlateBadge(plate: r.plate, size: 1.6)),
              if (r.known)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Center(child: Text(r.label!, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                ),
              const SizedBox(height: 14),
              if (r.photo != null && File(r.photo!).existsSync())
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.file(File(r.photo!), fit: BoxFit.cover),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  Pill(icon: Icons.repeat_rounded, text: plural(r.count, 'pasada', 'pasadas'), color: AppColors.textMuted),
                  Pill(icon: Icons.videocam_outlined, text: r.camera, color: AppColors.textMuted),
                  Pill(icon: Icons.event_outlined, text: 'Primera vez ${_when(r.first)}', color: AppColors.textMuted),
                ],
              ),
              const SectionTitle('Últimas pasadas', padding: EdgeInsets.fromLTRB(4, 18, 4, 6)),
              for (final t in r.times.take(12))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      const Icon(Icons.schedule, size: 16, color: AppColors.textMuted),
                      const SizedBox(width: 8),
                      Text(_when(t)),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final name = await showTextPrompt(ctx,
                            title: r.known ? 'Cambiar nombre' : 'Marcar como conocida',
                            label: 'De quién es',
                            initial: r.label ?? '',
                            hint: 'Ej: Auto de Carlos, camión del proveedor');
                        if (name == null) return;
                        r.label = name.trim().isEmpty ? null : name.trim();
                        await PlateStore.update(id, r);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _load();
                      },
                      icon: const Icon(Icons.verified_user_outlined, size: 18),
                      label: Text(r.known ? 'Cambiar nombre' : 'Es conocida'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Copiar',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: r.plate));
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${r.plate} copiada')));
                    },
                    icon: const Icon(Icons.copy_rounded),
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'Borrar',
                    onPressed: () async {
                      await PlateStore.remove(id, r.plate);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _load();
                    },
                    icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _when(DateTime t) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final hm = '${two(t.hour)}:${two(t.minute)}';
    final day = DateTime(t.year, t.month, t.day);
    final today = DateTime(now.year, now.month, now.day);
    final d = today.difference(day).inDays;
    if (d == 0) return 'hoy $hm';
    if (d == 1) return 'ayer $hm';
    return '${two(t.day)}/${two(t.month)} $hm';
  }

  static String _dayTitle(DateTime t) {
    final now = DateTime.now();
    final d = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
    if (d == 0) return 'Hoy';
    if (d == 1) return 'Ayer';
    const days = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
    return '${days[t.weekday - 1]} ${t.day}/${t.month}';
  }

  Future<void> _clearAll() async {
    final id = _profileId;
    if (id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Borrar todas las patentes?'),
        content: const Text('Se borran las patentes registradas de este cliente y sus fotos.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Borrar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    for (final r in [..._list]) {
      await PlateStore.remove(id, r.plate);
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    const amber = Color(0xFFFFB020);
    return ListenableBuilder(
      listenable: Listenable.merge([_reader, _search]),
      builder: (context, _) {
        final q = _search.text.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9 ]'), '');
        final list = q.isEmpty
            ? _list
            : _list.where((r) => r.plate.contains(q.replaceAll(' ', '')) || (r.label ?? '').toUpperCase().contains(q)).toList();
        final now = DateTime.now();
        final today = _list.where((r) => r.last.year == now.year && r.last.month == now.month && r.last.day == now.day).length;
        final known = _list.where((r) => r.known).length;
        final cams = widget.store.allCameras.where((c) => _reader.cameraKeys.contains(PlateReaderService.cameraKey(c))).toList();

        // Agrupadas por el día en que se vieron por última vez.
        final groups = <String, List<PlateRecord>>{};
        for (final r in list) {
          groups.putIfAbsent(_dayTitle(r.last), () => []).add(r);
        }

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 4,
            title: ClientAppBarTitle(store: widget.store, subtitle: const Text('Patentes registradas')),
            actions: [
              if (_list.isNotEmpty)
                PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'borrar') _clearAll();
                  },
                  itemBuilder: (_) => const [PopupMenuItem(value: 'borrar', child: Text('Borrar todas'))],
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              FadeSlideIn(
                child: GlowCard(
                  color: amber,
                  strong: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          _ReaderDot(active: _reader.running),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Lector de patentes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                                Text(_reader.status, style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
                              ],
                            ),
                          ),
                          Switch(value: _reader.on, onChanged: (v) => _reader.setOn(v)),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final c in cams) Pill(icon: Icons.videocam_rounded, text: c.label, color: amber),
                          ActionChip(
                            avatar: const Icon(Icons.tune_rounded, size: 16),
                            label: Text(cams.isEmpty ? 'Elegir cámaras' : 'Cambiar'),
                            onPressed: _pickCameras,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Text('Foto cada', style: TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
                          const SizedBox(width: 8),
                          for (final s in [2, 3, 5, 10])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text('$s s'),
                                selected: _reader.interval == s,
                                onSelected: (_) => _reader.setInterval(s),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Lee mientras este cliente está abierto en la app y el teléfono está en su red.',
                        style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FadeSlideIn(
                delay: 80,
                child: Row(
                  children: [
                    _Count(value: today, label: 'hoy', color: amber),
                    const SizedBox(width: 8),
                    _Count(value: _list.length, label: 'registradas', color: AppColors.text),
                    const SizedBox(width: 8),
                    _Count(value: known, label: 'conocidas', color: AppColors.live),
                  ],
                ),
              ),
              if (_reader.recent.isNotEmpty) ...[
                const SectionTitle('Recién leídas'),
                SizedBox(
                  height: 70,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final r in _reader.recent.take(10))
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: Column(
                            children: [
                              PlateBadge(plate: r.plate, size: 0.8),
                              const SizedBox(height: 4),
                              Text(_when(r.at).replaceFirst('hoy ', ''), style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              if (_list.length > 6) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _search,
                  textCapitalization: TextCapitalization.characters,
                  decoration: fieldDecoration('Buscar patente o nombre', suffix: const Icon(Icons.search)),
                ),
              ],
              if (_loading)
                const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
              else if (_list.isEmpty)
                const EmptyState(
                  icon: Icons.directions_car_filled_rounded,
                  color: amber,
                  title: 'Todavía no hay patentes',
                  text: 'Elige las cámaras que miran la entrada y activa el lector. También puedes leer una patente desde la "Foto HD" de cualquier cámara.',
                )
              else
                for (final e in groups.entries) ...[
                  SectionTitle(e.key),
                  for (var i = 0; i < e.value.length; i++)
                    FadeSlideIn(
                      delay: (i < 8 ? i : 8) * 40,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _PlateTile(record: e.value[i], when: _when(e.value[i].last), onTap: () => _openRecord(e.value[i])),
                      ),
                    ),
                ],
            ],
          ),
        );
      },
    );
  }
}

class _PlateTile extends StatelessWidget {
  const _PlateTile({required this.record, required this.when, required this.onTap});

  final PlateRecord record;
  final String when;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = record;
    final hasPhoto = r.photo != null && File(r.photo!).existsSync();
    return GlowCard(
      color: r.known ? AppColors.live : null,
      onTap: onTap,
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 92,
              height: 60,
              child: hasPhoto
                  ? Image.file(File(r.photo!), fit: BoxFit.cover, cacheWidth: 240)
                  : const ColoredBox(color: AppColors.surfaceHigh, child: Icon(Icons.directions_car_outlined, color: AppColors.textMuted)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PlateBadge(plate: r.plate, size: 0.75),
                const SizedBox(height: 6),
                Text(
                  r.known ? '${r.label} · $when' : '$when · ${r.camera}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: r.known ? AppColors.live : AppColors.textMuted),
                ),
              ],
            ),
          ),
          if (r.count > 1) Pill(text: '×${r.count}', color: AppColors.textMuted),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.value, required this.label, required this.color});

  final int value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GlowCard(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedCount(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: color)),
            Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ],
        ),
      ),
    );
  }
}

/// Punto que late cuando el lector está trabajando.
class _ReaderDot extends StatefulWidget {
  const _ReaderDot({required this.active});

  final bool active;

  @override
  State<_ReaderDot> createState() => _ReaderDotState();
}

class _ReaderDotState extends State<_ReaderDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const amber = Color(0xFFFFB020);
    return SizedBox(
      width: 44,
      height: 44,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = widget.active ? _c.value : 0.0;
          return Stack(
            alignment: Alignment.center,
            children: [
              if (widget.active)
                Container(
                  width: 24 + 20 * t,
                  height: 24 + 20 * t,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: amber.withValues(alpha: 0.35 * (1 - t))),
                ),
              IconTile(icon: Icons.document_scanner_outlined, color: widget.active ? amber : AppColors.textMuted, size: 36),
            ],
          );
        },
      ),
    );
  }
}

/// Para el registro manual desde la Foto HD.
Future<void> registerPlate(BuildContext context, AppStore store, String plate, String camera, {Uint8List? photo}) async {
  final id = store.activeProfile?.id;
  if (id == null) return;
  final (_, isNew) = await PlateStore.register(id, plate, camera, photo: photo);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(isNew ? '${formatPlate(plate)} registrada en ${store.activeProfile?.name}' : '${formatPlate(plate)} ya estaba registrada'),
  ));
}
