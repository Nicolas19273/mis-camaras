import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Formato de patentes que se buscan en el texto leído.
enum PlateRegion { chile, any }

/// Letras de las patentes chilenas nuevas (sin vocales, ni M, N, Ñ, Q).
const chileLetters = 'BCDFGHJKLPRSTVWXYZ';

// Confusiones típicas del lector de texto.
const _toLetter = {'8': 'B', '5': 'S', '2': 'Z', '6': 'G', '0': 'D', '7': 'T'};
const _toDigit = {'O': '0', 'D': '0', 'Q': '0', 'U': '0', 'I': '1', 'L': '1', 'T': '7', 'Z': '2', 'S': '5', 'B': '8', 'G': '6'};
const _toOldLetter = {'0': 'O', '1': 'I', '8': 'B', '5': 'S', '2': 'Z', '6': 'G'};

/// Intenta leer [w] con el patrón dado (L = letra, D = número), corrigiendo
/// como máximo [maxFixes] caracteres confundidos. Devuelve la patente o null.
String? _coerce(String w, String pattern, {required String letters, required Map<String, String> fixLetter, int maxFixes = 1}) {
  if (w.length != pattern.length) return null;
  final out = StringBuffer();
  var fixes = 0;
  for (var i = 0; i < w.length; i++) {
    final ch = w[i];
    if (pattern[i] == 'L') {
      if (letters.contains(ch)) {
        out.write(ch);
      } else if (fixLetter[ch] != null && letters.contains(fixLetter[ch]!)) {
        out.write(fixLetter[ch]);
        fixes++;
      } else {
        return null;
      }
    } else {
      if (RegExp(r'\d').hasMatch(ch)) {
        out.write(ch);
      } else if (_toDigit[ch] != null) {
        out.write(_toDigit[ch]);
        fixes++;
      } else {
        return null;
      }
    }
    if (fixes > maxFixes) return null;
  }
  return out.toString();
}

