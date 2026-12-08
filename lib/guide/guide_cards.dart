import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/device.dart';
import '../recording/recording_api.dart';
import '../recording/recording_monitor.dart';
import '../screens/device_form_screen.dart';
import '../screens/device_tools_screen.dart';
import '../screens/discovery_screen.dart';
import '../screens/recording_screen.dart';
import '../services/app_store.dart';
import '../services/cloud_access.dart';
import '../services/device_api.dart';
import '../services/device_clock.dart';
import '../services/network_config.dart';
import '../theme.dart';
import '../widgets/brand_badge.dart';
import '../widgets/client_ui.dart';
import '../widgets/rec_status.dart';
import '../widgets/text_prompt.dart';
import 'guide_content.dart';

/// Lo que se va sabiendo mientras se recorre una guía (equipo elegido,
/// código de verificación, número de serie...).
class GuideSession extends ChangeNotifier {
  GuideSession(this.store, this.guide);

  final AppStore store;
  final GuideInfo guide;

  String? _deviceId;
  String? verificationCode;
  String? serial;

  bool get hasClient => store.activeProfile != null;

  /// El equipo elegido, con sus datos al día.
  Device? get device => _deviceId == null ? null : store.deviceById(_deviceId!);

  set device(Device? d) {
    _deviceId = d?.id;
    serial = null;
    notifyListeners();
  }

  /// Equipos del cliente que sirven para esta guía.
  List<Device> get candidates {
    final b = guide.brand;
    final all = store.devices;
    if (b == null || b == Brand.onvif) return all;
    return all.where((d) => d.brand == b).toList();
  }

  void touch() => notifyListeners();
}

/// Caja de "CamPro lo hace por ti".
class ActionBox extends StatelessWidget {
  const ActionBox({super.key, required this.color, required this.title, required this.child, this.icon = Icons.auto_awesome});

  final Color color;
  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(1.4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(colors: [color.withValues(alpha: 0.85), color.withValues(alpha: 0.15)]),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(19)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title.toUpperCase(),
                    style: TextStyle(fontSize: 11.5, letterSpacing: 1, fontWeight: FontWeight.w800, color: color),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}

/// Línea de estado: ✓ / ✗ / ! / cargando, con texto.
class StatusLine extends StatelessWidget {
  const StatusLine.ok(this.text, {super.key}) : kind = 0;
  const StatusLine.bad(this.text, {super.key}) : kind = 1;
  const StatusLine.warn(this.text, {super.key}) : kind = 2;
  const StatusLine.busy(this.text, {super.key}) : kind = 3;
  const StatusLine.info(this.text, {super.key}) : kind = 4;

  final String text;
  final int kind;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (kind) {
      0 => (Icons.check_circle_rounded, AppColors.live),
      1 => (Icons.cancel_rounded, AppColors.danger),
      2 => (Icons.error_rounded, AppColors.connecting),
      4 => (Icons.info_outline_rounded, AppColors.textMuted),
      _ => (Icons.hourglass_top_rounded, AppColors.textMuted),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
            child: kind == 3
                ? const SizedBox(
                    key: ValueKey('busy'),
                    width: 18,
                    height: 18,
                    child: Padding(padding: EdgeInsets.all(2), child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : Icon(icon, key: ValueKey(kind), size: 18, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
        ],
      ),
    );
  }
}

/// Para los pasos que necesitan un equipo elegido.
class _NeedsDevice extends StatelessWidget {
  const _NeedsDevice({required this.session});

  final GuideSession session;

