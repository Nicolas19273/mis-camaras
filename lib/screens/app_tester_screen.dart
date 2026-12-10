import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/device.dart';
import '../services/app_store.dart';
import '../services/app_tester.dart';
import '../theme.dart';
import '../widgets/brand_badge.dart';
import '../widgets/ui_kit.dart';

/// Modo tester: deja un equipo Hikvision o Dahua listo para Hik-Connect o DMSS.
/// Se entra con un equipo ya guardado ([device]) o escribiendo su IP.
class AppTesterScreen extends StatefulWidget {
  const AppTesterScreen({super.key, this.device, this.store, this.autoStart = false});

  final Device? device;
  final AppStore? store;

  /// Empieza a probar apenas abre (si ya hay equipo).
  final bool autoStart;

  @override
  State<AppTesterScreen> createState() => _AppTesterScreenState();
}

enum _BrandChoice { auto, hikvision, dahua }

class _AppTesterScreenState extends State<AppTesterScreen> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '80');
  final _user = TextEditingController(text: 'admin');
  final _pass = TextEditingController();
  var _brand = _BrandChoice.auto;
  bool _showPass = false;

  AppTester? _tester;

  /// Para las pruebas automáticas: el probador en uso.
  AppTester? get probador => _tester;
  bool _busy = false;
  String? _status;
  String? _error;
  String? _finalNote;

  @override
  void initState() {
    super.initState();
    final d = widget.device;
    if (d != null) _fill(d);
    if (widget.autoStart && d != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _untilGood());
    }
  }

  void _fill(Device d) {
    _host.text = d.host;
    _port.text = '${d.httpPort}';
    _user.text = d.username;
    _pass.text = d.password;
    _brand = d.brand == Brand.dahua
        ? _BrandChoice.dahua
        : d.brand == Brand.hikvision
            ? _BrandChoice.hikvision
            : _BrandChoice.auto;
  }

  @override
  void dispose() {
    _tester?.close();
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  /// Arma el probador con lo que está escrito (reconoce la marca si hace falta).
  Future<AppTester?> _prepare() async {
    final host = _host.text.trim().replaceFirst(RegExp(r'^https?://'), '').split('/').first;
    final port = int.tryParse(_port.text.trim()) ?? 80;
    if (host.isEmpty) {
      setState(() => _error = 'Escribe la IP del equipo.');
      return null;
    }
    Brand? brand = switch (_brand) {
      _BrandChoice.hikvision => Brand.hikvision,
      _BrandChoice.dahua => Brand.dahua,
      _BrandChoice.auto => null,
    };
    if (brand == null) {
      setState(() => _status = 'Reconociendo la marca…');
      brand = await AppTester.detectBrand(host, port);
      if (brand == null) {
        setState(() {
          _status = null;
          _error = 'No pude reconocer la marca en $host:$port. Revisa la IP o elige Hikvision o Dahua.';
        });
        return null;
      }
      setState(() => _brand = brand == Brand.dahua ? _BrandChoice.dahua : _BrandChoice.hikvision);
    }
    final Brand chosen = brand ?? Brand.hikvision;
    final same = _tester;
    if (same != null &&
        same.device.host == host &&
        same.device.httpPort == port &&
        same.device.brand == chosen &&
        same.device.username == _user.text.trim() &&
        same.device.password == _pass.text) {
      return same;
    }
    same?.close();
    final base = widget.device;
    final device = Device(
      id: base?.id ?? 'tester',
      name: base?.name ?? 'Equipo en prueba',
      brand: chosen,
      host: host,
      httpPort: port,
      rtspPort: base?.rtspPort ?? 554,
      username: _user.text.trim().isEmpty ? 'admin' : _user.text.trim(),
      password: _pass.text,
      channels: base?.channels ?? 1,
    );
    return _tester = AppTester(device);
  }

  Future<void> _runOnce() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _finalNote = null;
    });
    try {
      final t = await _prepare();
      if (t == null) return;
      setState(() => _status = 'Revisando…');
      await t.run(onChange: _refresh);
      _finalNote = _summaryNote(t);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  /// Revisa, arregla lo que puede, espera y vuelve a revisar (hasta 4 veces).
  Future<void> _untilGood() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _finalNote = null;
    });
    final errors = <String>[];
    try {
      final t = await _prepare();
      if (t == null) return;
      for (var round = 1; round <= 4; round++) {
        setState(() => _status = 'Prueba $round de 4: revisando…');
        await t.run(onChange: _refresh);
        final pending = t.items.where((i) => i.needsFix && i.auto).toList();
        if (pending.isEmpty || round == 4) break;
        setState(() => _status = 'Prueba $round de 4: arreglando ${pending.length} ${pending.length == 1 ? 'cosa' : 'cosas'}…');
        final cloudWasOff = t.cloudEnabled == false;
        errors.addAll(await t.fixAll(onChange: _refresh));
        if (t.hik && (cloudWasOff || t.cloudOnline == false) && t.cloudEnabled == true) {
          setState(() => _status = 'Esperando que el equipo se conecte a Hik-Connect…');
          await t.waitCloudOnline(onTick: (s) {
            if (mounted) setState(() => _status = 'Esperando que el equipo se conecte a Hik-Connect… ($s s)');
          });
        } else {
          setState(() => _status = 'Dejando que el equipo aplique los cambios…');
          await Future<void>.delayed(const Duration(seconds: 4));
        }
      }
      _finalNote = _summaryNote(t, errors: errors);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  String _summaryNote(AppTester t, {List<String> errors = const []}) {
    final bad = t.items.where((i) => i.level == TestLevel.bad).length;
    final warn = t.items.where((i) => i.level == TestLevel.warn).length;
    final lines = <String>[
      if (bad == 0 && warn == 0) 'Todo listo para ${t.app}.',
      if (bad > 0) '$bad ${bad == 1 ? 'cosa impide' : 'cosas impiden'} que ${t.app} funcione bien.',
      if (bad == 0 && warn > 0) 'Funciona; ${warn == 1 ? 'queda 1 detalle' : 'quedan $warn detalles'} por mejorar.',
      ...errors,
    ];
    return lines.join('\n');
  }

  Future<void> _fixOne(TestItem item) async {
    final t = _tester;
    if (t == null || _busy) return;
    setState(() => _busy = true);
    try {
      await t.fix(item);
    } catch (e) {
      _snack('${item.title}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fixAll() async {
    final t = _tester;
    if (t == null || _busy) return;
    setState(() {
      _busy = true;
      _status = 'Arreglando…';
    });
    try {
      final errors = await t.fixAll(onChange: _refresh);
      setState(() => _status = 'Revisando de nuevo…');
      await Future<void>.delayed(const Duration(seconds: 3));
      await t.run(onChange: _refresh);
      _finalNote = _summaryNote(t, errors: errors);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  /// Reinicia el equipo (algunos cambios lo piden) y vuelve a revisar.
  Future<void> _reboot() async {
    final t = _tester;
    if (t == null || _busy) return;
    setState(() {
      _busy = true;
      _status = 'Reiniciando el equipo…';
    });
    try {
      final back = await t.rebootAndWait(onTick: (s) {
        if (mounted) setState(() => _status = 'Reiniciando el equipo… ($s s)');
      });
      if (!back) {
        _finalNote = 'El equipo no volvió a responder en 4 minutos. Revisa que esté encendido y en la misma IP.';
        return;
      }
      setState(() => _status = 'Revisando de nuevo…');
      await t.run(onChange: _refresh);
      _finalNote = _summaryNote(t);
    } catch (e) {
      _snack('No se pudo reiniciar: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  Future<void> _undo(TestChange c) async {
    final t = _tester;
    if (t == null || _busy) return;
    setState(() => _busy = true);
    try {
      await t.undo(c);
      _snack('Deshecho: ${c.title}');
    } catch (e) {
      _snack('No se pudo deshacer: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openWeb() async {
    final host = _host.text.trim();
    if (host.isEmpty) return;
    final port = int.tryParse(_port.text.trim()) ?? 80;
    final uri = Uri.parse('http://$host${port == 80 ? '' : ':$port'}');
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) _snack('No se pudo abrir el navegador.');
    } catch (_) {
      _snack('No se pudo abrir el navegador.');
    }
  }

  Future<void> _share() async {
    final t = _tester;
    if (t == null) return;
    final buffer = StringBuffer('Modo tester ${t.app} · ${t.device.brand.label} ${t.device.host}\n');
    for (final i in t.items) {
      final mark = switch (i.level) {
        TestLevel.ok => '✅',
        TestLevel.warn => '⚠️',
        TestLevel.bad => '❌',
        _ => 'ℹ️',
      };
      buffer.writeln('$mark ${i.title}: ${i.text}');
    }
    if (t.changes.isNotEmpty) {
      buffer.writeln('\nCambios hechos:');
      for (final c in t.changes) {
        buffer.writeln('• ${c.title}: ${c.detail}${c.undone ? ' (deshecho)' : ''}');
      }
    }
    buffer.writeln('\n${const JsonEncoder.withIndent('  ').convert(t.report())}');
    await Share.share(buffer.toString(), subject: 'Prueba ${t.app} ${t.device.host}');
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    _snack('$what copiado');
  }

  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final t = _tester;
    final accent = Theme.of(context).colorScheme.primary;
    final saved = [
      for (final d in widget.store?.devices ?? const <Device>[])
        if (d.brand == Brand.hikvision || d.brand == Brand.dahua) d,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Modo tester'),
        actions: [
          if (t != null && t.items.isNotEmpty)
            IconButton(tooltip: 'Compartir informe', icon: const Icon(Icons.ios_share_rounded), onPressed: _share),
        ],
      ),
      // Lo que está haciendo, siempre a la vista aunque la lista esté abajo.
      bottomNavigationBar: _status == null
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 12),
                    Expanded(child: Text(_status!, key: const Key('tester-estado'))),
                  ],
                ),
              ),
            ),
      body: ListView(
        key: const Key('tester-lista'),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 40),
        children: [
          GlowCard(
            color: accent,
            strong: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconTile(icon: Icons.fact_check_rounded, color: accent, size: 48),
                const SizedBox(width: 14),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Listo para DMSS y Hik-Connect',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      SizedBox(height: 4),
                      Text(
                        'Revisa el equipo por su IP como lo haría su página web: nube, internet, hora, '
                        'video y alertas. Arregla lo que encuentre y te muestra cada cambio para deshacerlo.',
                        style: TextStyle(color: AppColors.textMuted, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _form(saved),
          const SizedBox(height: 12),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
            ),
          if (t != null && t.items.isNotEmpty) ...[
            _summary(t),
            const SizedBox(height: 10),
            for (final item in t.items) _itemCard(item),
            if (t.changes.isNotEmpty) ...[
              const SizedBox(height: 14),
              const SectionLabel('Cambios hechos'),
              for (final c in t.changes) _changeCard(c),
            ],
            if (t.info != null) ...[
              const SizedBox(height: 14),
              SectionLabel('Agregar en ${t.app}'),
              _addCard(t),
            ],
          ],
        ],
      ),
    );
  }

  Widget _form(List<Device> saved) {
    final enabled = !_busy;
    return SurfaceCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (saved.isNotEmpty && widget.device == null) ...[
              const Text('Tus equipos', style: TextStyle(color: AppColors.textMuted)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final d in saved.take(12))
                    ActionChip(
                      avatar: BrandBadge(brand: d.brand, size: 18),
                      label: Text(d.name),
                      onPressed: enabled ? () => setState(() => _fill(d)) : null,
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: const Key('tester-ip'),
                    controller: _host,
                    enabled: enabled,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(labelText: 'IP del equipo', hintText: '192.168.1.64'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('tester-puerto'),
                    controller: _port,
                    enabled: enabled,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Puerto web'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('tester-usuario'),
                    controller: _user,
                    enabled: enabled,
                    decoration: const InputDecoration(labelText: 'Usuario'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('tester-clave'),
                    controller: _pass,
                    enabled: enabled,
                    obscureText: !_showPass,
                    decoration: InputDecoration(
                      labelText: 'Contraseña',
                      suffixIcon: IconButton(
                        icon: Icon(_showPass ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                        onPressed: () => setState(() => _showPass = !_showPass),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SegmentedButton<_BrandChoice>(
              segments: const [
                ButtonSegment(value: _BrandChoice.auto, label: Text('Detectar'), icon: Icon(Icons.auto_fix_high_rounded)),
                ButtonSegment(value: _BrandChoice.hikvision, label: Text('Hikvision')),
                ButtonSegment(value: _BrandChoice.dahua, label: Text('Dahua')),
              ],
              selected: {_brand},
              onSelectionChanged: enabled ? (s) => setState(() => _brand = s.first) : null,
              showSelectedIcon: false,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('tester-hasta-que-quede-bien'),
              onPressed: enabled ? _untilGood : null,
              icon: const Icon(Icons.autorenew_rounded),
              label: const Text('Probar y arreglar hasta que quede bien'),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('tester-solo-revisar'),
                    onPressed: enabled ? _runOnce : null,
                    icon: const Icon(Icons.search_rounded),
                    label: const Text('Solo revisar'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openWeb,
                    icon: const Icon(Icons.open_in_browser_rounded),
                    label: const Text('Página web'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _summary(AppTester t) {
    final ok = t.items.where((i) => i.level == TestLevel.ok).length;
    final warn = t.items.where((i) => i.level == TestLevel.warn).length;
    final bad = t.items.where((i) => i.level == TestLevel.bad).length;
    final fixable = t.items.where((i) => i.needsFix && i.auto).length;
    final color = bad > 0
        ? AppColors.offline
        : warn > 0
            ? AppColors.connecting
            : AppColors.live;
    return GlowCard(
      color: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              BrandBadge(brand: t.device.brand, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text('${t.device.brand.label} · ${t.device.host}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Pill(text: '$ok bien', color: AppColors.live, icon: Icons.check_circle_rounded),
              if (warn > 0) Pill(text: '$warn por mejorar', color: AppColors.connecting, icon: Icons.warning_amber_rounded),
              if (bad > 0) Pill(text: '$bad mal', color: AppColors.offline, icon: Icons.error_rounded),
            ],
          ),
          if (_finalNote != null) ...[
            const SizedBox(height: 10),
            Text(_finalNote!, key: const Key('tester-resumen'), style: const TextStyle(height: 1.4)),
          ],
          if (t.rebootNeeded && !_busy) ...[
            const SizedBox(height: 10),
            const Text('El equipo pide reiniciarse para aplicar algunos cambios (deja de grabar 1 a 2 minutos).',
                style: TextStyle(height: 1.4)),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              key: const Key('tester-reiniciar'),
              onPressed: _reboot,
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Reiniciar y volver a revisar'),
            ),
          ],
          if (fixable > 0 && !_busy) ...[
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('tester-arreglar-todo'),
              style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: Colors.black),
              onPressed: _fixAll,
              icon: const Icon(Icons.build_rounded),
              label: Text('Arreglar todo ($fixable)'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _itemCard(TestItem item) {
    final (icon, color) = switch (item.level) {
      TestLevel.ok => (Icons.check_circle_rounded, AppColors.live),
      TestLevel.warn => (Icons.warning_amber_rounded, AppColors.connecting),
      TestLevel.bad => (Icons.error_rounded, AppColors.offline),
      TestLevel.info => (Icons.info_outline_rounded, AppColors.textMuted),
      TestLevel.running => (Icons.more_horiz_rounded, AppColors.textMuted),
    };
    return Padding(
      key: Key('tester-item-${item.id}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: SurfaceCard(
        tint: item.level == TestLevel.bad ? AppColors.offline : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: item.level == TestLevel.running
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(item.text, style: const TextStyle(height: 1.35)),
                    if (item.help != null) ...[
                      const SizedBox(height: 4),
                      Text(item.help!, style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5, height: 1.35)),
                    ],
                    if (item.fix != null && item.fixLabel != null) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: Key('tester-arreglar-${item.id}'),
                        onPressed: _busy ? null : () => _fixOne(item),
                        icon: const Icon(Icons.build_rounded, size: 18),
                        label: Text(item.fixLabel!),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _changeCard(TestChange c) {
    final time = '${c.at.hour.toString().padLeft(2, '0')}:${c.at.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SurfaceCard(
        child: ListTile(
          leading: Icon(c.undone ? Icons.undo_rounded : Icons.done_all_rounded,
              color: c.undone ? AppColors.textMuted : AppColors.live),
          title: Text(c.title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${c.detail}\n$time${c.undone ? ' · deshecho' : ''}',
              style: const TextStyle(color: AppColors.textMuted)),
          isThreeLine: true,
          trailing: c.canUndo
              ? TextButton(
                  key: Key('tester-deshacer-${c.title}'),
                  onPressed: _busy ? null : () => _undo(c),
                  child: const Text('Deshacer'),
                )
              : null,
        ),
      ),
    );
  }

  Widget _addCard(AppTester t) {
    final serial = t.cloudSerial;
    final code = t.verificationCode;
    final steps = t.hik
        ? [
            'En Hik-Connect toca "+" → "Agregar manualmente" (o escanea la etiqueta del equipo).',
            'Escribe el número de serie de 9 caracteres${serial != null ? ': $serial' : ''}.',
            'Cuando lo pida, escribe el código de verificación${code != null ? ': $code' : ' (el que está en la etiqueta o el que pusiste)'}.',
          ]
        : [
            'En DMSS toca "+" → "Escanear código QR" y apunta a este código (o a la etiqueta del equipo).',
            'Si no lo lee, elige "SN/Escanear" y escribe el número de serie${serial != null ? ': $serial' : ''}.',
            'Usuario ${t.device.username} y la contraseña del equipo.',
          ];
    return SurfaceCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!t.hik && serial != null)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                  child: QrImageView(data: serial, size: 170, backgroundColor: Colors.white),
                ),
              ),
            if (serial != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(t.hik ? 'Número de serie (9)' : 'Número de serie'),
                subtitle: SelectableText(serial, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                trailing: IconButton(
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () => _copy(serial, 'Número de serie'),
                ),
              ),
            if (t.hik && code != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Código de verificación'),
                subtitle: SelectableText(code,
                    key: const Key('tester-codigo'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                trailing: IconButton(
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () => _copy(code, 'Código'),
                ),
              ),
            const SizedBox(height: 4),
            for (final (i, s) in steps.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('${i + 1}. $s', style: const TextStyle(height: 1.4)),
              ),
          ],
        ),
      ),
    );
  }
}
