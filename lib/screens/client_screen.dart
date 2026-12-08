import 'package:flutter/material.dart';

import '../models/device.dart';
import '../models/profile.dart';
import '../recording/recording_api.dart';
import '../recording/recording_monitor.dart';
import '../services/app_store.dart';
import '../services/nvr_channels.dart';
import '../services/update_service.dart';
import '../theme.dart';
import '../widgets/ambient.dart';
import '../widgets/client_ui.dart';
import '../widgets/text_prompt.dart';
import '../guide/guide_home_screen.dart';
import '../widgets/ui_kit.dart';
import '../features/day_summary_screen.dart';
import '../features/plates_screen.dart';
import '../features/voice_command.dart';
import 'device_form_screen.dart';
import 'discovery_screen.dart';
import 'health_screen.dart';
import 'move_devices_screen.dart';
import 'nvr_repair_screen.dart';
import 'pin_screen.dart';
import 'profile_editor_screen.dart';
import 'recording_screen.dart';
import 'settings_screen.dart';

/// Pestaña "Inicio" del cliente: su ficha, el estado de la instalación y las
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
    final text = await showTextPrompt(
      context,
      title: 'Notas de la instalación',
      label: 'Notas',
      initial: p.notes ?? '',
      hint: 'Ej: NVR en la bodega, disco de 2 TB…',
      minLines: 4,
      maxLines: 10,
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
              () => _push(context, DiscoveryScreen(store: store)), color: const Color(0xFF4C9AFF)),
          _Tool(Icons.add_circle_outline, 'Agregar equipo', 'Por IP, a mano',
              () => _push(context, DeviceFormScreen(store: store)), color: AppColors.live),
          _Tool(Icons.health_and_safety_outlined, 'Chequeo general', 'Hora, discos, grabación',
              () => _push(context, HealthScreen(store: store)), color: const Color(0xFF22D3EE)),
          _Tool(Icons.fiber_manual_record, 'Grabación', 'Dejar grabando', () => _recording(context),
              color: AppColors.danger),
          if (canRepair)
            _Tool(Icons.build_circle_outlined, 'Reparar canal', 'Cámara que no se ve en el NVR',
                () => _push(context, NvrRepairScreen(store: store)), color: AppColors.connecting),
        ];
        final watch = <_Tool>[
          _Tool(Icons.view_timeline_outlined, 'Resumen del día', 'Cada movimiento grabado, en fotos',
              () => _push(context, DaySummaryScreen(store: store)), color: const Color(0xFF9B8CFF)),
          _Tool(Icons.directions_car_filled_outlined, 'Patentes', 'Las que leyeron las cámaras',
              () => _push(context, PlatesScreen(store: store)), color: const Color(0xFFFFB020)),
          _Tool(Icons.mic_none_rounded, 'Comandos de voz', 'Di "muéstrame la entrada"',
              () => showVoiceCommand(context, store, onGoTo: onGoTo), color: const Color(0xFFFF5C7A)),
          _Tool(Icons.videocam_outlined, 'Ver en vivo', 'Mosaico de cámaras', () => onGoTo(0), color: AppColors.live),
        ];

        return AmbientBackground(
          child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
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
              FadeSlideIn(
                child: GlowCard(
                  color: profileColor(p),
                  strong: true,
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                  child: Row(
                    children: [
                      _Stat(value: devices.length, label: devices.length == 1 ? 'equipo' : 'equipos', icon: Icons.dns_outlined),
                      _StatDivider(),
                      _Stat(value: cams, label: cams == 1 ? 'cámara' : 'cámaras', icon: Icons.videocam_outlined),
                      _StatDivider(),
                      _Stat(
                        value: recording,
                        label: 'grabando',
                        icon: Icons.fiber_manual_record,
                        color: recording > 0 ? AppColors.danger : null,
                      ),
                    ],
                  ),
                ),
              ),
              if (devices.isNotEmpty) ...[
                const SizedBox(height: 10),
                FadeSlideIn(delay: 80, child: _InfoLine(
                  icon: standby == 0 ? Icons.wifi : Icons.wifi_off,
                  color: standby == 0 ? AppColors.live : AppColors.connecting,
                  text: standby == 0
                      ? 'Todos los equipos están en esta red'
                      : here == 0
                          ? 'Estás en otra red: los equipos de este cliente están en espera'
                          : '$here en esta red · $standby en espera (otra red)',
                )),
              ],
              if (devices.isEmpty) ...[
                const SizedBox(height: 16),
                _EmptyClient(
                  onDiscover: () => _push(context, DiscoveryScreen(store: store)),
                  onAdd: () => _push(context, DeviceFormScreen(store: store)),
                ),
              ],

              // --- Vigilar (funciones nuevas) -------------------------------------
              const _Section('Vigilar'),
              _ToolGrid(tools: watch, start: 120, badges: const {'Resumen del día': 'Nuevo', 'Patentes': 'Nuevo', 'Comandos de voz': 'Nuevo'}),

              // --- Herramientas -----------------------------------------------------
              const _Section('Herramientas'),
              _ToolGrid(tools: tools, start: 260),

              // --- Organizar --------------------------------------------------------
              if (devices.isNotEmpty) ...[
                const _Section('Organizar'),
                _Card(
                  children: [
                    if (networks > 1)
                      ListTile(
                        leading: const Icon(Icons.call_split, color: AppColors.connecting),
                        title: const Text('Separar por IP'),
                        subtitle: Text(
                          'Tiene equipos de $networks IP distintas: un cliente por cada una',
                          style: const TextStyle(color: AppColors.textMuted),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => splitProfileFlow(context, store, p),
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
                    leading: const Icon(Icons.menu_book_outlined),
                    title: const Text('Guía de configuración'),
                    subtitle: const Text(
                      'Paso a paso para dejarlas en Hik-Connect, DMSS y otras',
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _push(context, GuideHomeScreen(store: store)),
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

/// Cuadrícula de herramientas con el diseño nuevo (entran una tras otra).
class _ToolGrid extends StatelessWidget {
  const _ToolGrid({required this.tools, this.start = 0, this.badges = const {}});

  final List<_Tool> tools;
  final int start;
  final Map<String, String> badges;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return GridView(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        mainAxisExtent: 142,
      ),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        for (var i = 0; i < tools.length; i++)
          FadeSlideIn(
            delay: start + i * 60,
            child: ActionTile(
              icon: tools[i].icon,
              title: tools[i].title,
              subtitle: tools[i].subtitle,
              color: tools[i].color ?? accent,
              onTap: tools[i].onTap,
              badge: badges[tools[i].title],
            ),
          ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label, required this.icon, this.color});

  final int value;
  final String label;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.text;
    return Expanded(
      child: Column(
        children: [
          Icon(icon, size: 16, color: color ?? AppColors.textMuted),
          const SizedBox(height: 4),
          AnimatedCount(value, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: c, height: 1.1)),
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

class _StatDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 48, color: AppColors.border.withValues(alpha: 0.8));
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
  Widget build(BuildContext context) => SectionTitle(title);
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(color: Colors.transparent, child: Column(children: children)),
    );
  }
}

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
