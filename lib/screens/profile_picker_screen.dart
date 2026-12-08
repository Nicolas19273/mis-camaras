import 'package:flutter/material.dart';

import '../models/profile.dart';
import '../services/app_store.dart';
import '../services/update_service.dart';
import '../theme.dart';
import '../widgets/ambient.dart';
import '../widgets/client_ui.dart';
import '../widgets/ui_kit.dart';
import '../widgets/update_sheet.dart';
import '../guide/guide_home_screen.dart';
import 'live_screen.dart' show UpdateBanner;
import 'profile_editor_screen.dart';
import 'profile_shell.dart';
import 'settings_screen.dart';

/// Pantalla de inicio: elegir o crear un cliente. Cada cliente guarda sus
/// propios equipos, cámaras y grupos.
class ProfilePickerScreen extends StatefulWidget {
  const ProfilePickerScreen({super.key, required this.store, required this.updates});

  final AppStore store;
  final UpdateService updates;

  @override
  State<ProfilePickerScreen> createState() => _ProfilePickerScreenState();
}

class _ProfilePickerScreenState extends State<ProfilePickerScreen> {
  final _search = TextEditingController();
  bool _opening = false;

  AppStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    // Busca actualizaciones al abrir la app, sin molestar si no hay.
    if (store.autoUpdate) {
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.updates.check());
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _open(ClientProfile p, {bool unlocked = false}) async {
    if (_opening) return;
    _opening = true;
    try {
      if (!unlocked && !await unlockProfile(context, p)) return;
      await store.openProfile(p.id);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => ProfileShell(store: store, updates: widget.updates)),
      );
      store.closeProfile();
    } finally {
      _opening = false;
    }
  }

  Future<void> _create() async {
    final p = await createProfile(context, store);
    if (p != null && mounted) await _open(p, unlocked: true);
  }

  void _settings() => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => SettingsScreen(store: store, updates: widget.updates)),
      );

  Future<void> _menu(ClientProfile p) async {
    final ips = store.networkBucketsOf(p.id).length;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: ClientAvatar(profile: p, size: 40),
              title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(_counts(p), style: const TextStyle(color: AppColors.textMuted)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.login),
              title: const Text('Abrir'),
              onTap: () => Navigator.of(ctx).pop('open'),
            ),
            if (ips > 1)
              ListTile(
                leading: const Icon(Icons.call_split, color: AppColors.connecting),
                title: const Text('Separar por IP'),
                subtitle: Text(
                  'Un cliente por cada IP ($ips en total)',
                  style: const TextStyle(color: AppColors.textMuted),
                ),
                onTap: () => Navigator.of(ctx).pop('split'),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Editar ficha y PIN'),
              onTap: () => Navigator.of(ctx).pop('edit'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.danger),
              title: const Text('Borrar cliente', style: TextStyle(color: AppColors.danger)),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'open':
        await _open(p);
      case 'edit':
        await editProfile(context, store, p);
      case 'delete':
        await deleteProfileFlow(context, store, p);
      case 'split':
        if (await unlockProfile(context, p, reason: 'Para separar este cliente') && mounted) {
          await splitProfileFlow(context, store, p);
        }
    }
  }

  String _counts(ClientProfile p) {
    final d = store.devicesOf(p.id).length;
    if (d == 0) return 'Sin equipos todavía';
    return '${plural(d, 'equipo', 'equipos')} · ${plural(store.cameraCountOf(p.id), 'cámara', 'cámaras')}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, widget.updates, _search]),
      builder: (context, child) {
        final all = store.profiles;
        final q = _search.text.trim().toLowerCase();
        final list = q.isEmpty
            ? all
            : all
                .where((p) => '${p.name} ${p.address ?? ''} ${p.contact ?? ''}'.toLowerCase().contains(q))
                .toList();

        return AmbientBackground(
          child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: _Header(
                    hasUpdate: widget.updates.hasUpdate,
                    onSettings: _settings,
                    onGuide: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => GuideHomeScreen(store: store)),
                    ),
                  ),
                ),
                if (widget.updates.hasUpdate)
                  SliverToBoxAdapter(
                    child: UpdateBanner(
                      text: widget.updates.summary,
                      action: widget.updates.isDownloaded ? 'Instalar' : 'Ver',
                      progress: widget.updates.state == UpdateState.downloading ? widget.updates.progress : null,
                      onTap: () => showUpdateSheet(context, widget.updates),
                    ),
                  ),
                if (all.length > 4)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: TextField(
                        controller: _search,
                        decoration: fieldDecoration(
                          'Buscar cliente',
                          suffix: q.isEmpty
                              ? const Icon(Icons.search)
                              : IconButton(icon: const Icon(Icons.close), onPressed: _search.clear),
                        ),
                      ),
                    ),
                  ),
                if (all.isEmpty)
                  SliverFillRemaining(hasScrollBody: false, child: _Welcome(onCreate: _create))
                else ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                      child: Text(
                        q.isEmpty
                            ? plural(all.length, 'cliente', 'clientes').toUpperCase()
                            : 'RESULTADOS (${list.length})',
                        style: const TextStyle(
                          fontSize: 12,
                          letterSpacing: 1.1,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 110),
                    sliver: SliverList.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final p = list[i];
                        return FadeSlideIn(
                          delay: 120 + (i < 8 ? i : 8) * 60,
                          child: _ClientCard(
                            profile: p,
                            counts: _counts(p),
                            empty: store.devicesOf(p.id).isEmpty,
                            onTap: () => _open(p),
                            onMenu: () => _menu(p),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
          floatingActionButton: all.isEmpty
              ? null
              : FloatingActionButton.extended(
                  onPressed: _create,
                  icon: const Icon(Icons.add),
                  label: const Text('Nuevo cliente', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
        ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.hasUpdate, required this.onSettings, required this.onGuide});

  final bool hasUpdate;
  final VoidCallback onSettings;
  final VoidCallback onGuide;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 8, 18),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [accent, accent.withValues(alpha: 0.55)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.videocam_rounded, color: Colors.black, size: 26),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: 'CamPro '),
                      TextSpan(text: 'Installer', style: TextStyle(fontWeight: FontWeight.w400)),
                    ],
                  ),
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
                ),
                SizedBox(height: 2),
                Text(
                  'Elige un cliente para ver y configurar sus cámaras',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Guía de configuración',
            onPressed: onGuide,
            icon: const Icon(Icons.menu_book_outlined),
          ),
          IconButton(
            tooltip: 'Ajustes de la app',
            onPressed: onSettings,
            icon: Badge(isLabelVisible: hasUpdate, child: const Icon(Icons.settings_outlined)),
          ),
        ],
      ),
    );
  }
}

