import 'package:flutter/material.dart';

import '../models/device.dart';
import '../models/profile.dart';
import '../recording/recording_api.dart';
import '../recording/recording_monitor.dart';
import '../services/app_store.dart';
import '../services/nvr_channels.dart';
import '../services/update_service.dart';
import '../theme.dart';
import '../widgets/client_ui.dart';
import 'device_form_screen.dart';
import 'discovery_screen.dart';
import 'health_screen.dart';
import 'move_devices_screen.dart';
import 'nvr_repair_screen.dart';
import 'pin_screen.dart';
import 'profile_editor_screen.dart';
import 'recording_screen.dart';
import 'settings_screen.dart';

/// Pestaña "Cliente": su ficha, el estado de la instalación y las
/// herramientas del instalador a un toque.
class ClientScreen extends StatelessWidget {
  const ClientScreen({super.key, required this.store, required this.updates, required this.onGoTo});

  final AppStore store;
  final UpdateService updates;

  /// Cambia de pestaña (0 = En vivo, 1 = Equipos).
  final ValueChanged<int> onGoTo;

  Future<void> _push(BuildContext context, Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  Future<void> _recording(BuildContext context) async {
    final list = store.activeDevices.where(RecordingApi.supports).toList()
      ..sort((a, b) => (b.isRecorder ? 1 : 0) - (a.isRecorder ? 1 : 0));
    if (list.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('La grabación se configura en equipos Hikvision o Dahua de esta red.')),
      );
      return;
    }
    final Device? d = list.length == 1 ? list.first : await _pickDevice(context, list, 'Configurar grabación de…');
    if (d != null && context.mounted) await _push(context, RecordingScreen(store: store, device: d));
  }

  Future<Device?> _pickDevice(BuildContext context, List<Device> list, String title) {
    return showModalBottomSheet<Device>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              for (final d in list)
                ListTile(
                  leading: Icon(d.isRecorder ? Icons.dns_outlined : Icons.videocam_outlined),
                  title: Text(d.name),
                  subtitle: Text(
                    '${d.brand.label} · ${d.host}',
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(ctx).pop(d),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editNotes(BuildContext context, ClientProfile p) async {
    final controller = TextEditingController(text: p.notes ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Notas de la instalación'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 4,
          maxLines: 10,
          textCapitalization: TextCapitalization.sentences,
          decoration: fieldDecoration('Notas', hint: 'Ej: NVR en la bodega, disco de 2 TB…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(controller.text), child: const Text('Guardar')),
        ],
      ),
    );
    if (text != null) await store.saveProfile(p.copyWith(notes: text.trim()));
  }

  Future<void> _pin(BuildContext context, ClientProfile p) async {
    if (!p.hasPin) {
      final pin = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => PinScreen(profile: p, mode: PinMode.create)),
      );
      if (pin != null) {
        await store.saveProfile(p.withPin(pin));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('PIN activado')));
        }
      }
      return;
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.password),
              title: const Text('Cambiar PIN'),
              onTap: () => Navigator.of(ctx).pop('change'),
            ),
            ListTile(
              leading: const Icon(Icons.lock_open, color: AppColors.danger),
              title: const Text('Quitar PIN', style: TextStyle(color: AppColors.danger)),
              onTap: () => Navigator.of(ctx).pop('remove'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'change') {
      final pin = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => PinScreen(profile: p, mode: PinMode.create)),
      );
      if (pin != null) await store.saveProfile(p.withPin(pin));
    } else if (action == 'remove') {
      await store.saveProfile(p.withPin(null));
    }
  }

  /// Separa el cliente en uno por red, después de mostrar cómo quedará.
  Future<void> _split(BuildContext context, ClientProfile p) async {
    final buckets = store.networkBucketsOf(p.id);
    if (buckets.length < 2) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Separar por red'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Cada red (WiFi / IP) queda como un cliente aparte, con sus equipos y grupos:',
                style: TextStyle(height: 1.4),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < buckets.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(buckets[i].key == 'remote' ? Icons.public : Icons.wifi, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(buckets[i].label, style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text(
                              '${plural(buckets[i].devices.length, 'equipo', 'equipos')} · '
                              '${i == 0 ? 'se queda en "${p.name}"' : 'cliente nuevo'}',
                              style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              const Text(
                'Después puedes renombrar cada cliente o mover equipos a mano.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12.5),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Separar')),
        ],
      ),
    );
    if (ok != true) return;
    final n = await store.splitProfileByNetwork(p.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Listo: ${plural(n, 'cliente nuevo', 'clientes nuevos')} en la lista de clientes')),
    );
  }

  Future<void> _delete(BuildContext context, ClientProfile p) async {
    final nav = Navigator.of(context);
    if (await deleteProfileFlow(context, store, p)) nav.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, updates, RecordingMonitor.instance]),
      builder: (context, child) {
        final p = store.activeProfile;
        if (p == null) return const SizedBox.shrink();
        final devices = store.devices;
        final here = store.activeDevices.length;
        final standby = store.standbyDevices.length;
        final cams = store.cameraCountOf(p.id);
        final recording = RecordingMonitor.instance.countRecording(store.cameras);
        final canRepair = store.activeDevices.any(NvrChannels.supports);
        final networks = store.networkBucketsOf(p.id).length;

        final tools = <_Tool>[
          _Tool(Icons.wifi_find, 'Buscar cámaras', 'En la red WiFi actual',
              () => _push(context, DiscoveryScreen(store: store))),
          _Tool(Icons.add_circle_outline, 'Agregar equipo', 'Por IP, a mano',
              () => _push(context, DeviceFormScreen(store: store))),
          _Tool(Icons.health_and_safety_outlined, 'Chequeo general', 'Hora, discos, grabación',
              () => _push(context, HealthScreen(store: store))),
          _Tool(Icons.fiber_manual_record, 'Grabación', 'Dejar grabando', () => _recording(context),
              color: AppColors.danger),
          if (canRepair)
            _Tool(Icons.build_circle_outlined, 'Reparar canal', 'Cámara que no se ve en el NVR',
                () => _push(context, NvrRepairScreen(store: store))),
          _Tool(Icons.videocam_outlined, 'Ver en vivo', 'Mosaico de cámaras', () => onGoTo(0)),
        ];

        return Scaffold(
          appBar: AppBar(
            backgroundColor: AppColors.background,
            surfaceTintColor: Colors.transparent,
            toolbarHeight: 64,
            titleSpacing: 4,
            title: ClientAppBarTitle(
              store: store,
              subtitle: Text(p.contact ?? 'Ficha del cliente', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            actions: [
              IconButton(
                tooltip: 'Editar ficha',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => editProfile(context, store, p, alreadyUnlocked: true),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              // --- Estado -------------------------------------------------------
              Row(
                children: [
                  _Stat(value: '${devices.length}', label: devices.length == 1 ? 'equipo' : 'equipos'),
                  const SizedBox(width: 8),
                  _Stat(value: '$cams', label: cams == 1 ? 'cámara' : 'cámaras'),
                  const SizedBox(width: 8),
                  _Stat(
                    value: '$recording',
                    label: 'grabando',
                    color: recording > 0 ? AppColors.danger : null,
                    dot: recording > 0,
                  ),
                ],
              ),
              if (devices.isNotEmpty) ...[
                const SizedBox(height: 8),
                _InfoLine(
                  icon: standby == 0 ? Icons.wifi : Icons.wifi_off,
                  color: standby == 0 ? AppColors.live : AppColors.connecting,
                  text: standby == 0
                      ? 'Todos los equipos están en esta red'
                      : here == 0
                          ? 'Estás en otra red: los equipos de este cliente están en espera'
                          : '$here en esta red · $standby en espera (otra red)',
                ),
              ],
              if (devices.isEmpty) ...[
                const SizedBox(height: 16),
                _EmptyClient(
                  onDiscover: () => _push(context, DiscoveryScreen(store: store)),
                  onAdd: () => _push(context, DeviceFormScreen(store: store)),
                ),
              ],

              // --- Herramientas -----------------------------------------------------
              const _Section('Herramientas'),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.3,
                children: [for (final t in tools) _ToolTile(tool: t)],
              ),

              // --- Organizar --------------------------------------------------------
              if (devices.isNotEmpty) ...[
                const _Section('Organizar'),
                _Card(
                  children: [
                    if (networks > 1)
                      ListTile(
                        leading: const Icon(Icons.call_split, color: AppColors.connecting),
                        title: const Text('Separar por red'),
                        subtitle: Text(
                          'Este cliente tiene equipos de $networks redes distintas',
                          style: const TextStyle(color: AppColors.textMuted),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _split(context, p),
                      ),
                    ListTile(
                      leading: const Icon(Icons.drive_file_move_outline),
                      title: const Text('Mover equipos a otro cliente'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _push(context, MoveDevicesScreen(store: store)),
                    ),
                  ],
                ),
              ],

              // --- Ficha -------------------------------------------------------------
              const _Section('Contacto'),
              _Card(
                children: [
                  if (p.address == null && p.phone == null && p.contact == null)
                    ListTile(
                      leading: const Icon(Icons.contact_page_outlined),
                      title: const Text('Completar ficha'),
                      subtitle: const Text(
                        'Agrega dirección y teléfono para llamar o llegar con un toque',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => editProfile(context, store, p, alreadyUnlocked: true),
                    ),
                  if (p.contact != null)
                    ListTile(
                      leading: const Icon(Icons.person_outline),
                      title: Text(p.contact!),
                      subtitle: const Text('Contacto', style: TextStyle(color: AppColors.textMuted)),
                    ),
                  if (p.phone != null)
                    ListTile(
                      leading: const Icon(Icons.call_outlined),
                      title: Text(p.phone!),
                      subtitle: const Text('Toca para llamar', style: TextStyle(color: AppColors.textMuted)),
                      trailing: const Icon(Icons.call, color: AppColors.live),
                      onTap: () => callPhone(context, p.phone!),
                    ),
                  if (p.address != null)
                    ListTile(
                      leading: const Icon(Icons.place_outlined),
                      title: Text(p.address!),
                      subtitle: const Text('Abrir en el mapa', style: TextStyle(color: AppColors.textMuted)),
                      trailing: const Icon(Icons.directions, color: AppColors.live),
                      onTap: () => openMap(context, p.address!),
                    ),
                ],
              ),

              const _Section('Notas'),
              _Card(
                children: [
                  ListTile(
                    leading: const Icon(Icons.sticky_note_2_outlined),
                    title: Text(
                      (p.notes ?? '').trim().isEmpty ? 'Sin notas' : p.notes!.trim(),
                      style: TextStyle(
                        color: (p.notes ?? '').trim().isEmpty ? AppColors.textMuted : AppColors.text,
                        height: 1.4,
                      ),
                    ),
                    trailing: const Icon(Icons.edit_note),
                    onTap: () => _editNotes(context, p),
                  ),
                ],
              ),

              const _Section('Cliente y app'),
              _Card(
                children: [
                  ListTile(
                    leading: Icon(p.hasPin ? Icons.lock : Icons.lock_open_outlined),
                    title: Text(p.hasPin ? 'PIN activado' : 'Proteger con PIN'),
                    subtitle: Text(
                      p.hasPin ? 'Cambiar o quitar' : 'Pedir un PIN al abrir este cliente',
                      style: const TextStyle(color: AppColors.textMuted),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _pin(context, p),
                  ),
                  ListTile(
                    leading: Badge(
                      isLabelVisible: updates.hasUpdate,
                      child: const Icon(Icons.settings_outlined),
                    ),
                    title: const Text('Ajustes de la app'),
                    subtitle: Text(
                      updates.hasUpdate ? 'Hay una actualización' : 'Mosaico, color, actualizaciones',
                      style: const TextStyle(color: AppColors.textMuted),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _push(context, SettingsScreen(store: store, updates: updates)),
                  ),
                  ListTile(
                    leading: const Icon(Icons.people_alt_outlined),
                    title: const Text('Cambiar de cliente'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).popUntil((r) => r.isFirst),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Center(
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                  onPressed: () => _delete(context, p),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Borrar este cliente'),
                ),
              ),
              if (p.createdAt != null)
                Center(
                  child: Text(
                    'Creado ${relativeDay(p.createdAt)}',
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Tool {
  const _Tool(this.icon, this.title, this.subtitle, this.onTap, {this.color});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color? color;
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({required this.tool});

  final _Tool tool;

  @override
  Widget build(BuildContext context) {
    final color = tool.color ?? Theme.of(context).colorScheme.primary;
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: tool.onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(tool.icon, color: color, size: 21),
              ),
              const Spacer(),
              Text(
                tool.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              const SizedBox(height: 1),
              Text(
                tool.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label, this.color, this.dot = false});

  final String value;
  final String label;
  final Color? color;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (dot) ...[
                  Icon(Icons.fiber_manual_record, size: 12, color: color),
                  const SizedBox(width: 4),
                ],
                Text(
                  value,
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: color ?? AppColors.text),
                ),
              ],
            ),
            Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ],
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          fontSize: 12,
          letterSpacing: 1.1,
          fontWeight: FontWeight.w700,
          color: AppColors.textMuted,
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

/// Cliente nuevo, sin equipos: lo primero es buscarlos.
class _EmptyClient extends StatelessWidget {
  const _EmptyClient({required this.onDiscover, required this.onAdd});

  final VoidCallback onDiscover;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.rocket_launch_outlined, color: accent),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Empecemos', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Conéctate al WiFi del cliente y busca sus cámaras y NVR. Todo lo que agregues queda guardado solo en este cliente.',
            style: TextStyle(color: AppColors.textMuted, height: 1.4),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 50,
            child: FilledButton.icon(
              onPressed: onDiscover,
              icon: const Icon(Icons.wifi_find),
              label: const Text('Buscar cámaras en esta red', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(height: 6),
          TextButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Agregar manualmente'),
          ),
        ],
      ),
    );
  }
}
