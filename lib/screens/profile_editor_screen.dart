import 'package:flutter/material.dart';

import '../features/plates.dart';
import '../models/profile.dart';
import '../services/app_store.dart';
import '../theme.dart';
import '../widgets/ui_kit.dart';
import '../widgets/art.dart';
import '../widgets/client_ui.dart';
import 'pin_screen.dart';

/// Crear o editar la ficha de un cliente.
class ProfileEditorScreen extends StatefulWidget {
  const ProfileEditorScreen({super.key, required this.store, this.profile, this.enterAfter = true});

  final AppStore store;

  /// Cliente nuevo: el botón dice "Crear y entrar" (true) o "Crear cliente".
  final bool enterAfter;

  /// null = cliente nuevo.
  final ClientProfile? profile;

  @override
  State<ProfileEditorScreen> createState() => _ProfileEditorScreenState();
}

class _ProfileEditorScreenState extends State<ProfileEditorScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.profile?.name ?? '');
  late final _address = TextEditingController(text: widget.profile?.address ?? '');
  late final _phone = TextEditingController(text: widget.profile?.phone ?? '');
  late final _contact = TextEditingController(text: widget.profile?.contact ?? '');
  late final _notes = TextEditingController(text: widget.profile?.notes ?? '');
  late int _color = widget.profile?.colorIndex ?? widget.store.profiles.length % profileColors.length;

  /// PIN nuevo elegido aquí ('' = quitarlo, null = sin cambios).
  String? _newPin;

  bool get _isNew => widget.profile == null;
  bool get _hasPin => _newPin == null ? (widget.profile?.hasPin ?? false) : _newPin!.isNotEmpty;

  @override
  void dispose() {
    for (final c in [_name, _address, _phone, _contact, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  ClientProfile get _preview => ClientProfile(
        id: widget.profile?.id ?? 'preview',
        name: _name.text.trim().isEmpty ? 'Cliente' : _name.text.trim(),
        colorIndex: _color,
      );

  Future<void> _togglePin(bool on) async {
    if (on) {
      final pin = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => PinScreen(profile: _preview, mode: PinMode.create)),
      );
      if (pin != null) setState(() => _newPin = pin);
    } else {
      setState(() => _newPin = '');
    }
  }

  Future<void> _changePin() async {
    final pin = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => PinScreen(profile: _preview, mode: PinMode.create)),
    );
    if (pin != null) setState(() => _newPin = pin);
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    String? clean(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final old = widget.profile;
    var p = ClientProfile(
      id: old?.id ?? 'p${DateTime.now().microsecondsSinceEpoch}',
      name: _name.text.trim(),
      address: clean(_address),
      phone: clean(_phone),
      contact: clean(_contact),
      notes: clean(_notes),
      colorIndex: _color,
      pinHash: old?.pinHash,
      pinSalt: old?.pinSalt,
      createdAt: old?.createdAt ?? DateTime.now(),
      lastOpenedAt: old?.lastOpenedAt,
    );
    if (_newPin != null) p = p.withPin(_newPin!.isEmpty ? null : _newPin);
    Navigator.of(context).pop(p);
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        title: Text(_isNew ? 'Nuevo cliente' : 'Editar cliente'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
          children: [
            Center(
              child: FadeSlideIn(
                child: GlowHalo(
                  color: profileColors[_color],
                  size: 140,
                  child: ListenableBuilder(
                    listenable: _name,
                    builder: (context, child) => ClientAvatar(profile: _preview, size: 76),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 40,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < profileColors.length; i++)
                    GestureDetector(
                      onTap: () => setState(() => _color = i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        margin: const EdgeInsets.symmetric(horizontal: 5),
                        width: i == _color ? 30 : 24,
                        height: i == _color ? 30 : 24,
                        decoration: BoxDecoration(
                          color: profileColors[i],
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: i == _color ? AppColors.text : Colors.transparent,
                            width: 2.5,
                          ),
                          boxShadow: i == _color
                              ? [BoxShadow(color: profileColors[i].withValues(alpha: 0.6), blurRadius: 12)]
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _name,
              autofocus: _isNew,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: fieldDecoration('Nombre del cliente', hint: 'Ej: Ferretería López, Casa Pérez'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Ponle un nombre' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _address,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              decoration: fieldDecoration('Dirección (opcional)', hint: 'Para abrirla en el mapa'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _contact,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: fieldDecoration('Contacto', hint: 'Nombre'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.next,
                    decoration: fieldDecoration('Teléfono', hint: '+56 9…'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _notes,
              minLines: 3,
              maxLines: 8,
              textCapitalization: TextCapitalization.sentences,
              decoration: fieldDecoration(
                'Notas de la instalación',
                hint: 'Ej: NVR en la bodega, disco de 2 TB, horario para entrar…',
              ),
            ),
            const SizedBox(height: 20),
            SurfaceCard(
              tint: _hasPin ? Theme.of(context).colorScheme.primary : null,
              child: Column(
                children: [
                  SwitchListTile(
                    value: _hasPin,
                    onChanged: _togglePin,
                    secondary: Icon(_hasPin ? Icons.lock : Icons.lock_open_outlined,
                        color: _hasPin ? accent : AppColors.textMuted),
                    title: const Text('Proteger con PIN'),
                    subtitle: const Text(
                      'Se pide al abrir este cliente. Si lo olvidas, solo se puede borrar el cliente.',
                      style: TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                    ),
                  ),
                  if (_hasPin && !_isNew)
                    ListTile(
                      leading: const SizedBox(width: 24),
                      title: const Text('Cambiar PIN'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _changePin,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: _save,
              icon: Icon(_isNew ? Icons.arrow_forward : Icons.check),
              label: Text(
                _isNew ? (widget.enterAfter ? 'Crear y entrar' : 'Crear cliente') : 'Guardar',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- Acciones comunes sobre un cliente -----------------------------------------

/// Pide el PIN si el cliente lo tiene. true = puede seguir.
Future<bool> unlockProfile(BuildContext context, ClientProfile p, {String? reason}) async {
  if (!p.hasPin) return true;
  final ok = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => PinScreen(profile: p, mode: PinMode.unlock, reason: reason)),
  );
  return ok == true;
}

/// Crea un cliente nuevo. Devuelve el creado (ya guardado) o null.
Future<ClientProfile?> createProfile(BuildContext context, AppStore store, {bool enter = true}) async {
  final p = await Navigator.of(context).push<ClientProfile>(
    MaterialPageRoute(builder: (_) => ProfileEditorScreen(store: store, enterAfter: enter)),
  );
  if (p == null) return null;
  await store.saveProfile(p);
  return p;
}

/// Edita la ficha (pide el PIN antes si tiene).
Future<void> editProfile(BuildContext context, AppStore store, ClientProfile p, {bool alreadyUnlocked = false}) async {
  if (!alreadyUnlocked && !await unlockProfile(context, p, reason: 'Para editar la ficha')) return;
  if (!context.mounted) return;
  final edited = await Navigator.of(context).push<ClientProfile>(
    MaterialPageRoute(builder: (_) => ProfileEditorScreen(store: store, profile: p)),
  );
  if (edited != null) await store.saveProfile(edited);
}

/// Borra el cliente con sus equipos, después de confirmar. true = borrado.
Future<bool> deleteProfileFlow(BuildContext context, AppStore store, ClientProfile p) async {
  final devices = store.devicesOf(p.id).length;
  final cams = store.cameraCountOf(p.id);
  final controller = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        // Con PIN (o con equipos) se pide escribir el nombre, para no borrar por error.
        final needsName = p.hasPin || devices > 0;
        final typedOk = !needsName || controller.text.trim().toLowerCase() == p.name.trim().toLowerCase();
        return AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('¿Borrar "${p.name}"?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                devices == 0
                    ? 'El cliente no tiene equipos.'
                    : 'Se borran de la app ${plural(devices, 'equipo', 'equipos')} '
                        '(${plural(cams, 'cámara', 'cámaras')}), sus grupos y sus claves. '
                        'Las cámaras y el NVR no se tocan: siguen funcionando igual.',
                style: const TextStyle(height: 1.4),
              ),
              if (needsName) ...[
                const SizedBox(height: 14),
                Text('Escribe el nombre para confirmar:',
                    style: const TextStyle(color: AppColors.textMuted, fontSize: 13)),
                const SizedBox(height: 6),
                TextField(
                  controller: controller,
                  autofocus: true,
                  onChanged: (_) => setLocal(() {}),
                  decoration: fieldDecoration(p.name),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.white),
              onPressed: typedOk ? () => Navigator.of(ctx).pop(true) : null,
              child: const Text('Borrar'),
            ),
          ],
        );
      },
    ),
  );
  // (El controlador no se libera aquí: el diálogo aún se está cerrando.)
  if (ok != true) return false;
  await store.deleteProfile(p.id);
  await PlateStore.deleteAll(p.id);
  return true;
}

/// Separa el cliente en uno por IP, después de mostrar cómo quedará.
Future<void> splitProfileFlow(BuildContext context, AppStore store, ClientProfile p) async {
  final buckets = store.networkBucketsOf(p.id);
  if (buckets.length < 2) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('Separar por IP'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Los equipos con IP parecida (los mismos tres primeros números) quedan juntos, cada grupo como un cliente aparte:',
              style: TextStyle(height: 1.4),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < buckets.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(buckets[i].key.startsWith('h:') ? Icons.public : Icons.lan_outlined, size: 18),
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
              'Después renombras cada cliente con el lápiz o mueves equipos a mano.',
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

/// Elegir a qué cliente mandar algo (o crear uno nuevo). Devuelve su id.
Future<String?> pickTargetProfile(BuildContext context, AppStore store, {String? excludeId, required String title}) async {
  const newClient = '__nuevo__';
  final others = store.profiles.where((p) => p.id != excludeId).toList();
  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
            for (final p in others)
              ListTile(
                leading: ClientAvatar(profile: p, size: 40),
                title: Row(
                  children: [
                    Flexible(child: Text(p.name, overflow: TextOverflow.ellipsis)),
                    if (p.hasPin) ...[
                      const SizedBox(width: 6),
                      const Icon(Icons.lock, size: 14, color: AppColors.textMuted),
                    ],
                  ],
                ),
                subtitle: Text(
                  store.devicesOf(p.id).isEmpty
                      ? 'Sin equipos'
                      : '${plural(store.devicesOf(p.id).length, 'equipo', 'equipos')} · '
                          '${plural(store.cameraCountOf(p.id), 'cámara', 'cámaras')}',
                  style: const TextStyle(color: AppColors.textMuted),
                ),
                onTap: () => Navigator.of(ctx).pop(p.id),
              ),
            ListTile(
              leading: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(Icons.add),
              ),
              title: const Text('Nuevo cliente…', style: TextStyle(fontWeight: FontWeight.w600)),
              onTap: () => Navigator.of(ctx).pop(newClient),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (choice != newClient) return choice;
  if (!context.mounted) return null;
  final p = await createProfile(context, store, enter: false);
  return p?.id;
}
