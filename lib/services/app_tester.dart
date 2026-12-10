import 'dart:io';

import '../models/device.dart';
import 'app_tester_rules.dart';
import 'camera_http.dart';
import 'cloud_access.dart';
import 'device_api.dart';
import 'device_clock.dart';

/// Modo tester: revisa un equipo Hikvision o Dahua por su IP y deja todo lo
/// que necesitan Hik-Connect y DMSS funcionando (nube, internet, hora, video
/// liviano para el celular y alertas). Cada arreglo queda anotado con su
/// "deshacer".
enum TestLevel { running, ok, warn, bad, info }

class TesterException implements Exception {
  TesterException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Un cambio que hizo el tester en el equipo.
class TestChange {
  TestChange(this.title, this.detail, {this.undo});

  final String title;
  final String detail;
  final Future<void> Function()? undo;
  final DateTime at = DateTime.now();
  bool undone = false;

  bool get canUndo => undo != null && !undone;
}

/// Una revisión de la lista.
class TestItem {
  TestItem(this.id, this.title);

  final String id;
  final String title;
  TestLevel level = TestLevel.running;
  String text = 'Revisando…';

  /// Qué hacer a mano si no se puede arreglar desde la app.
  String? help;

  /// Botón "Arreglar" (si se puede).
  String? fixLabel;
  Future<TestChange?> Function()? fix;

  /// Si "Arreglar todo" lo incluye (algunos arreglos conviene decidirlos a mano).
  bool auto = true;

  void put(TestLevel l, String t, {String? help, String? fixLabel, Future<TestChange?> Function()? fix, bool auto = true}) {
    level = l;
    text = t;
    this.help = help;
    this.fixLabel = fix == null ? null : fixLabel;
    this.fix = fix;
    this.auto = auto;
  }

  bool get needsFix => fix != null && (level == TestLevel.bad || level == TestLevel.warn);

  Map<String, Object?> toJson() => {'id': id, 'titulo': title, 'estado': level.name, 'detalle': text, if (help != null) 'ayuda': help};
}

class AppTester {
  AppTester(this.device) : _http = CameraHttp(device);

  final Device device;
  final CameraHttp _http;

  bool get hik => device.brand == Brand.hikvision;

  DeviceInfo? info;

  /// Número de serie completo, y el corto que pide Hik-Connect.
  String? get serial => info?.serial;
  String? get cloudSerial => hik ? hikCloudSerial(serial) : serial;

  /// Código de verificación de Hik-Connect (si se conoce o se acaba de poner).
  String? verificationCode;
  bool? cloudEnabled;
  bool? cloudOnline;

  final changes = <TestChange>[];
  var items = <TestItem>[];

  /// Algún cambio pidió reiniciar el equipo para aplicarse.
  bool rebootNeeded = false;

  static const appName = {Brand.hikvision: 'Hik-Connect', Brand.dahua: 'DMSS'};
  String get app => appName[device.brand] ?? 'la app';

  void close() => _http.close();

  // --- Marca ---------------------------------------------------------------------

  /// Reconoce la marca sin contraseña: Dahua responde "Login to <serie>";
  /// Hikvision responde en /ISAPI.
  static Future<Brand?> detectBrand(String host, int port) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    Future<(int, String)?> probe(String path) async {
      try {
        final req = await client.getUrl(Uri.parse('http://$host:$port$path'));
        final res = await req.close().timeout(const Duration(seconds: 5));
        await res.drain<void>();
        return (res.statusCode, res.headers.value('www-authenticate') ?? '');
      } catch (_) {
        return null;
      }
    }

    try {
      final dahua = await probe('/cgi-bin/magicBox.cgi?action=getDeviceType');
      if (dahua != null && dahua.$2.contains('Login to')) return Brand.dahua;
      final hikvision = await probe('/ISAPI/System/deviceInfo');
      if (hikvision != null && (hikvision.$1 == 200 || hikvision.$1 == 401)) return Brand.hikvision;
      if (dahua != null && dahua.$1 == 200) return Brand.dahua;
      return null;
    } finally {
      client.close(force: true);
    }
  }

