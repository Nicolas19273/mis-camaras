import 'package:flutter/material.dart';

import '../models/device.dart';
import '../services/app_store.dart';
import '../theme.dart';
import '../widgets/art.dart';
import '../widgets/ui_kit.dart';
import '../widgets/client_ui.dart';
import 'profile_editor_screen.dart';

/// Elegir equipos del cliente abierto y pasarlos a otro cliente.
class MoveDevicesScreen extends StatefulWidget {
  const MoveDevicesScreen({super.key, required this.store});

  final AppStore store;

  @override
  State<MoveDevicesScreen> createState() => _MoveDevicesScreenState();
}

class _MoveDevicesScreenState extends State<MoveDevicesScreen> {
  static const _newClient = '__nuevo__';

  final _selected = <String>{};
  String? _target;
  bool _busy = false;

  AppStore get store => widget.store;

  Future<void> _move() async {
    final current = store.activeProfile;
    if (current == null || _selected.isEmpty || _target == null) return;
    setState(() => _busy = true);
    try {
      var targetId = _target!;
      if (targetId == _newClient) {
        final p = await createProfile(context, store, enter: false);
        if (p == null) return;
        targetId = p.id;
      }
      final target = store.profileById(targetId);
      final n = _selected.length;
      await store.moveDevicesToProfile({..._selected}, targetId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${plural(n, 'equipo movido', 'equipos movidos')} a "${target?.name ?? 'otro cliente'}"')),
      );
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = store.activeProfile;
    if (current == null) return const Scaffold();
    final buckets = store.networkBucketsOf(current.id);
    final others = store.profiles.where((p) => p.id != current.id).toList();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        title: const Text('Mover a otro cliente'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
        children: [
          HeroHeader(
            art: LinkDiagram(
              nodes: [
                LinkNode(Icons.person_rounded, current.name),
                LinkNode(Icons.dns_rounded, _selected.isEmpty ? 'Equipos' : '${_selected.length} elegidos'),
                const LinkNode(Icons.person_add_alt_1_rounded, 'Otro cliente'),
              ],
              color: Theme.of(context).colorScheme.primary,
              height: 120,
            ),
            title: 'Mover equipos',
            subtitle: 'Marca los equipos que son de otro cliente. Se mueven con sus cámaras, nombres y contraseñas.',
          ),
          const SizedBox(height: 4),
          for (final b in buckets) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 0, 4),
              child: Row(
                children: [
                  Icon(b.key.startsWith('h:') ? Icons.public : Icons.lan_outlined, size: 16, color: AppColors.textMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      b.label,
                      style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textMuted),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      final ids = b.devices.map((d) => d.id);
                      if (ids.every(_selected.contains)) {
                        _selected.removeAll(ids);
                      } else {
                        _selected.addAll(ids);
                      }
                    }),
                    child: Text(b.devices.every((d) => _selected.contains(d.id)) ? 'Quitar todos' : 'Marcar todos'),
                  ),
                ],
              ),
            ),
            SurfaceCard(
              radius: 18,
              tint: b.devices.any((d) => _selected.contains(d.id)) ? Theme.of(context).colorScheme.primary : null,
              child: Column(
                children: [
                  for (final d in b.devices)
                    CheckboxListTile(
                      value: _selected.contains(d.id),
                      onChanged: (v) => setState(() => v == true ? _selected.add(d.id) : _selected.remove(d.id)),
                      secondary: IconTile(
                        icon: d.isRecorder ? Icons.dns_rounded : Icons.videocam_rounded,
                        color: _selected.contains(d.id) ? Theme.of(context).colorScheme.primary : AppColors.textMuted,
                        size: 38,
                      ),
                      title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${d.host} · ${d.brand.label}${d.isRecorder ? ' · ${d.channels} canales' : ''}',
                        style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _target,
                isExpanded: true,
                decoration: fieldDecoration('Mover a'),
                items: [
                  for (final p in others)
                    DropdownMenuItem(
                      value: p.id,
                      child: Row(
                        children: [
                          ClientAvatar(profile: p, size: 26),
                          const SizedBox(width: 10),
                          Expanded(child: Text(p.name, overflow: TextOverflow.ellipsis)),
                        ],
                      ),
                    ),
                  const DropdownMenuItem(
                    value: _newClient,
                    child: Row(
                      children: [
                        Icon(Icons.add_circle_outline, size: 26),
                        SizedBox(width: 10),
                        Text('Nuevo cliente…'),
                      ],
                    ),
                  ),
                ],
                onChanged: (v) => setState(() => _target = v),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: _busy || _selected.isEmpty || _target == null ? null : _move,
                  icon: const Icon(Icons.drive_file_move_outline),
                  label: Text(
                    _selected.isEmpty ? 'Marca equipos' : 'Mover ${plural(_selected.length, 'equipo', 'equipos')}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
