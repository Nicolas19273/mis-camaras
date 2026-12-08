import 'dart:math';

import '../models/device.dart';
import 'camera_http.dart';
import 'device_api.dart' show xmlValue;

/// Estado del acceso por la nube (lo que usan las apps de la marca para ver
/// el equipo desde cualquier lugar sin abrir puertos).
class CloudStatus {
  const CloudStatus({required this.enabled, this.online, this.verificationCode});

  final bool enabled;

  /// true = conectado a la nube; null = el equipo no lo informa (Dahua).
  final bool? online;

  /// Código de verificación de Hik-Connect, si el equipo lo muestra.
  final String? verificationCode;
}

class CloudAccessException implements Exception {
  CloudAccessException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Activa y revisa Hik-Connect (Hikvision) o P2P (Dahua) desde la app.
class CloudAccess {
  CloudAccess(this.device) : _http = CameraHttp(device);

  final Device device;
  final CameraHttp _http;

  static bool supports(Device d) => d.brand == Brand.hikvision || d.brand == Brand.dahua;

  static const _hikPath = '/ISAPI/System/Network/EZVIZ';

  void close() => _http.close();

  Future<CloudStatus> read() async {
    if (device.brand == Brand.hikvision) {
      final r = await _http.get(_hikPath);
      _check(r.statusCode, r.body);
      return parseEzviz(r.body);
    }
    if (device.brand == Brand.dahua) {
      final r = await _http.get('/cgi-bin/configManager.cgi?action=getConfig&name=T2UServer');
      _check(r.statusCode, r.body);
      final enabled = parseDahuaP2pEnabled(r.body);
      if (enabled == null) throw CloudAccessException('El equipo no informó su P2P. Actívalo desde el monitor o su página web.');
      return CloudStatus(enabled: enabled);
    }
    throw CloudAccessException('Esta marca se configura desde su propia página web.');
  }

  /// Activa el acceso por la nube. En Hikvision hace falta [code] (código de
  /// verificación de Hik-Connect).
  Future<void> enable({String? code}) async {
    if (device.brand == Brand.hikvision) {
      final current = await _http.get(_hikPath);
      _check(current.statusCode, current.body);
      var r = await _http.put(_hikPath, ezvizEnableXml(current.body, code: code));
      if (!_hikOk(r.statusCode, r.body)) {
        // Algunos equipos no aceptan devolver todo lo que leyeron: lo mínimo.
        r = await _http.put(_hikPath, ezvizMinimalXml(code: code));
      }
      if (!_hikOk(r.statusCode, r.body)) {
        final why = xmlValue(r.body, 'subStatusCode') ?? xmlValue(r.body, 'statusString') ?? 'HTTP ${r.statusCode}';
        throw CloudAccessException(r.statusCode == 401 || r.statusCode == 403
            ? 'Usuario sin permiso para cambiar esto (usa el administrador).'
            : 'El equipo no aceptó el cambio ($why). Hazlo desde el monitor: Configuración → Red → Acceso a plataforma.');
      }
      return;
    }
    if (device.brand == Brand.dahua) {
      final r = await _http.get('/cgi-bin/configManager.cgi?action=setConfig&T2UServer.Enable=true');
      _check(r.statusCode, r.body);
      if (!r.body.toUpperCase().contains('OK')) {
        throw CloudAccessException('El equipo no aceptó el cambio. Hazlo desde el monitor: Red → P2P → Habilitar.');
      }
      return;
    }
    throw CloudAccessException('Esta marca se configura desde su propia página web.');
  }

  static bool _hikOk(int status, String body) {
    if (status != 200) return false;
    final code = xmlValue(body, 'statusCode');
    return code == null || code == '1' || (xmlValue(body, 'subStatusCode') ?? '').toLowerCase() == 'ok';
  }