  @override
  Widget build(BuildContext context) {
    return StatusLine.info(session.hasClient
        ? 'Elige el equipo en el paso "Elige el equipo en CamPro" para que CamPro lo revise aquí. Si no, sigue los pasos de abajo en el monitor.'
        : 'Abre la guía desde un cliente (pestaña Inicio) para que CamPro haga esto por ti. Mientras, sigue los pasos de abajo.');
  }
}

Future<void> _push(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

/// El cuadro de "lo hace CamPro" que corresponde a cada paso.
class GuideActionCard extends StatelessWidget {
  const GuideActionCard({super.key, required this.action, required this.session});

  final GuideAction action;
  final GuideSession session;

  @override
  Widget build(BuildContext context) {
    final color = session.guide.color;
    return ListenableBuilder(
      listenable: Listenable.merge([session, session.store]),
      builder: (context, _) {
        final d = session.device;
        Widget body;
        String title = 'CamPro lo hace por ti';
        switch (action) {
          case GuideAction.pickDevice:
            title = 'Equipo que estás configurando';
            body = _PickDevice(session: session);
          case GuideAction.openWeb:
            title = 'Atajos';
            body = _OpenWeb(session: session);
          case GuideAction.network:
            body = d == null || !NetworkConfig.supports(d)
                ? (d == null ? _NeedsDevice(session: session) : const StatusLine.info('Este equipo se revisa desde su página web.'))
                : _NetworkCheck(key: ValueKey('net-${d.id}-${d.host}'), session: session, device: d);
          case GuideAction.clock:
            body = d == null ? _NeedsDevice(session: session) : _ClockCheck(key: ValueKey('clk-${d.id}'), device: d);
          case GuideAction.recording:
            body = d == null
                ? _NeedsDevice(session: session)
                : RecordingApi.supports(d)
                    ? _RecordingCheck(key: ValueKey('rec-${d.id}'), session: session, device: d)
                    : const StatusLine.info('En esta marca la grabación se configura en el monitor o la página web.');
          case GuideAction.cloud:
            body = d == null
                ? _NeedsDevice(session: session)
                : CloudAccess.supports(d)
                    ? _CloudCheck(key: ValueKey('cloud-${d.id}'), session: session, device: d)
                    : const StatusLine.info('En esta marca se activa en el monitor o la página web.');
          case GuideAction.addToApp:
            title = 'Para la app ${session.guide.appName}';
            body = d == null ? _NeedsDevice(session: session) : _AddToApp(key: ValueKey('add-${d.id}'), session: session, device: d);
          case GuideAction.saveNotes:
            title = 'Resumen de la instalación';
            body = _SaveNotes(session: session);
          case GuideAction.none:
            return const SizedBox.shrink();
        }
        return ActionBox(color: color, title: title, child: body);
      },
    );
  }
}

// --- Elegir el equipo -------------------------------------------------------------

class _PickDevice extends StatelessWidget {
  const _PickDevice({required this.session});

  final GuideSession session;

  Future<void> _afterAdding(BuildContext context, Future<void> Function() action) async {
    final before = {for (final d in session.candidates) d.id};
    await action();
    final added = session.candidates.where((d) => !before.contains(d.id)).toList();
    if (added.isNotEmpty) session.device = added.last;
  }

  @override
  Widget build(BuildContext context) {
    if (!session.hasClient) {
      return const StatusLine.info(
          'Abre la guía desde un cliente (pestaña Inicio) para elegir el equipo y que CamPro haga pasos por ti. Puedes seguir sin esto.');
    }
    final list = session.candidates;
    final selected = session.device;
    final accent = session.guide.color;
    final brand = session.guide.brand ?? Brand.hikvision;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (list.isEmpty)
          StatusLine.warn('Este cliente todavía no tiene equipos ${session.guide.name}. Búscalos en la red o agrégalos a mano.')
        else
          for (final d in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: d.id == selected?.id ? accent.withValues(alpha: 0.14) : AppColors.surfaceHigh,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: d.id == selected?.id ? accent : Colors.transparent, width: 1.4),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    session.device = d;
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        BrandBadge(brand: d.brand, size: 34),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(d.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text(
                                '${d.host} · ${d.isRecorder ? 'Grabador de ${d.channels} canales' : 'Cámara'}',
                                style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                          child: Icon(
                            d.id == selected?.id ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                            key: ValueKey(d.id == selected?.id),
                            color: d.id == selected?.id ? accent : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _afterAdding(context, () => _push(context, DiscoveryScreen(store: session.store))),
                icon: const Icon(Icons.wifi_find, size: 18),
                label: const Text('Buscar en la red'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _afterAdding(
                  context,
                  () => _push(
                    context,
                    DeviceFormScreen(
                      store: session.store,
                      template: Device(id: '', name: '', brand: brand, host: ''),
                    ),
                  ),
                ),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Agregar a mano'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// --- Página web ---------------------------------------------------------------------

class _OpenWeb extends StatelessWidget {
  const _OpenWeb({required this.session});

  final GuideSession session;

  @override
  Widget build(BuildContext context) {
    final d = session.device;
    final defaults = switch (session.guide.brand) {
      Brand.hikvision => ['192.168.1.64'],
      Brand.dahua => ['192.168.1.108'],
      _ => <String>[],
    };
    final targets = <(String, String)>[
      if (d != null) ('${d.name} (${d.host})', 'http://${d.host}${d.httpPort == 80 ? '' : ':${d.httpPort}'}'),
      for (final ip in defaults)
        if (d?.host != ip) ('IP de fábrica $ip', 'http://$ip'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (label, url) in targets)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: OutlinedButton.icon(
              onPressed: () async {
                if (!await openUri(url) && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo abrir $url')));
                }
              },
              icon: const Icon(Icons.open_in_browser_rounded, size: 18),
              label: Text('Abrir página web · $label', overflow: TextOverflow.ellipsis),
            ),
          ),
        if (session.hasClient)
          OutlinedButton.icon(
            onPressed: () => _push(context, DiscoveryScreen(store: session.store)),
            icon: const Icon(Icons.wifi_find, size: 18),
            label: const Text('Buscar equipos en esta red'),
          ),
        const SizedBox(height: 6),
        const StatusLine.info('Para que la IP de fábrica abra, tu celular debe estar en la misma red que el equipo (192.168.1.x).'),
      ],
    );
  }
}

// --- Red ------------------------------------------------------------------------------

class _NetworkCheck extends StatefulWidget {
  const _NetworkCheck({super.key, required this.session, required this.device});

  final GuideSession session;
  final Device device;

  @override
  State<_NetworkCheck> createState() => _NetworkCheckState();
}

class _NetworkCheckState extends State<_NetworkCheck> {
  NetSettings? _net;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final cfg = NetworkConfig(widget.device);
    try {
      final n = await cfg.read();
      if (mounted) setState(() => _net = n);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      cfg.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  static String? _subnet(String ip) {
    final p = ip.trim().split('.');
    return p.length == 4 ? '${p[0]}.${p[1]}.${p[2]}' : null;
  }

  @override
  Widget build(BuildContext context) {
    final n = _net;
    final phoneGw = widget.session.store.netInfo?.gateway;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy)
          const StatusLine.busy('Revisando la red del equipo…')
        else if (_error != null)
          StatusLine.bad('No se pudo leer: $_error')
        else if (n != null) ...[
          StatusLine.info('IP ${n.ip} · máscara ${n.mask}${n.mac == null ? '' : ' · MAC ${n.mac}'}'),
          if (n.dhcp)
            const StatusLine.warn('Usa DHCP: la IP puede cambiar si se reinicia el router. Mejor ponle una IP fija (o resérvala en el router).')
          else
            const StatusLine.ok('IP fija'),
          if (n.gateway.trim().isEmpty)
            const StatusLine.bad('Sin puerta de enlace: no sale a internet. Ponle la IP del router.')
          else if (_subnet(n.gateway) != _subnet(n.ip))
            StatusLine.bad('La puerta de enlace ${n.gateway} no es de la misma red que la IP ${n.ip}.')
          else if (phoneGw != null && phoneGw.isNotEmpty && _subnet(phoneGw) == _subnet(n.ip) && phoneGw != n.gateway)
            StatusLine.warn('Puerta de enlace ${n.gateway}, pero el router de este WiFi es $phoneGw. ¿Seguro que es el router?')
          else
            StatusLine.ok('Puerta de enlace ${n.gateway}'),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  await _push(context, DeviceToolsScreen(store: widget.session.store, device: widget.device));
                  if (mounted) _read();
                },
                icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
                label: const Text('Cambiar IP'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Revisar de nuevo',
              onPressed: _busy ? null : _read,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
      ],
    );
  }
}

// --- Hora -------------------------------------------------------------------------------

class _ClockCheck extends StatefulWidget {
  const _ClockCheck({super.key, required this.device});

  final Device device;

  @override
  State<_ClockCheck> createState() => _ClockCheckState();
}

class _ClockCheckState extends State<_ClockCheck> {
  Duration? _diff;
  String? _error;
  bool _busy = true;
  bool _fixing = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final clock = DeviceClock(widget.device);
    try {
      final t = await clock.read();
      if (mounted) setState(() => _diff = t?.difference(DateTime.now()));
      if (t == null && mounted) setState(() => _error = 'El equipo no informó su hora.');
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      clock.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fix() async {
    setState(() => _fixing = true);
    final clock = DeviceClock(widget.device);
    try {
      await clock.setToPhone();
      HapticFeedback.mediumImpact();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      clock.close();
      if (mounted) setState(() => _fixing = false);
    }
    await _read();
  }

  static String _fmt(Duration d) {
    final s = d.inSeconds.abs();
    final txt = s < 60
        ? '$s s'
        : s < 3600
            ? '${s ~/ 60} min'
            : s < 86400
                ? '${(s / 3600).toStringAsFixed(1)} h'
                : '${s ~/ 86400} días';
    return d.isNegative ? 'atrasada $txt' : 'adelantada $txt';
  }

  @override
  Widget build(BuildContext context) {
    final d = _diff;
    final ok = d != null && d.inSeconds.abs() <= 60;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy || _fixing)
          StatusLine.busy(_fixing ? 'Poniendo la hora del teléfono…' : 'Comparando la hora del equipo con la del teléfono…')
        else if (_error != null)
          StatusLine.bad(_error!)
        else if (d != null)
          ok ? StatusLine.ok('La hora está bien (${d.inSeconds.abs()} s de diferencia).') : StatusLine.bad('La hora está ${_fmt(d)}.'),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy || _fixing ? null : _fix,
                icon: const Icon(Icons.update_rounded, size: 18),
                label: Text(ok ? 'Volver a ponerla' : 'Poner la hora del teléfono'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Revisar de nuevo',
              onPressed: _busy ? null : _read,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const StatusLine.info('Igual activa NTP en el equipo: así se mantiene exacta sola.'),
      ],
    );
  }
}

// --- Grabación ------------------------------------------------------------------------

class _RecordingCheck extends StatefulWidget {
  const _RecordingCheck({super.key, required this.session, required this.device});

  final GuideSession session;
  final Device device;

  @override
  State<_RecordingCheck> createState() => _RecordingCheckState();
}

class _RecordingCheckState extends State<_RecordingCheck> {
  @override
  void initState() {
    super.initState();
    RecordingMonitor.instance.refresh([widget.device], force: true);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text('Estado: ', style: TextStyle(color: AppColors.textMuted)),
            RecStatusChip(device: widget.device),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: () async {
            await _push(context, RecordingScreen(store: widget.session.store, device: widget.device));
            RecordingMonitor.instance.refresh([widget.device], force: true);
          },
          icon: const Icon(Icons.fiber_manual_record_rounded, size: 18),
          label: const Text('Dejar grabando y ver los discos'),
        ),
      ],
    );
  }
}

// --- Nube (Hik-Connect / P2P) -------------------------------------------------------

class _CloudCheck extends StatefulWidget {
  const _CloudCheck({super.key, required this.session, required this.device});