  // --- Revisión completa -----------------------------------------------------------------

  Future<void> run({void Function()? onChange}) async {
    final conn = TestItem('conexion', 'Conexión con el equipo');
    final access = TestItem('acceso', 'Usuario y contraseña');
    final gateway = TestItem('router', 'Salida a internet (router)');
    final dns = TestItem('dns', 'DNS (nombres de internet)');
    final clock = TestItem('hora', 'Hora del equipo');
    final cloud = TestItem('nube', hik ? 'Hik-Connect (nube)' : 'P2P de DMSS (nube)');
    final video = TestItem('video', 'Video principal para el celular');
    final sub = TestItem('secundario', 'Video secundario (mosaico de la app)');
    final alerts = TestItem('alertas', 'Alertas al celular');
    final security = TestItem('seguridad', 'Contraseña segura');
    final ports = TestItem('puertos', 'Puertos en la red local');
    items = [conn, access, gateway, dns, clock, cloud, video, sub, alerts, security, ports];
    onChange?.call();

    void skipRest(TestItem from) {
      for (final i in items.skipWhile((x) => x != from).skip(1)) {
        i.put(TestLevel.info, 'No se revisó (primero hay que resolver lo de arriba).');
      }
    }

    // Conexión.
    final t0 = DateTime.now();
    try {
      final s = await Socket.connect(device.host, device.httpPort, timeout: const Duration(seconds: 4));
      s.destroy();
      final ms = DateTime.now().difference(t0).inMilliseconds;
      conn.put(ms > 800 ? TestLevel.warn : TestLevel.ok, 'Responde en ${device.host}:${device.httpPort} ($ms ms).',
          help: ms > 800 ? 'Responde lento: revisa el cable o la señal WiFi del equipo.' : null);
    } catch (_) {
      conn.put(TestLevel.bad, 'No responde en ${device.host}:${device.httpPort}.',
          help: 'Revisa que el teléfono esté en el mismo WiFi que el equipo, que la IP sea la correcta '
              'y que el equipo esté encendido. Si cambiaste la IP hace poco, búscalo con "Buscar equipos".');
      onChange?.call();
      skipRest(conn);
      onChange?.call();
      return;
    }
    onChange?.call();

    // Usuario y contraseña (y datos del equipo).
    try {
      final api = DeviceApi(device);
      try {
        info = await api.info();
      } finally {
        api.close();
      }
      final parts = [
        if (info?.model != null) info!.model!,
        if (info?.firmware != null && info!.firmware!.isNotEmpty) 'firmware ${info!.firmware}',
        if (serial != null) 'serie $serial',
      ];
      access.put(TestLevel.ok, 'Entró como "${device.username}". ${parts.join(' · ')}',
          help: device.username != 'admin' ? 'Para arreglar ajustes hace falta el usuario administrador.' : null);
    } catch (e) {
      access.put(TestLevel.bad, '$e',
          help: 'Ojo: después de varios intentos con la contraseña mala el equipo se bloquea unos minutos.');
      onChange?.call();
      skipRest(access);
      onChange?.call();
      return;
    }
    onChange?.call();

    Future<void> guarded(TestItem item, Future<void> Function() check) async {
      try {
        await check();
      } catch (e) {
        item.put(TestLevel.info, 'No se pudo revisar: $e');
      }
      onChange?.call();
    }

    await guarded(gateway, () => _checkNetwork(gateway, dns));
    if (dns.level == TestLevel.running) dns.put(TestLevel.info, 'No se pudo revisar.');
    onChange?.call();
    await guarded(clock, () => _checkClock(clock));
    await guarded(cloud, () => _checkCloud(cloud, gateway: gateway, dns: dns));
    await guarded(video, () => _checkVideo(video, sub));
    if (sub.level == TestLevel.running) sub.put(TestLevel.info, 'No se pudo revisar.');
    onChange?.call();
    await guarded(alerts, () => _checkAlerts(alerts));
    _checkSecurity(security);
    onChange?.call();
    await guarded(ports, () => _checkPorts(ports));
  }

