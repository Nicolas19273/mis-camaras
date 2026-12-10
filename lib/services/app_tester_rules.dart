/// Reglas del modo tester (DMSS / Hik-Connect): qué está bien, qué está mal y
/// cómo queda el ajuste arreglado. Funciones puras, con pruebas.
library;

// --- Red ---------------------------------------------------------------------

bool isValidIpv4(String? s) {
  if (s == null) return false;
  final parts = s.trim().split('.');
  if (parts.length != 4) return false;
  for (final p in parts) {
    final n = int.tryParse(p);
    if (n == null || n < 0 || n > 255 || p.isEmpty) return false;
  }
  return true;
}

int _ip(String s) => s.trim().split('.').map(int.parse).fold(0, (a, n) => (a << 8) | n);

bool sameSubnet(String a, String b, String mask) {
  if (!isValidIpv4(a) || !isValidIpv4(b) || !isValidIpv4(mask)) return false;
  final m = _ip(mask);
  return (_ip(a) & m) == (_ip(b) & m);
}

/// DNS que sirve para salir a internet (P2P y Hik-Connect lo necesitan).
bool usableDns(String? s) =>
    isValidIpv4(s) &&
    s!.trim() != '0.0.0.0' &&
    s.trim() != '255.255.255.255' &&
    !s.trim().startsWith('127.');

/// Puerta de enlace (router) válida para [ip]/[mask].
String? gatewayProblem(String? gateway, String ip, String mask) {
  if (gateway == null || gateway.trim().isEmpty || gateway.trim() == '0.0.0.0') {
    return 'No tiene puerta de enlace (router): no puede salir a internet.';
  }
  if (!isValidIpv4(gateway)) return 'La puerta de enlace "$gateway" no es una IP válida.';
  if (gateway.trim() == ip.trim()) return 'La puerta de enlace es la misma IP del equipo.';
  if (!sameSubnet(gateway, ip, mask)) {
    return 'La puerta de enlace $gateway no está en la misma red que el equipo ($ip): no puede salir a internet.';
  }
  return null;
}

/// El router casi siempre es la .1 de la red (ej. 192.168.1.1).
String guessGateway(String ip) {
  final p = ip.trim().split('.');
  return p.length == 4 ? '${p[0]}.${p[1]}.${p[2]}.1' : '';
}

const publicDns1 = '8.8.8.8';
const publicDns2 = '1.1.1.1';

// --- Contraseña --------------------------------------------------------------

/// Con P2P o Hik-Connect el equipo queda alcanzable desde internet usando su
/// número de serie: la contraseña es lo único que lo protege.
String? passwordWeakness(String password, {String user = 'admin'}) {
  final p = password;
  const common = {
    'admin', 'admin123', 'admin1234', '12345', '123456', '1234567', '12345678', '123456789',
    '888888', '666666', '111111', '000000', 'password', 'hik12345', 'abc123', 'abcd1234',
  };
  if (p.isEmpty) return 'No tiene contraseña.';
  if (common.contains(p.toLowerCase()) || p.toLowerCase() == user.toLowerCase()) {
    return 'La contraseña es de las primeras que se prueban al atacar cámaras.';
  }
  if (p.length < 8) return 'La contraseña tiene menos de 8 caracteres.';
  final kinds = [RegExp('[a-z]'), RegExp('[A-Z]'), RegExp(r'\d'), RegExp(r'[^A-Za-z0-9]')]
      .where((r) => r.hasMatch(p))
      .length;
  if (kinds < 2) return 'La contraseña usa un solo tipo de carácter (solo números o solo letras).';
  return null;
}

// --- XML de Hikvision ----------------------------------------------------------

String? xmlTagValue(String xml, String tag) {
  final m = RegExp('<$tag(?:\\s[^>]*)?>([\\s\\S]*?)</$tag>').firstMatch(xml);
  return m?.group(1)?.trim();
}

/// Contenido de un bloque <tag>...</tag> (el primero), o null.
String? xmlBlock(String xml, String tag) {
  final m = RegExp('<$tag(?:\\s[^>]*)?>([\\s\\S]*?)</$tag>').firstMatch(xml);
  return m?.group(1);
}

