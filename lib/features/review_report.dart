import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'detector.dart';

/// Qué está mal en un movimiento marcado para revisión.
enum ReviewReason {
  falso('Marcó algo que no es'),
  falto('No marcó algo que sí estaba'),
  otro('Otra cosa');

  const ReviewReason(this.label);
  final String label;
}

/// Movimientos que el usuario marcó como mal detectados (quedan guardados
/// hasta enviarlos).
class ReviewFlags {
  ReviewFlags._();

  static final instance = ReviewFlags._();
  static const _prefsKey = 'revision_v1';

  final _flags = <String, Map<String, dynamic>>{};
  Future<void>? _loading;

  Future<void> load() => _loading ??= () async {
        try {
          final prefs = await SharedPreferences.getInstance();
          final raw = prefs.getString(_prefsKey);
          if (raw == null) return;
          final data = jsonDecode(raw) as Map<String, dynamic>;
          data.forEach((k, v) => _flags[k] = Map<String, dynamic>.from(v as Map));
        } catch (_) {}
      }();

  ReviewReason? reasonOf(String key) {
    final r = _flags[key]?['motivo'];
    for (final v in ReviewReason.values) {
      if (v.name == r) return v;
    }
    return null;
  }

  List<String> get keys => _flags.keys.toList();
  int get count => _flags.length;
  Map<String, dynamic>? infoOf(String key) => _flags[key];

  Future<void> flag(String key, ReviewReason reason, {Map<String, Object> extra = const {}}) async {
    _flags[key] = {'motivo': reason.name, 'marcado': DateTime.now().toIso8601String(), ...extra};
    await _save();
  }

  Future<void> unflag(String key) async {
    _flags.remove(key);
    await _save();
  }

  Future<void> clear() async {
    _flags.clear();
    await _save();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(_flags));
    } catch (_) {}
  }
}

/// Datos comunes de cada informe: versión de la app y del detector.
Map<String, Object> reviewHeader() => {
      'app': AppConfig.versionName,
      'creado': DateTime.now().toIso8601String(),
      'detector': Detector.instance.describe(),
      if (Detector.instance.error != null) 'error_detector': Detector.instance.error!,
    };

/// Arma un .zip con [files] (nombre → contenido) y abre "Compartir" para
/// mandarlo (WhatsApp, Drive, correo...) y adjuntarlo en el chat con Claude.
Future<void> shareReview(String name, Map<String, List<int>> files, {String? text}) async {
  final archive = Archive();
  files.forEach((path, bytes) => archive.addFile(ArchiveFile(path, bytes.length, bytes)));
  final List<int>? zip = ZipEncoder().encode(archive);
  if (zip == null) throw StateError('No se pudo armar el archivo');
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/$name.zip');
  await f.writeAsBytes(zip, flush: true);
  await Share.shareXFiles([XFile(f.path, mimeType: 'application/zip')], text: text ?? name);
}

/// Texto JSON legible.
List<int> prettyJson(Object data) => utf8.encode(const JsonEncoder.withIndent('  ').convert(data));

/// Nombre de archivo con fecha y hora.
String reviewStamp([DateTime? t]) {
  final n = t ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${n.year}${two(n.month)}${two(n.day)}_${two(n.hour)}${two(n.minute)}${two(n.second)}';
}