  void _check(int status, String body) {
    if (status == 200) return;
    if (status == 401) throw CloudAccessException('Usuario o contraseña incorrectos.');
    if (status == 403) throw CloudAccessException('Ese usuario no tiene permiso (usa el administrador).');
    if (status == 404 || status == 400) {
      throw CloudAccessException('Este modelo no permite hacerlo desde la app. Hazlo desde el monitor o su página web.');
    }
    throw CloudAccessException('El equipo respondió con un error (HTTP $status).');
  }
}

// --- Funciones puras (con pruebas) ---------------------------------------------

/// Lee la respuesta de /ISAPI/System/Network/EZVIZ.
CloudStatus parseEzviz(String xml) {
  final enabled = (xmlValue(xml, 'enabled') ?? '').trim().toLowerCase() == 'true';
  final reg = xmlValue(xml, 'registerStatus')?.trim().toLowerCase();
  final code = xmlValue(xml, 'verificationCode')?.trim();
  return CloudStatus(
    enabled: enabled,
    online: reg == null ? null : reg == 'true',
    // Algunos equipos lo devuelven oculto (******).
    verificationCode: code == null || code.isEmpty || code.startsWith('*') ? null : code,
  );
}

/// La misma configuración leída, con Hik-Connect activado y el código puesto.
String ezvizEnableXml(String current, {String? code}) {
  var xml = current.trim();
  if (xml.isEmpty || !xml.contains('EZVIZ')) return ezvizMinimalXml(code: code);
  final enabledTag = RegExp(r'<enabled>\s*\w*\s*</enabled>');
  if (enabledTag.hasMatch(xml)) {
    xml = xml.replaceFirst(enabledTag, '<enabled>true</enabled>');
  } else {
    xml = xml.replaceFirstMapped(RegExp(r'(<EZVIZ[^>]*>)'), (m) => '${m[1]}<enabled>true</enabled>');
  }
  if (code != null && code.isNotEmpty) {
    final codeTag = RegExp(r'<verificationCode>[\s\S]*?</verificationCode>');
    if (codeTag.hasMatch(xml)) {
      xml = xml.replaceFirst(codeTag, '<verificationCode>$code</verificationCode>');
    } else {
      xml = xml.replaceFirst('<enabled>true</enabled>', '<enabled>true</enabled><verificationCode>$code</verificationCode>');
    }
  }
  return xml;
}

String ezvizMinimalXml({String? code}) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<EZVIZ version="2.0" xmlns="http://www.hikvision.com/ver20/XMLSchema">'
    '<enabled>true</enabled>'
    '${code != null && code.isNotEmpty ? '<verificationCode>$code</verificationCode>' : ''}'
    '</EZVIZ>';

/// "table.T2UServer.Enable=true" → true. null si no viene.
bool? parseDahuaP2pEnabled(String body) {
  final m = RegExp(r'T2UServer\.Enable\s*=\s*(\w+)', caseSensitive: false).firstMatch(body);
  if (m == null) return null;
  return m.group(1)!.toLowerCase() == 'true';
}

/// Número de serie corto (9 caracteres) que pide Hik-Connect, sacado del
/// número de serie completo (DS-...AAMMDD + 4 letras + 9 caracteres + ...).
String? hikCloudSerial(String? full) {
  if (full == null) return null;
  final s = full.trim().toUpperCase();
  if (RegExp(r'^[A-Z0-9]{9}$').hasMatch(s)) return s;
  final matches = RegExp(r'\d{8}[A-Z]{4}([A-Z0-9]{9})').allMatches(s).toList();
  return matches.isEmpty ? null : matches.last.group(1);
}

/// Código de verificación válido para Hikvision nuevos y antiguos:
/// 8 a 12 letras o números, con al menos una letra y un número.
String? checkVerificationCode(String code) {
  final c = code.trim();
  if (c.length < 8 || c.length > 12) return 'Usa de 8 a 12 caracteres';
  if (!RegExp(r'^[A-Za-z0-9]+$').hasMatch(c)) return 'Solo letras y números (sin espacios ni símbolos)';
  if (!RegExp(r'[A-Za-z]').hasMatch(c) || !RegExp(r'\d').hasMatch(c)) return 'Mezcla letras y números';
  if (c.toUpperCase() == 'ABCDEF') return 'Ese código no se permite';
  return null;
}

/// Genera un código fácil de dictar (sin O/0 ni I/1 que se confunden).
String generateVerificationCode([Random? random]) {
  final r = random ?? Random.secure();
  const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
  const digits = '23456789';
  const all = letters + digits;
  while (true) {
    final code = List.generate(8, (_) => all[r.nextInt(all.length)]).join();
    if (checkVerificationCode(code) == null) return code;
  }
}