class _ClientCard extends StatelessWidget {
  const _ClientCard({
    required this.profile,
    required this.counts,
    required this.empty,
    required this.onTap,
    required this.onMenu,
  });

  final ClientProfile profile;
  final String counts;
  final bool empty;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final color = profileColor(p);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GlowCard(
        color: color,
        strong: true,
        onTap: onTap,
        onLongPress: onMenu,
        padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
        child: Row(
              children: [
                ClientAvatar(profile: p, size: 50),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (p.hasPin) ...[
                            const SizedBox(width: 6),
                            const Icon(Icons.lock, size: 15, color: AppColors.textMuted),
                          ],
                        ],
                      ),
                      if (p.address != null) ...[
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            const Icon(Icons.place_outlined, size: 14, color: AppColors.textMuted),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                p.address!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                            empty ? Icons.add_circle_outline : Icons.videocam_outlined,
                            size: 15,
                            color: empty ? color : AppColors.text,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              counts,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: empty ? color : AppColors.text),
                            ),
                          ),
                          if (p.lastOpenedAt != null) ...[
                            const Text('  ·  ', style: TextStyle(color: AppColors.textMuted, fontSize: 13)),
                            Text(
                              relativeDay(p.lastOpenedAt),
                              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Opciones',
                  icon: const Icon(Icons.more_vert, color: AppColors.textMuted),
                  onPressed: onMenu,
                ),
              ],
            ),
      ),
    );
  }
}

/// Primera vez: todavía no hay clientes.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;

    Widget step(IconData icon, String title, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accent, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(text, style: const TextStyle(color: AppColors.textMuted, fontSize: 13, height: 1.35)),
                  ],
                ),
              ),
            ],
          ),
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Tus instalaciones, ordenadas por cliente',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, height: 1.2),
          ),
          const SizedBox(height: 22),
          step(Icons.person_add_alt_1, 'Crea el cliente', 'Nombre, dirección y teléfono. Con PIN si quieres.'),
          step(Icons.wifi_find, 'Busca sus cámaras', 'Conectado a su WiFi, la app encuentra cámaras y NVR.'),
          step(Icons.fact_check_outlined, 'Revisa y entrega', 'Mira en vivo, deja grabando y haz el chequeo general.'),
          const SizedBox(height: 18),
          SizedBox(
            height: 54,
            child: FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add),
              label: const Text('Crear el primer cliente', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}