  final GuideSession session;
  final Device device;

  @override
  State<_CloudCheck> createState() => _CloudCheckState();
}

class _CloudCheckState extends State<_CloudCheck> {
  CloudStatus? _status;
  String? _error;
  bool _busy = true;
  bool _waiting = false;
  int _waited = 0;
  bool _showCode = false;
  late final TextEditingController _code =
      TextEditingController(text: widget.session.verificationCode ?? generateVerificationCode());
  Timer? _poll;

  bool get _hik => widget.device.brand == Brand.hikvision;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<CloudStatus?> _fetch() async {
    final c = CloudAccess(widget.device);
    try {
      return await c.read();
    } finally {
      c.close();
    }
  }

  Future<void> _read() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await _fetch();
      if (!mounted) return;
      setState(() => _status = s);
      if (s?.verificationCode != null) {
        widget.session.verificationCode = s!.verificationCode;
        _code.text = s.verificationCode!;
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enable() async {
    if (_hik) {
      final problem = checkVerificationCode(_code.text);
      if (problem != null) {
        setState(() => _error = 'Código de verificación: $problem.');
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final c = CloudAccess(widget.device);
    try {
      await c.enable(code: _hik ? _code.text.trim() : null);
      if (_hik) widget.session.verificationCode = _code.text.trim();
      widget.session.touch();
      HapticFeedback.mediumImpact();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return;
    } finally {
      c.close();
      if (mounted) setState(() => _busy = false);
    }
    await _read();
    if (_hik && mounted && _status?.online != true) _startWaiting();
  }

  /// Revisa cada 4 s, hasta 2 minutos, si quedó en línea.
  void _startWaiting() {
    _poll?.cancel();
    setState(() {
      _waiting = true;
      _waited = 0;
    });
    _poll = Timer.periodic(const Duration(seconds: 4), (t) async {
      _waited += 4;
      CloudStatus? s;
      try {
        s = await _fetch();
      } catch (_) {}
      if (!mounted) return;
      if (s?.online == true) {
        t.cancel();
        HapticFeedback.heavyImpact();
        setState(() {
          _status = s;
          _waiting = false;
        });
      } else if (_waited >= 120) {
        t.cancel();
        setState(() {
          _status = s ?? _status;
          _waiting = false;
        });
      } else {
        setState(() => _status = s ?? _status);
      }
    });
  }

  Widget _codeField() {
    return TextField(
      controller: _code,
      textCapitalization: TextCapitalization.characters,
      style: const TextStyle(fontFamily: 'monospace', fontSize: 18, letterSpacing: 2, fontWeight: FontWeight.w700),
      decoration: fieldDecoration(
        'Código de verificación',
        helper: 'De 8 a 12 letras y números. Anótalo: Hik-Connect lo pide.',
        suffix: IconButton(
          tooltip: 'Generar otro',
          icon: const Icon(Icons.casino_outlined),
          onPressed: () => setState(() => _code.text = generateVerificationCode()),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    final name = widget.session.guide.cloudName;
    final enabled = s?.enabled == true;
    final online = s?.online;
    final children = <Widget>[];

    if (_busy && s == null) {
      children.add(StatusLine.busy('Revisando $name en el equipo…'));
    } else if (s != null) {
      if (!enabled) {
        children.add(StatusLine.bad('$name está desactivado.'));
      } else if (online == true) {
        children.add(StatusLine.ok('$name activado y EN LÍNEA. ¡Listo para la app!'));
      } else if (online == false) {
        children.add(_waiting
            ? StatusLine.busy('Activado. Esperando que se conecte a la nube… ($_waited s)')
            : const StatusLine.warn('Activado, pero FUERA DE LÍNEA. Revisa la puerta de enlace y el DNS (paso de Red) y que haya internet.'));
      } else {
        children.add(StatusLine.ok('$name activado.'));
        children.add(const StatusLine.info('Confirma en el monitor (Red → P2P) que el estado diga "En línea".'));
      }
    }
    if (_error != null) children.add(StatusLine.bad(_error!));

    if (_waiting) {
      children.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(minHeight: 6, value: _waited / 120),
        ),
      ));
    }

    if (_hik && enabled && online == true && widget.session.verificationCode != null) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 6),
        child: _CopyRow(label: 'Código de verificación', value: widget.session.verificationCode!),
      ));
    }