/// Cambia el valor de <tag> dentro del bloque <block> (o en todo el XML si
/// [block] es null). Si no existe dentro del bloque, lo agrega al final del bloque.
String xmlSetIn(String xml, String? block, String tag, String value) {
  if (block == null) {
    final r = RegExp('<$tag>[\\s\\S]*?</$tag>');
    return r.hasMatch(xml) ? xml.replaceFirst(r, '<$tag>$value</$tag>') : xml;
  }
  final b = RegExp('(<$block(?:\\s[^>]*)?>)([\\s\\S]*?)(</$block>)').firstMatch(xml);
  if (b == null) return xml;
  final inner = b.group(2)!;
  final r = RegExp('<$tag>[\\s\\S]*?</$tag>');
  final newInner = r.hasMatch(inner) ? inner.replaceFirst(r, '<$tag>$value</$tag>') : '$inner<$tag>$value</$tag>';
  return xml.replaceRange(b.start, b.end, '${b.group(1)}$newInner${b.group(3)}');
}

class HikNet {
  const HikNet({this.ip, this.mask, this.gateway, this.dns1, this.dns2, this.dhcp = false});
  final String? ip;
  final String? mask;
  final String? gateway;
  final String? dns1;
  final String? dns2;
  final bool dhcp;
}

/// Lee /ISAPI/System/Network/interfaces/1/ipAddress.
HikNet parseHikNet(String xml) {
  String? inner(String block) {
    final b = xmlBlock(xml, block);
    return b == null ? null : xmlTagValue(b, 'ipAddress');
  }

  var rest = xml;
  for (final b in ['DefaultGateway', 'PrimaryDNS', 'SecondaryDNS', 'Ipv6Mode', 'ipV6AddressingType']) {
    rest = rest.replaceAll(RegExp('<$b(?:\\s[^>]*)?>[\\s\\S]*?</$b>'), '');
  }
  return HikNet(
    ip: xmlTagValue(rest, 'ipAddress'),
    mask: xmlTagValue(rest, 'subnetMask'),
    gateway: inner('DefaultGateway'),
    dns1: inner('PrimaryDNS'),
    dns2: inner('SecondaryDNS'),
    dhcp: (xmlTagValue(xml, 'addressingType') ?? '') == 'dynamic',
  );
}

/// El mismo XML con DNS y/o puerta de enlace cambiados.
String hikNetFixXml(String xml, {String? dns1, String? dns2, String? gateway}) {
  var out = xml;
  String put(String x, String block, String ip) {
    if (RegExp('<$block(?:\\s[^>]*)?>').hasMatch(x)) return xmlSetIn(x, block, 'ipAddress', ip);
    final close = RegExp(r'</IPAddress>\s*$');
    final add = '<$block><ipAddress>$ip</ipAddress></$block>';
    return close.hasMatch(x) ? x.replaceFirst(close, '$add</IPAddress>') : x.replaceFirst('</IPAddress>', '$add</IPAddress>');
  }

  if (gateway != null) out = put(out, 'DefaultGateway', gateway);
  if (dns1 != null) out = put(out, 'PrimaryDNS', dns1);
  if (dns2 != null) out = put(out, 'SecondaryDNS', dns2);
  return out;
}

class StreamConf {
  const StreamConf({this.enabled, this.codec, this.fps, this.gop, this.smartCodec});
  final bool? enabled;
  final String? codec;
  final int? fps;
  final int? gop;
  final bool? smartCodec;

  /// Cuadros completos cada cuántos segundos (lo que tarda en aparecer la imagen).
  double? get keyframeSeconds => (fps == null || gop == null || fps == 0) ? null : gop! / fps!;
}

bool? _bool(String? v) => v == null ? null : v.trim().toLowerCase() == 'true';

/// Lee /ISAPI/Streaming/channels/101 (o 102).
StreamConf parseHikStream(String xml) {
  final video = xmlBlock(xml, 'Video') ?? '';
  final smart = xmlBlock(video, 'SmartCodec') ?? xmlBlock(xml, 'SmartCodec');
  final top = xml.split('<Transport').first;
  final maxRate = int.tryParse(xmlTagValue(video, 'maxFrameRate') ?? '');
  return StreamConf(
    enabled: _bool(xmlTagValue(top, 'enabled')),
    codec: xmlTagValue(video, 'videoCodecType'),
    fps: maxRate == null ? null : (maxRate >= 100 ? maxRate ~/ 100 : maxRate),
    gop: int.tryParse(xmlTagValue(video, 'GovLength') ?? ''),
    smartCodec: smart == null ? null : _bool(xmlTagValue(smart, 'enabled')),
  );
}