  /// Arregla todo lo que se puede arreglar solo. Devuelve los errores.
  Future<List<String>> fixAll({void Function()? onChange}) async {
    final errors = <String>[];
    for (final item in items.where((i) => i.needsFix && i.auto).toList()) {
      try {
        await fix(item);
      } catch (e) {
        errors.add('${item.title}: $e');
      }
      onChange?.call();
    }
    return errors;
  }

  Future<TestChange?> fix(TestItem item) async {
    final f = item.fix;
    if (f == null) return null;
    final change = await f();
    if (change != null) {
      changes.insert(0, change);
      item.put(TestLevel.ok, 'Arreglado: ${change.detail}');
    }
    return change;
  }

  Future<void> undo(TestChange change) async {
    final u = change.undo;
    if (u == null || change.undone) return;
    await u();
    change.undone = true;
  }

  /// Reinicia el equipo y espera a que vuelva a responder (hasta 4 minutos).
  Future<bool> rebootAndWait({void Function(int seconds)? onTick}) async {
    final api = DeviceApi(device);
    try {
      await api.reboot();
    } finally {
      api.close();
    }
    rebootNeeded = false;
    changes.insert(0, TestChange('Reinicio', 'el equipo se reinició para aplicar los cambios'));
    var waited = 0;
    Future<void> pause(int s) async {
      for (var i = 0; i < s; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        waited++;
        onTick?.call(waited);
      }
    }

    await pause(20); // mientras se apaga sigue respondiendo un rato
    while (waited < 240) {
      try {
        final s = await Socket.connect(device.host, device.httpPort, timeout: const Duration(seconds: 2));
        s.destroy();
        await pause(15); // la web responde antes que el resto de los servicios
        return true;
      } catch (_) {
        await pause(5);
      }
    }
    return false;
  }

  /// Espera a que el equipo quede conectado a Hik-Connect (hasta [max]).
  Future<bool?> waitCloudOnline({Duration max = const Duration(seconds: 90), void Function(int seconds)? onTick}) async {
    if (!hik) return null;
    final end = DateTime.now().add(max);
    var waited = 0;
    while (DateTime.now().isBefore(end)) {
      try {
        final c = CloudAccess(device);
        try {
          final s = await c.read();
          cloudOnline = s.online;
          if (s.online == true) return true;
          if (s.online == null) return null;
        } finally {
          c.close();
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(seconds: 5));
      waited += 5;
      onTick?.call(waited);
    }
    return false;
  }

  // --- Ayudantes HTTP ----------------------------------------------------------------------

  Future<String> _get(String path) async {
    final r = await _http.get(path);
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw TesterException('el usuario no tiene permiso para ver esto');
    }
    if (r.statusCode != 200) throw TesterException('el equipo respondió HTTP ${r.statusCode}');
    return r.body;
  }