    // Activar (o reactivar con otro código).
    if (s != null && (!enabled || (_hik && (online != true || _showCode)))) {
      if (_hik) {
        children.add(const SizedBox(height: 10));
        children.add(_codeField());
      }
      children.add(const SizedBox(height: 10));
      children.add(FilledButton.icon(
        onPressed: _busy || _waiting ? null : _enable,
        icon: const Icon(Icons.cloud_upload_outlined, size: 18),
        label: Text(enabled ? 'Guardar código y reconectar' : 'Activar $name'),
      ));
      if (_hik) {
        children.add(const SizedBox(height: 4));
        children.add(const StatusLine.info('Al activarlo aceptas los términos de servicio de Hik-Connect, igual que en el monitor.'));
      }
    } else if (_hik && enabled && online == true && !_showCode) {
      children.add(Align(
        alignment: Alignment.centerLeft,
        child: TextButton(onPressed: () => setState(() => _showCode = true), child: const Text('Cambiar el código de verificación')),
      ));
    }

    children.add(Align(
      alignment: Alignment.centerRight,
      child: TextButton.icon(
        onPressed: _busy || _waiting ? null : _read,
        icon: const Icon(Icons.refresh_rounded, size: 18),
        label: const Text('Revisar de nuevo'),
      ),
    ));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}

// --- Agregar en la app ------------------------------------------------------------------

class _AddToApp extends StatefulWidget {
  const _AddToApp({super.key, required this.session, required this.device});