/// Busca patentes en un texto leído por la cámara (OCR).
/// Chile: autos BBBB12 (nuevas) y AB1234 (antiguas); motos BBB12 y AB123.
List<String> findPlates(String text, {PlateRegion region = PlateRegion.chile}) {
  final found = <String>[];
  void add(String? p) {
    if (p != null && !found.contains(p)) found.add(p);
  }

  for (final line in text.toUpperCase().split(RegExp(r'[\n\r]+'))) {
    // Se quitan separadores (BB·BB·12, BB-BB-12, BB BB 12) y todo lo que no sea letra o número.
    final clean = line.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (clean.length < 5) continue;
    if (region == PlateRegion.any) {
      for (final m in RegExp(r'[A-Z0-9]{5,8}').allMatches(clean)) {
        final w = m.group(0)!;
        final letters = RegExp(r'[A-Z]').allMatches(w).length;
        final digits = w.length - letters;
        if (letters >= 2 && digits >= 2) add(w);
      }
      continue;
    }
    // Primero las coincidencias exactas; si no hay, con una corrección.
    for (final maxFixes in [0, 1]) {
      final before = found.length;
      for (var i = 0; i + 6 <= clean.length; i++) {
        final w = clean.substring(i, i + 6);
        add(_coerce(w, 'LLLLDD', letters: chileLetters, fixLetter: _toLetter, maxFixes: maxFixes) ??
            _coerce(w, 'LLDDDD', letters: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', fixLetter: _toOldLetter, maxFixes: maxFixes));
      }
      // Motos (5 caracteres), solo si la línea es justo eso: evita falsos positivos.
      if (clean.length == 5) {
        add(_coerce(clean, 'LLLDD', letters: chileLetters, fixLetter: _toLetter, maxFixes: maxFixes) ??
            _coerce(clean, 'LLDDD', letters: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', fixLetter: _toOldLetter, maxFixes: maxFixes));
      }
      if (found.length > before) break;
    }
  }
  return found;
}

/// "BBBB12" → "BB·BB·12"; "AB1234" → "AB·12·34"; motos "BBB·12".
String formatPlate(String p) {
  if (RegExp(r'^[A-Z]{4}\d{2}$').hasMatch(p)) return '${p.substring(0, 2)}·${p.substring(2, 4)}·${p.substring(4)}';
  if (RegExp(r'^[A-Z]{2}\d{4}$').hasMatch(p)) return '${p.substring(0, 2)}·${p.substring(2, 4)}·${p.substring(4)}';
  if (RegExp(r'^[A-Z]{3}\d{2}$').hasMatch(p)) return '${p.substring(0, 3)}·${p.substring(3)}';
  if (RegExp(r'^[A-Z]{2}\d{3}$').hasMatch(p)) return '${p.substring(0, 2)}·${p.substring(2)}';
  return p;
}

/// Una patente registrada en un cliente.
class PlateRecord {
  PlateRecord({
    required this.plate,
    required this.first,
    required this.last,
    required this.camera,
    this.count = 1,
    this.photo,
    this.label,
    List<DateTime>? times,
  }) : times = times ?? [last];

  final String plate;
  DateTime first;
  DateTime last;

  /// Nombre de la cámara que la vio la última vez.
  String camera;
  int count;

  /// Archivo con el recorte de la foto (la última vez).
  String? photo;

  /// Nombre si es conocida ("Auto de Carlos").
  String? label;

  /// Últimas veces que se vio (hasta 30).
  final List<DateTime> times;

  bool get known => (label ?? '').trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
        'p': plate,
        'f': first.millisecondsSinceEpoch,
        'l': last.millisecondsSinceEpoch,
        'c': camera,
        'n': count,
        if (photo != null) 'ph': photo,
        if (label != null) 'lb': label,
        't': [for (final t in times) t.millisecondsSinceEpoch],
      };

  factory PlateRecord.fromJson(Map<String, dynamic> j) => PlateRecord(
        plate: j['p'] as String,
        first: DateTime.fromMillisecondsSinceEpoch(j['f'] as int),
        last: DateTime.fromMillisecondsSinceEpoch(j['l'] as int),
        camera: j['c'] as String? ?? '',
        count: j['n'] as int? ?? 1,
        photo: j['ph'] as String?,
        label: j['lb'] as String?,
        times: [for (final t in (j['t'] as List<dynamic>? ?? const [])) DateTime.fromMillisecondsSinceEpoch(t as int)],
      );
}

/// Junta una lectura nueva con lo registrado. Si la misma patente se vio hace
/// menos de [window], solo se actualiza (no es una pasada nueva).
/// Devuelve (lista, registro, esNueva).
(List<PlateRecord>, PlateRecord, bool) mergeSighting(
  List<PlateRecord> list,
  String plate,
  String camera,
  DateTime at, {
  Duration window = const Duration(minutes: 3),
}) {
  final i = list.indexWhere((r) => r.plate == plate);
  if (i < 0) {
    final r = PlateRecord(plate: plate, first: at, last: at, camera: camera);
    return ([r, ...list], r, true);
  }
  final r = list[i];
  final again = at.difference(r.last) > window;
  r.last = at;
  r.camera = camera;
  if (again) {
    r.count++;
    r.times.insert(0, at);
    if (r.times.length > 30) r.times.removeRange(30, r.times.length);
  }
  final out = [...list]..removeAt(i);
  return ([r, ...out], r, again);
}

/// Patentes de cada cliente, guardadas por separado.
class PlateStore {
  static const maxRecords = 500;
  static String _key(String profileId) => 'patentes_v1_$profileId';

  static Future<List<PlateRecord>> load(String profileId) async {
    final raw = (await SharedPreferences.getInstance()).getString(_key(profileId));
    if (raw == null) return [];
    try {
      return [for (final j in jsonDecode(raw) as List<dynamic>) PlateRecord.fromJson(j as Map<String, dynamic>)];
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(String profileId, List<PlateRecord> list) async {
    final keep = list.length > maxRecords ? list.sublist(0, maxRecords) : list;
    for (final r in list.skip(keep.length)) {
      _deleteFile(r.photo);
    }
    await (await SharedPreferences.getInstance()).setString(_key(profileId), jsonEncode([for (final r in keep) r.toJson()]));
  }

  /// Registra una lectura. [photo] = recorte PNG (se guarda si es pasada nueva).
  static Future<(PlateRecord, bool)> register(String profileId, String plate, String camera, {Uint8List? photo, DateTime? at}) async {
    final list = await load(profileId);
    final (out, record, isNew) = mergeSighting(list, plate, camera, at ?? DateTime.now());
    if (photo != null && (isNew || record.photo == null)) {
      try {
        final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/patentes/$profileId');
        if (!await dir.exists()) await dir.create(recursive: true);
        final f = File('${dir.path}/${plate}_${DateTime.now().millisecondsSinceEpoch}.png');
        await f.writeAsBytes(photo);
        _deleteFile(record.photo);
        record.photo = f.path;
      } catch (_) {}
    }
    await save(profileId, out);
    return (record, isNew);
  }

  static Future<void> update(String profileId, PlateRecord record) async {
    final list = await load(profileId);
    final i = list.indexWhere((r) => r.plate == record.plate);
    if (i >= 0) list[i] = record;
    await save(profileId, list);
  }

  static Future<void> remove(String profileId, String plate) async {
    final list = await load(profileId);
    for (final r in list.where((r) => r.plate == plate)) {
      _deleteFile(r.photo);
    }
    list.removeWhere((r) => r.plate == plate);
    await save(profileId, list);
  }

  /// Borra todo lo del cliente (al borrar el cliente).
  static Future<void> deleteAll(String profileId) async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_key(profileId));
    await p.remove(_camsKey(profileId));
    await p.remove(_onKey(profileId));
    try {
      final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/patentes/$profileId');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  // --- Configuración del lector, por cliente ---------------------------------

  static String _camsKey(String profileId) => 'patentes_camaras_$profileId';
  static String _onKey(String profileId) => 'patentes_activo_$profileId';

  static Future<List<String>> readerCameras(String profileId) async =>
      (await SharedPreferences.getInstance()).getStringList(_camsKey(profileId)) ?? const [];

  static Future<void> setReaderCameras(String profileId, List<String> keys) async =>
      (await SharedPreferences.getInstance()).setStringList(_camsKey(profileId), keys);

  static Future<bool> readerOn(String profileId) async =>
      (await SharedPreferences.getInstance()).getBool(_onKey(profileId)) ?? false;

  static Future<void> setReaderOn(String profileId, bool on) async =>
      (await SharedPreferences.getInstance()).setBool(_onKey(profileId), on);

  static void _deleteFile(String? path) {
    if (path == null) return;
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
}
