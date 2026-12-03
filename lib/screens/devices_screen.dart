import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/device.dart';
import '../recording/recording_api.dart';
import '../recording/recording_monitor.dart';
import '../services/app_store.dart';
import '../theme.dart';
import '../widgets/client_ui.dart';
import '../widgets/brand_badge.dart';
import '../widgets/network_sheet.dart';
import '../widgets/rec_status.dart';
import 'device_form_screen.dart';
import 'device_tools_screen.dart';
import 'discovery_screen.dart';
import 'groups_tab.dart';
import 'health_screen.dart';
import 'profile_editor_screen.dart';
import 'recording_screen.dart';

/// Pestaña "Equipos": agregar, editar, eliminar y ordenar equipos,
/// y armar grupos de cámaras (pestaña interna "Grupos").
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.store});

  final AppStore store;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)
    ..addListener(() {
      if (mounted) setState(() {});
    });

  AppStore get store => widget.store;

  bool get _onGroups => _tabs.index == 1;

  /// Modo "seleccionar varios" (para mover o quitar equipos juntos).
  bool _selecting = false;
  final _sel = <String>{};

  void _startSelecting([String? first]) => setState(() {
        _selecting = true;
        _sel.clear();
        if (first != null) _sel.add(first);
      });

  void _stopSelecting() => setState(() {
        _selecting = false;
        _sel.clear();
      });

  void _toggle(String id) => setState(() => _sel.contains(id) ? _sel.remove(id) : _sel.add(id));

  Future<void> _moveSelected() async {
    final current = store.activeProfile;
    if (current == null || _sel.isEmpty) return;
    final n = _sel.length;
    final target = await pickTargetProfile(
      context,
      store,
      excludeId: current.id,
      title: 'Mover ${plural(n, 'equipo', 'equipos')} a…',
    );
    if (target == null || !mounted) return;
    await store.moveDevicesToProfile({..._sel}, target);
    if (!mounted) return;
    final name = store.profileById(target)?.name ?? 'otro cliente';
    _stopSelecting();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${plural(n, 'equipo movido', 'equipos movidos')} a "$name"')),
    );
  }

  Future<void> _deleteSelected() async {
    final n = _sel.length;
    if (n == 0) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Quitar ${plural(n, 'equipo', 'equipos')}'),
        content: const Text('Se quitan de la app. Las cámaras y el NVR no se modifican.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Quitar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    for (final id in {..._sel}) {
      await store.deleteDevice(id);
    }
    if (mounted) _stopSelecting();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => RecordingMonitor.instance.refresh(store.monitoredDevices));
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _openRecording(Device d) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => RecordingScreen(store: store, device: d)),
      );

  Future<void> _edit(BuildContext context, [Device? device]) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DeviceFormScreen(store: store, device: device),
      ),
    );
  }

  /// Tocar un equipo abre su ficha (información, grabación y herramientas).
  Future<void> _openFicha(BuildContext context, Device device) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => DeviceToolsScreen(store: store, device: device)),
    );
  }

  /// Menú «⋮» de cada equipo: lo que antes eran íconos sueltos (y el basurero a la vista).
  Widget _deviceMenu(BuildContext context, Device d) {
    return PopupMenuButton<String>(
      tooltip: 'Opciones del equipo',
      icon: const Icon(Icons.more_vert, color: AppColors.textMuted),
      onSelected: (v) => switch (v) {
        'ficha' => _openFicha(context, d),
        'editar' => _edit(context, d),
        'grabacion' => _openRecording(d),
        'eliminar' => _confirmDelete(context, d),
        _ => null,
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'ficha',
          child: ListTile(leading: Icon(Icons.build_outlined), title: Text('Ficha y herramientas'), contentPadding: EdgeInsets.zero),
        ),
        const PopupMenuItem(
          value: 'editar',
          child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Editar datos'), contentPadding: EdgeInsets.zero),
        ),
        if (RecordingApi.supports(d))
          const PopupMenuItem(
            value: 'grabacion',
            child: ListTile(leading: Icon(Icons.fiber_manual_record_outlined), title: Text('Grabación'), contentPadding: EdgeInsets.zero),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'eliminar',
          child: ListTile(
            leading: Icon(Icons.delete_outline, color: AppColors.danger),
            title: Text('Eliminar de la app', style: TextStyle(color: AppColors.danger)),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
    );
  }

  /// Accesos con nombre (antes eran solo íconos arriba, difíciles de adivinar).
  Widget _quickActions(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 2, 0, 10),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _discover(context),
              icon: const Icon(Icons.wifi_find, size: 18),
              label: const Text('Buscar en la red'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => HealthScreen(store: store)),
              ),
              icon: const Icon(Icons.health_and_safety_outlined, size: 18),
              label: const Text('Chequeo general'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _discover(BuildContext context) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => DiscoveryScreen(store: store)),
    );
  }

  Future<void> _confirmDelete(BuildContext context, Device device) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Eliminar equipo'),
        content: Text(
          '¿Quitar "${device.name}" de la app? La cámara no se modifica.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok == true) await store.deleteDevice(device.id);
  }

  Widget _card(BuildContext context, Device d, {Key? key}) {
    if (_selecting) return _selectCard(context, d, key: key);
    final channels = d.channels == 1 ? 'Cámara' : 'NVR · ${d.channels} canales';
    final here = store.isHere(d);
    final dup = store.duplicateOf(d);
    final network = d.network == Device.anyNetwork || !d.isLocalHost
        ? 'Cualquier red'
        : store.networkById(d.network)?.name;
    final tags = [
      if ((network != null && store.networks.length > 1) || !here) network ?? 'Sin red',
      if (!here) 'en espera',
      if (dup != null)
        dup.device.isRecorder && dup.device.host != d.host
            ? 'también es el canal ${dup.channel} de "${dup.device.name}"'
            : 'repetida (oculta)',
    ];
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: here && (dup == null || (dup.device.isRecorder && dup.device.host != d.host)) ? 1 : 0.55,
        child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            _openFicha(context, d);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 2, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BrandBadge(brand: d.brand, size: 40),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(d.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                      const SizedBox(height: 3),
                      Text(
                        '${d.brand.label} · $channels\n${d.host}${tags.isEmpty ? '' : ' · ${tags.join(' · ')}'}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppColors.textMuted, height: 1.35),
                      ),
                      if (RecordingApi.supports(d)) ...[
                        const SizedBox(height: 8),
                        RecStatusChip(device: d, compact: true, onTap: () => _openRecording(d)),
                      ],
                    ],
                  ),
                ),
                _deviceMenu(context, d),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  /// Tarjeta en modo selección: tocar marca o desmarca.
  Widget _selectCard(BuildContext context, Device d, {Key? key}) {
    final accent = Theme.of(context).colorScheme.primary;
    final on = _sel.contains(d.id);
    final kind = d.channels == 1 ? 'Cámara' : 'NVR · ${d.channels} canales';
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: on ? accent.withValues(alpha: 0.13) : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: on ? accent : Colors.transparent, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _toggle(d.id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
            child: Row(
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    on ? Icons.check_circle : Icons.radio_button_unchecked,
                    key: ValueKey(on),
                    size: 28,
                    color: on ? accent : AppColors.textMuted,
                  ),
                ),
                const SizedBox(width: 12),
                BrandBadge(brand: d.brand, size: 34),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${d.host} · $kind',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Lista para seleccionar: los equipos agrupados por IP, con "marcar todos".
  Widget _selectBody(BuildContext context) {
    final current = store.activeProfile;
    if (current == null) return const SizedBox.shrink();
    final buckets = store.networkBucketsOf(current.id);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(6, 0, 6, 6),
          child: Text(
            'Toca los equipos para marcarlos. Un NVR se mueve con todas sus cámaras.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12.5),
          ),
        ),
        for (final b in buckets) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 0, 4),
            child: Row(
              children: [
                Icon(b.key.startsWith('h:') ? Icons.public : Icons.lan_outlined, size: 16, color: AppColors.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${b.label} · ${b.devices.length}',
                    style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textMuted),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    final ids = b.devices.map((d) => d.id).toList();
                    if (ids.every(_sel.contains)) {
                      _sel.removeAll(ids);
                    } else {
                      _sel.addAll(ids);
                    }
                  }),
                  child: Text(b.devices.every((d) => _sel.contains(d.id)) ? 'Quitar marca' : 'Marcar todos'),
                ),
              ],
            ),
          ),
          for (final d in b.devices) _selectCard(context, d),
        ],
      ],
    );
  }

  PreferredSizeWidget _selectionBar(List<Device> devices) {
    final all = devices.isNotEmpty && devices.every((d) => _sel.contains(d.id));
    return AppBar(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      toolbarHeight: 64,
      automaticallyImplyLeading: false,
      leading: IconButton(
        tooltip: 'Terminar',
        icon: const Icon(Icons.close),
        onPressed: _stopSelecting,
      ),
      title: Text(
        _sel.isEmpty ? 'Selecciona equipos' : plural(_sel.length, 'seleccionado', 'seleccionados'),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(() {
            if (all) {
              _sel.clear();
            } else {
              _sel.addAll(devices.map((d) => d.id));
            }
          }),
          child: Text(all ? 'Ninguno' : 'Todos'),
        ),
        const SizedBox(width: 6),
      ],
    );
  }

  Widget _selectionActions() {
    final has = _sel.isNotEmpty;
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Row(
          children: [
            SizedBox(
              height: 50,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
                onPressed: has ? _deleteSelected : null,
                child: const Icon(Icons.delete_outline),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 50,
                child: FilledButton.icon(
                  onPressed: has ? _moveSelected : null,
                  icon: const Icon(Icons.drive_file_move_outline),
                  label: Text(
                    has ? 'Mover a otro cliente' : 'Marca equipos',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, child) {
        final devices = store.devices;
        final totalCameras = store.cameras.length;
        final groupCount = store.groups.length;

        if (_selecting) {
          // Se quitan de la selección los que ya no están (movidos o borrados).
          _sel.removeWhere((id) => !devices.any((d) => d.id == id));
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop) _stopSelecting();
            },
            child: Scaffold(
              appBar: _selectionBar(devices),
              body: _selectBody(context),
              bottomNavigationBar: _selectionActions(),
            ),
          );
        }

        return Scaffold(
          appBar: AppBar(
            backgroundColor: AppColors.background,
            surfaceTintColor: Colors.transparent,
            toolbarHeight: 64,
            titleSpacing: 4,
            title: ClientAppBarTitle(
              store: store,
              subtitle: Text(
                devices.isEmpty
                    ? 'Equipos · ninguno todavía'
                    : 'Equipos · ${devices.length} ${devices.length == 1 ? 'equipo' : 'equipos'} · '
                        '$totalCameras ${totalCameras == 1 ? 'cámara' : 'cámaras'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            actions: [
              if (devices.isNotEmpty && !_onGroups)
                IconButton(
                  tooltip: 'Seleccionar varios',
                  icon: const Icon(Icons.checklist_rtl),
                  onPressed: _startSelecting,
                ),
              const SizedBox(width: 4),
            ],
            bottom: TabBar(
              controller: _tabs,
              tabs: [
                Tab(text: devices.isEmpty ? 'Equipos' : 'Equipos · ${devices.length}'),
                Tab(text: groupCount == 0 ? 'Grupos' : 'Grupos · $groupCount'),
              ],
            ),
          ),
          floatingActionButton: (_onGroups && store.allCameras.isEmpty)
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => _onGroups ? GroupsTab.create(context, store) : _edit(context),
                  icon: Icon(_onGroups ? Icons.create_new_folder_outlined : Icons.add),
                  label: Text(_onGroups ? 'Nuevo grupo' : 'Agregar'),
                ),
          body: TabBarView(
            controller: _tabs,
            children: [
              _devicesBody(context, devices),
              GroupsTab(store: store),
            ],
          ),
        );
      },
    );
  }

  Widget _devicesBody(BuildContext context, List<Device> devices) {
    return devices.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Busca automáticamente las cámaras de tu WiFi, o toca "Agregar" '
                          'para sumar una a mano.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.textMuted, height: 1.45),
                        ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: () => _discover(context),
                          icon: const Icon(Icons.wifi_find),
                          label: const Text('Buscar en mi red'),
                        ),
                      ],
                    ),
                  ),
                )
              : (store.groupByBrand && store.brands.length > 1)
                  ? ListView(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 96),
                      children: [
                        _quickActions(context),
                        for (final brand in store.brands) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
                            child: Row(
                              children: [
                                BrandBadge(brand: brand, size: 24),
                                const SizedBox(width: 10),
                                Text(
                                  brand.label,
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                                ),
                                const Spacer(),
                                Text(
                                  '${devices.where((d) => d.brand == brand).length} equipos',
                                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                                ),
                              ],
                            ),
                          ),
                          for (final d in devices.where((d) => d.brand == brand)) _card(context, d),
                        ],
                        const Padding(
                          padding: EdgeInsets.fromLTRB(8, 8, 8, 0),
                          child: Text(
                            'Vista separada por marca. Para cambiar el orden, vuelve a "todas juntas" '
                            'en En vivo o en Ajustes.',
                            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                          ),
                        ),
                      ],
                    )
                  : ReorderableListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 96),
                      itemCount: devices.length,
                      onReorder: store.moveDevice,
                      header: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          NetworkBar(store: store),
                          _quickActions(context),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 0, 6),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Toca un equipo para ver su ficha. Mantén presionado y arrastra para ordenar el mosaico.',
                                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: _startSelecting,
                                  icon: const Icon(Icons.checklist_rtl, size: 18),
                                  label: const Text('Seleccionar'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      itemBuilder: (context, index) =>
                          _card(context, devices[index], key: ValueKey(devices[index].id)),
                    );
  }
}