  final GuideSession session;
  final Device device;

  @override
  State<_AddToApp> createState() => _AddToAppState();
}

class _AddToAppState extends State<_AddToApp> {
  String? _full;
  String? _error;
  bool _busy = true;

  bool get _hik => widget.device.brand == Brand.hikvision;
  bool get _dahua => widget.device.brand == Brand.dahua;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = DeviceApi(widget.device);
    try {
      final info = await api.info();
      if (!mounted) return;
      setState(() => _full = info.serial);
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo leer el número de serie: $e');
    } finally {
      api.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.session.guide.appName;
    final short = _hik ? hikCloudSerial(_full) : _full?.trim();
    if (short != null) widget.session.serial = short;
    final code = widget.session.verificationCode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy)
          const StatusLine.busy('Leyendo el número de serie…')
        else if (_error != null)
          StatusLine.bad(_error!)
        else if (short == null)
          StatusLine.warn(_full == null
              ? 'El equipo no informó su número de serie: usa el de la etiqueta.'
              : 'Número completo: $_full. Usa los 9 caracteres que salen en la etiqueta o en Acceso a plataforma.')
        else ...[
          if (_hik || _dahua)
            Center(
              child: FadeInScale(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                  child: QrImageView(data: short, size: 190, backgroundColor: Colors.white),
                ),
              ),
            ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              'Escanéalo con $app desde el celular del cliente',
              style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
          ),
          const SizedBox(height: 10),
          _CopyRow(label: _hik ? 'Número de serie (9 caracteres)' : 'Número de serie (SN)', value: short),
          if (_hik && _full != null && _full != short)
            Padding(
              padding: const EdgeInsets.only(top: 2, left: 2),
              child: Text('Completo: $_full', style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
            ),
        ],
        if (_hik) ...[
          const SizedBox(height: 8),
          code != null
              ? _CopyRow(label: 'Código de verificación', value: code)
              : const StatusLine.info('Código de verificación: el que creaste al activar Hik-Connect.'),
        ],
        if (_dahua) ...[
          const SizedBox(height: 8),
          StatusLine.info('Usuario: ${widget.device.username}. Contraseña: la del equipo.'),
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => openUri('https://play.google.com/store/search?q=${Uri.encodeComponent(app)}&c=apps'),
          icon: const Icon(Icons.shop_outlined, size: 18),
          label: Text('Buscar $app en Play Store'),
        ),
      ],
    );
  }
}