  Future<bool> _hikPut(String path, String xml) async {
    final r = await _http.put(path, xml);
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw TesterException('este usuario no puede cambiar ajustes (usa el administrador)');
    }
    final code = xmlTagValue(r.body, 'statusCode');
    final ok = r.statusCode == 200 && (code == null || code == '1' || code == '7');
    if (!ok) {
      final why = xmlTagValue(r.body, 'subStatusCode') ?? xmlTagValue(r.body, 'statusString') ?? 'HTTP ${r.statusCode}';
      throw TesterException('el equipo no aceptó el cambio ($why)');
    }
    return code == '7'; // pide reiniciar
  }

  Future<void> _dahuaSet(Map<String, String> values) async {
    final r = await _http.get('/cgi-bin/configManager.cgi?action=setConfig&${dahuaSetQuery(values)}');
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw TesterException('este usuario no puede cambiar ajustes (usa el administrador)');
    }
    if (r.statusCode != 200 || !r.body.toUpperCase().contains('OK')) {
      throw TesterException('el equipo no aceptó el cambio (HTTP ${r.statusCode})');
    }
  }

  Future<Map<String, String>> _dahuaConfig(String name) async =>
      dahuaKv(await _get('/cgi-bin/configManager.cgi?action=getConfig&name=$name'));

  // --- Red -----------------------------------------------------------------------------------

  static const _hikNetPath = '/ISAPI/System/Network/interfaces/1/ipAddress';

  Future<void> _checkNetwork(TestItem gateway, TestItem dns) async {
    String ip, mask;
    String? gw, dns1, dns2;
    bool dhcp;
    String? hikXml;
    var iface = 'eth0';
    if (hik) {
      hikXml = await _get(_hikNetPath);
      final n = parseHikNet(hikXml);
      ip = n.ip ?? device.host;
      mask = n.mask ?? '255.255.255.0';
      gw = n.gateway;
      dns1 = n.dns1;
      dns2 = n.dns2;
      dhcp = n.dhcp;
    } else {
      final kv = await _dahuaConfig('Network');
      iface = kv['Network.DefaultInterface'] ?? 'eth0';
      final p = 'Network.$iface.';
      ip = kv['${p}IPAddress'] ?? device.host;
      mask = kv['${p}SubnetMask'] ?? '255.255.255.0';
      gw = kv['${p}DefaultGateway'];
      dns1 = kv['${p}DnsServers[0]'];
      dns2 = kv['${p}DnsServers[1]'];
      dhcp = kv['${p}DhcpEnable'] == 'true';
    }
    final mode = dhcp ? 'automática (DHCP)' : 'fija';

    // Puerta de enlace.
    final gwProblem = gatewayProblem(gw, ip, mask);
    if (gwProblem == null) {
      gateway.put(TestLevel.ok, 'Router $gw · IP $ip $mode.');
    } else {
      final guess = guessGateway(ip);
      gateway.put(TestLevel.bad, gwProblem,
          help: 'Sin router el equipo no llega a la nube y $app no lo ve fuera de casa. '
              'Pon la IP del router (casi siempre $guess).',
          fixLabel: 'Poner router $guess',
          fix: () async {
            if (hik) {
              final before = hikXml!;
              final reboot = await _hikPut(_hikNetPath, hikNetFixXml(before, gateway: guess));
              if (reboot) rebootNeeded = true;
              return TestChange('Router', '${gw?.isEmpty ?? true ? 'vacío' : gw} → $guess${reboot ? ' (se aplica al reiniciar)' : ''}',
                  undo: () async => _hikPut(_hikNetPath, before));
            }
            final key = 'Network.$iface.DefaultGateway';
            await _dahuaSet({key: guess});
            return TestChange('Router', '${gw?.isEmpty ?? true ? 'vacío' : gw} → $guess',
                undo: () => _dahuaSet({key: gw ?? ''}));
          });
    }

    // DNS.
    final ok1 = usableDns(dns1), ok2 = usableDns(dns2);
    if (ok1 || ok2) {
      dns.put(TestLevel.ok, 'DNS ${[if (ok1) dns1, if (ok2) dns2].join(' y ')}.');
    } else {
      final shown = [dns1, dns2].where((d) => d != null && d.isNotEmpty).join(' y ');
      dns.put(TestLevel.bad, 'Sin DNS válido${shown.isEmpty ? '' : ' ($shown)'}: no encuentra los servidores de $app.',
          help: 'Es la causa más común de "Offline" en $app.',
          fixLabel: 'Poner DNS $publicDns1 y $publicDns2',
          fix: () async {
            if (hik) {
              // Se vuelve a leer por si el router cambió algo antes.
              final before = await _get(_hikNetPath);
              final reboot = await _hikPut(_hikNetPath, hikNetFixXml(before, dns1: publicDns1, dns2: publicDns2));
              if (reboot) rebootNeeded = true;
              return TestChange('DNS', '${shown.isEmpty ? 'vacío' : shown} → $publicDns1 y $publicDns2${reboot ? ' (se aplica al reiniciar)' : ''}',
                  undo: () async => _hikPut(_hikNetPath, before));
            }
            final k1 = 'Network.$iface.DnsServers[0]', k2 = 'Network.$iface.DnsServers[1]';
            await _dahuaSet({k1: publicDns1, k2: publicDns2});
            return TestChange('DNS', '${shown.isEmpty ? 'vacío' : shown} → $publicDns1 y $publicDns2',
                undo: () => _dahuaSet({k1: dns1 ?? '0.0.0.0', k2: dns2 ?? '0.0.0.0'}));
          });
    }
  }

  // --- Hora ------------------------------------------------------------------------------------

  Future<void> _checkClock(TestItem item) async {
    final clock = DeviceClock(device);
    try {
      final t = await clock.read();
      if (t == null) {
        item.put(TestLevel.info, 'El equipo no informó su hora.');
        return;
      }
      final diff = t.difference(DateTime.now()).inSeconds;
      final abs = diff.abs();
      if (abs <= 120) {
        item.put(TestLevel.ok, 'Al día (diferencia ${abs}s con el teléfono).');
        return;
      }
      final human = abs >= 3600 ? '${(abs / 3600).toStringAsFixed(1)} h' : '${(abs / 60).round()} min';
      item.put(TestLevel.bad, 'Corrida $human ${diff > 0 ? 'adelantada' : 'atrasada'}.',
          help: 'Con la hora mal la nube puede rechazar la conexión, las alertas llegan con hora equivocada '
              'y es difícil buscar grabaciones.',
          fixLabel: 'Poner la hora del teléfono',
          fix: () async {
            final c = DeviceClock(device);
            try {
              await c.setToPhone();
            } finally {
              c.close();
            }
            return TestChange('Hora', 'corrida $human → hora del teléfono');
          });
    } finally {
      clock.close();
    }
  }

  // --- Nube --------------------------------------------------------------------------------------

  static const _ezvizPath = '/ISAPI/System/Network/EZVIZ';

  Future<void> _checkCloud(TestItem item, {required TestItem gateway, required TestItem dns}) async {
    final c = CloudAccess(device);
    CloudStatus s;
    try {
      s = await c.read();
    } finally {
      c.close();
    }
    cloudEnabled = s.enabled;
    cloudOnline = s.online;
    if (s.verificationCode != null) verificationCode = s.verificationCode;
    final netBad = gateway.level == TestLevel.bad || dns.level == TestLevel.bad;

    if (!s.enabled) {
      item.put(TestLevel.bad, '${hik ? 'Hik-Connect' : 'El P2P'} está apagado: $app no lo puede agregar por número de serie.',
          fixLabel: 'Activar ${hik ? 'Hik-Connect' : 'P2P'}',
          fix: () => _enableCloud());
      return;
    }

    if (!hik) {
      item.put(TestLevel.ok,
          'P2P activado.${netBad ? ' Arregla el router y el DNS para que pueda salir a internet.' : ''}',
          help: 'Para confirmar que está "En línea": abre la página del equipo (botón de abajo) → Red → P2P.');
      return;
    }

    if (s.online == true) {
      item.put(TestLevel.ok,
          'Activado y conectado a Hik-Connect.${verificationCode == null ? ' El equipo no muestra el código de verificación.' : ''}',
          fixLabel: verificationCode == null ? 'Poner código nuevo' : null,
          fix: verificationCode == null ? () => _enableCloud(newCode: true) : null,
          auto: false,
          help: verificationCode == null
              ? 'Si no sabes el código, pon uno nuevo (quien ya lo tenga agregado tendrá que escribirlo de nuevo).'
              : null);
      return;
    }
    if (s.online == false) {
      item.put(TestLevel.bad,
          netBad
              ? 'Activado pero sin conexión: falta arreglar el router o el DNS (arriba).'
              : 'Activado pero sin conexión con Hik-Connect.',
          help: netBad
              ? null
              : 'Si el router y el DNS están bien, revisa que el router no bloquee la salida a internet del equipo. '
                  'Reconectar la nube a veces lo destraba.',
          fixLabel: netBad ? null : 'Reconectar la nube',
          fix: netBad ? null : () => _restartCloud());
      return;
    }
    item.put(TestLevel.ok, 'Activado (este equipo no informa si está conectado; revísalo en Hik-Connect).');
  }

  /// Activa Hik-Connect (con código) o el P2P de Dahua.
  Future<TestChange> _enableCloud({bool newCode = false}) async {
    if (hik) {
      final before = await _get(_ezvizPath);
      final code = (!newCode && verificationCode != null) ? verificationCode! : generateVerificationCode();
      final c = CloudAccess(device);
      try {
        await c.enable(code: code);
      } on CloudAccessException catch (e) {
        throw TesterException(e.message);
      } finally {
        c.close();
      }
      verificationCode = code;
      cloudEnabled = true;
      return TestChange('Hik-Connect', newCode ? 'código de verificación nuevo: $code' : 'activado · código de verificación $code',
          undo: newCode ? null : () async => _hikPut(_ezvizPath, before));
    }
    await _dahuaSet({'T2UServer.Enable': 'true'});
    cloudEnabled = true;
    return TestChange('P2P', 'apagado → activado', undo: () => _dahuaSet({'T2UServer.Enable': 'false'}));
  }

  /// Apaga y prende la nube (con el mismo código).
  Future<TestChange> _restartCloud() async {
    final before = await _get(_ezvizPath);
    final off = before.replaceFirst(RegExp(r'<enabled>\s*true\s*</enabled>'), '<enabled>false</enabled>');
    await _hikPut(_ezvizPath, off);
    await Future<void>.delayed(const Duration(seconds: 3));
    await _hikPut(_ezvizPath, before);
    return TestChange('Hik-Connect', 'se reconectó la nube');
  }

  // --- Video ---------------------------------------------------------------------------------------

  Future<void> _checkVideo(TestItem main, TestItem sub) async {
    if (hik) {
      const mainPath = '/ISAPI/Streaming/channels/101', subPath = '/ISAPI/Streaming/channels/102';
      final mainXml = await _get(mainPath);
      final m = parseHikStream(mainXml);
      final problem = mainStreamProblem(m);
      final desc = [
        if (m.codec != null) m.codec!,
        if (m.fps != null) '${m.fps} cuadros/s',
        if (m.keyframeSeconds != null) 'imagen completa cada ${m.keyframeSeconds!.toStringAsFixed(1)} s',
      ].join(' · ');
      if (problem == null) {
        main.put(TestLevel.ok, 'Abre rápido: $desc.');
      } else {
        final gop = m.fps ?? 20;
        main.put(TestLevel.warn, problem,
            help: 'Con una imagen completa por segundo $app abre el video al instante. Casi no cambia el espacio de grabación.',
            fixLabel: 'Dejarlo rápido para la app',
            fix: () async {
              final reboot = await _hikPut(mainPath, hikStreamFixXml(mainXml, gop: gop, smartOff: true));
              if (reboot) rebootNeeded = true;
              return TestChange('Video principal',
                  '${m.smartCodec == true ? 'H.265+/H.264+ apagado · ' : ''}imagen completa cada ${m.keyframeSeconds?.toStringAsFixed(1) ?? '?'} s → 1 s'
                  '${reboot ? ' (se aplica al reiniciar)' : ''}',
                  undo: () async => _hikPut(mainPath, mainXml));
            });
      }
      final subXml = await _get(subPath);
      final s = parseHikStream(subXml);
      if (s.enabled == false) {
        sub.put(TestLevel.bad, 'Está apagado: $app tiene que usar el video HD en el mosaico (lento y gasta datos).',
            fixLabel: 'Activar video secundario',
            fix: () async {
              await _hikPut(subPath, hikStreamFixXml(subXml, enable: true));
              return TestChange('Video secundario', 'apagado → activado', undo: () async => _hikPut(subPath, subXml));
            });
      } else {
        sub.put(TestLevel.ok, 'Activado${s.codec != null ? ' (${s.codec}${s.fps != null ? ', ${s.fps} cuadros/s' : ''})' : ''}.');
      }
      return;
    }

    // Dahua.
    final kv = await _dahuaConfig('Encode');
    const p = 'Encode[0].MainFormat[0].Video.';
    final fps = int.tryParse(kv['${p}FPS'] ?? '');
    final gop = int.tryParse(kv['${p}GOP'] ?? '');
    var smartKeys = <String>[];
    try {
      smartKeys = dahuaSmartOnKeys(await _dahuaConfig('SmartEncode'));
    } catch (_) {}
    final m = StreamConf(codec: kv['${p}Compression'], fps: fps, gop: gop, smartCodec: smartKeys.isNotEmpty);
    final problem = mainStreamProblem(m);
    if (problem == null) {
      main.put(TestLevel.ok,
          'Abre rápido: ${[if (m.codec != null) m.codec!, if (fps != null) '$fps cuadros/s', if (m.keyframeSeconds != null) 'imagen completa cada ${m.keyframeSeconds!.toStringAsFixed(1)} s'].join(' · ')}.');
    } else {
      main.put(TestLevel.warn, problem,
          help: 'Con una imagen completa por segundo $app abre el video al instante.',
          fixLabel: 'Dejarlo rápido para la app',
          fix: () async {
            final values = <String, String>{
              if (fps != null && gop != null && gop > fps * 2) '${p}GOP': '$fps',
              for (final k in smartKeys) k: 'false',
            };
            if (values.isEmpty) return null;
            await _dahuaSet(values);
            final before = <String, String>{
              if (values.containsKey('${p}GOP')) '${p}GOP': '$gop',
              for (final k in smartKeys) k: 'true',
            };
            return TestChange('Video principal',
                '${smartKeys.isNotEmpty ? 'codificación inteligente apagada · ' : ''}'
                '${values.containsKey('${p}GOP') ? 'imagen completa cada ${m.keyframeSeconds!.toStringAsFixed(1)} s → 1 s' : ''}',
                undo: () => _dahuaSet(before));
          });
    }
    const subKey = 'Encode[0].ExtraFormat[0].VideoEnable';
    if (kv[subKey] == 'false') {
      sub.put(TestLevel.bad, 'Está apagado: $app tiene que usar el video HD en el mosaico (lento y gasta datos).',
          fixLabel: 'Activar video secundario',
          fix: () async {
            await _dahuaSet({subKey: 'true'});
            return TestChange('Video secundario', 'apagado → activado', undo: () => _dahuaSet({subKey: 'false'}));
          });
    } else {
      final sp = 'Encode[0].ExtraFormat[0].Video.';
      sub.put(TestLevel.ok,
          'Activado${kv['${sp}Compression'] != null ? ' (${kv['${sp}Compression']}${kv['${sp}FPS'] != null ? ', ${kv['${sp}FPS']} cuadros/s' : ''})' : ''}.');
    }
  }

  // --- Alertas ------------------------------------------------------------------------------------------

  Future<void> _checkAlerts(TestItem item) async {
    if (hik) {
      const motionPath = '/ISAPI/System/Video/inputs/channels/1/motionDetection';
      const triggerPath = '/ISAPI/Event/triggers/VMD-1';
      final motionXml = await _get(motionPath);
      final motionOn = (xmlTagValue(motionXml, 'enabled') ?? '').toLowerCase() == 'true';
      String? triggerXml;
      try {
        triggerXml = await _get(triggerPath);
      } catch (_) {}
      final center = triggerXml == null ? null : hikTriggerHasCenter(triggerXml);
      if (motionOn && center != false) {
        item.put(TestLevel.ok, 'Detección de movimiento activada y avisando a $app.');
        return;
      }
      final missing = [if (!motionOn) 'la detección de movimiento está apagada', if (center == false) 'no avisa a la nube ("centro de vigilancia")'];
      item.put(TestLevel.warn, 'No llegarán alertas: ${missing.join(' y ')}.',
          help: 'En $app activa además las notificaciones del equipo (Ajustes del equipo → Notificaciones).',
          fixLabel: 'Activar alertas',
          fix: () async {
            final done = <String>[];
            Future<void> Function()? undoMotion;
            if (!motionOn) {
              final on = motionXml.replaceFirst(RegExp(r'<enabled>\s*false\s*</enabled>'), '<enabled>true</enabled>');
              await _hikPut(motionPath, on);
              undoMotion = () async => _hikPut(motionPath, motionXml);
              done.add('movimiento activado');
            }
            final t = triggerXml;
            if (center == false && t != null) {
              await _hikPut(triggerPath, hikTriggerAddCenter(t));
              done.add('aviso a la nube activado');
            }
            return TestChange('Alertas', done.join(' · '), undo: () async {
              if (t != null && center == false) await _hikPut(triggerPath, t);
              await undoMotion?.call();
            });
          });
      return;
    }
    final kv = await _dahuaConfig('MotionDetect');
    const key = 'MotionDetect[0].Enable';
    if (kv[key] == 'false') {
      item.put(TestLevel.warn, 'No llegarán alertas: la detección de movimiento está apagada.',
          help: 'En DMSS activa además las notificaciones del equipo (Ajustes → Suscripción de alarmas).',
          fixLabel: 'Activar detección de movimiento',
          fix: () async {
            await _dahuaSet({key: 'true'});
            return TestChange('Alertas', 'detección de movimiento activada', undo: () => _dahuaSet({key: 'false'}));
          });
    } else {
      item.put(TestLevel.ok, kv[key] == 'true'
          ? 'Detección de movimiento activada. En DMSS activa la suscripción de alarmas.'
          : 'El equipo no informó la detección de movimiento.');
    }
  }

  // --- Seguridad y puertos -------------------------------------------------------------------------------------

  void _checkSecurity(TestItem item) {
    final weak = passwordWeakness(device.password, user: device.username);
    if (weak == null) {
      item.put(TestLevel.ok, 'La contraseña es razonable.');
    } else {
      item.put(TestLevel.warn, weak,
          help: 'Con la nube activada cualquiera que sepa el número de serie puede intentar entrar: '
              'cambia la contraseña del administrador en la página del equipo (Sistema → Usuarios).');
    }
  }

  Future<void> _checkPorts(TestItem item) async {
    Future<bool> open(int port) async {
      try {
        final s = await Socket.connect(device.host, port, timeout: const Duration(seconds: 2));
        s.destroy();
        return true;
      } catch (_) {
        return false;
      }
    }

    final service = hik ? 8000 : 37777;
    final rtsp = await open(device.rtspPort);
    final svc = await open(service);
    item.put(rtsp && svc ? TestLevel.ok : TestLevel.info,
        'Video RTSP (${device.rtspPort}) ${rtsp ? 'abierto' : 'cerrado'} · $app en la misma red ($service) ${svc ? 'abierto' : 'cerrado'}.',
        help: svc ? null : 'No impide usar $app por la nube; solo agregarlo por IP dentro de la casa.');
  }

  /// Informe para compartir.
  Map<String, Object?> report() => {
        'marca': device.brand.label,
        'ip': device.host,
        'puerto': device.httpPort,
        'modelo': info?.model,
        'firmware': info?.firmware,
        'serie': serial,
        'serie_app': cloudSerial,
        'revisiones': [for (final i in items) i.toJson()],
        'cambios': [
          for (final c in changes) {'que': c.title, 'detalle': c.detail, 'deshecho': c.undone, 'hora': c.at.toIso8601String()},
        ],
      };
}