/// El XML del canal con lo que pide la app: H.265+/H.264+ apagado y un cuadro
/// completo por segundo ([gop] = cuadros por segundo), o el canal activado.
String hikStreamFixXml(String xml, {bool enable = false, int? gop, bool smartOff = false}) {
  var out = xml;
  if (enable) {
    final head = out.split('<Transport').first;
    final fixedHead = head.replaceFirst(RegExp(r'<enabled>\s*\w*\s*</enabled>'), '<enabled>true</enabled>');
    out = fixedHead + out.substring(head.length);
  }
  if (smartOff) {
    final video = RegExp(r'(<Video(?:\s[^>]*)?>)([\s\S]*?)(</Video>)').firstMatch(out);
    if (video != null) {
      final inner = xmlSetIn(video.group(2)!, 'SmartCodec', 'enabled', 'false');
      out = out.replaceRange(video.start, video.end, '${video.group(1)}$inner${video.group(3)}');
    }
  }
  if (gop != null) out = xmlSetIn(out, 'Video', 'GovLength', '$gop');
  return out;
}

/// Hik-Connect manda alertas al celular solo si la detección avisa al
/// "centro de vigilancia" (center).
bool hikTriggerHasCenter(String xml) =>
    RegExp(r'<notificationMethod>\s*center\s*</notificationMethod>').hasMatch(xml);

String hikTriggerAddCenter(String xml) {
  if (hikTriggerHasCenter(xml)) return xml;
  const item = '<EventTriggerNotification><id>center</id><notificationMethod>center</notificationMethod>'
      '<notificationRecurrence>beginning</notificationRecurrence></EventTriggerNotification>';
  if (xml.contains('</EventTriggerNotificationList>')) {
    return xml.replaceFirst('</EventTriggerNotificationList>', '$item</EventTriggerNotificationList>');
  }
  if (RegExp(r'<EventTriggerNotificationList\s*/>').hasMatch(xml)) {
    return xml.replaceFirst(
        RegExp(r'<EventTriggerNotificationList\s*/>'), '<EventTriggerNotificationList>$item</EventTriggerNotificationList>');
  }
  return xml.replaceFirst('</EventTrigger>', '<EventTriggerNotificationList>$item</EventTriggerNotificationList></EventTrigger>');
}

// --- Dahua (líneas "table.X.Y=valor") -------------------------------------------

/// Todas las líneas clave=valor, sin el "table." del principio.
Map<String, String> dahuaKv(String body) {
  final map = <String, String>{};
  for (final line in body.split(RegExp(r'\r?\n'))) {
    final i = line.indexOf('=');
    if (i <= 0) continue;
    var key = line.substring(0, i).trim();
    if (key.startsWith('table.')) key = key.substring(6);
    map[key] = line.substring(i + 1).trim();
  }
  return map;
}

/// Claves de "Codificación inteligente" que están encendidas.
List<String> dahuaSmartOnKeys(Map<String, String> kv) => [
      for (final e in kv.entries)
        if (RegExp(r'^SmartEncode(\[\d+\])*\.Enable$').hasMatch(e.key) && e.value.toLowerCase() == 'true') e.key,
    ];

/// Arma "&clave=valor&..." para setConfig (con los corchetes como vienen).
String dahuaSetQuery(Map<String, String> values) =>
    values.entries.map((e) => '${e.key}=${Uri.encodeComponent(e.value)}').join('&');

// --- Video para las apps -----------------------------------------------------------

/// Qué le falta al video principal para abrir rápido en la app (null = bien).
String? mainStreamProblem(StreamConf s) {
  if (s.smartCodec == true) {
    return 'Tiene H.265+/H.264+ (codificación inteligente): la app tarda varios segundos en mostrar la imagen.';
  }
  final k = s.keyframeSeconds;
  if (k != null && k > 2.01) {
    return 'Manda una imagen completa cada ${k.toStringAsFixed(k < 10 ? 1 : 0)} s: la app tarda eso en abrir.';
  }
  return null;
}