/// Aparece creciendo un poco (para el QR).
class FadeInScale extends StatelessWidget {
  const FadeInScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutBack,
      builder: (context, v, child) => Opacity(
        opacity: v.clamp(0.0, 1.0),
        child: Transform.scale(scale: 0.85 + 0.15 * v, child: child),
      ),
      child: child,
    );
  }
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                SelectableText(
                  value,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: 1.5),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copiar',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: value));
              HapticFeedback.selectionClick();
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$label copiado')));
            },
          ),
        ],
      ),
    );
  }
}

// --- Resumen final -------------------------------------------------------------------

class _SaveNotes extends StatelessWidget {
  const _SaveNotes({required this.session});

  final GuideSession session;

  String _summary() {
    final now = DateTime.now();
    final date = '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
    final d = session.device;
    final g = session.guide;
    return [
      'Guía ${g.name} completada el $date.',
      if (d != null) 'Equipo: ${d.name} (${d.host}).',
      if (session.serial != null) 'N° de serie: ${session.serial}.',
      'App: ${g.appName}.',
      if (session.verificationCode != null) 'Código de verificación ${g.cloudName}: ${session.verificationCode}.',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary();
    final profile = session.store.activeProfile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(12)),
          child: Text(summary, style: const TextStyle(height: 1.45)),
        ),
        const SizedBox(height: 10),
        if (profile != null)
          FilledButton.icon(
            onPressed: () async {
              final text = await showTextPrompt(
                context,
                title: 'Guardar en las notas de ${profile.name}',
                label: 'Resumen',
                initial: summary,
                minLines: 4,
                maxLines: 10,
              );
              if (text == null || text.trim().isEmpty) return;
              final current = session.store.activeProfile ?? profile;
              final old = (current.notes ?? '').trim();
              await session.store.saveProfile(current.copyWith(notes: old.isEmpty ? text.trim() : '$old\n\n${text.trim()}'));
              HapticFeedback.mediumImpact();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Guardado en las notas del cliente')));
              }
            },
            icon: const Icon(Icons.save_alt_rounded, size: 18),
            label: const Text('Guardar en las notas del cliente'),
          )
        else
          OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: summary));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Resumen copiado')));
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('Copiar resumen'),
          ),
      ],
    );
  }
}
