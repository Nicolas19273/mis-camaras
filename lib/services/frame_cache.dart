import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Última imagen vista de cada cámara (JPEG). Se muestra al instante mientras
/// la cámara conecta, en vez de un cuadro negro. Se guarda en la memoria y en
/// la caché del teléfono (Android la puede borrar si necesita espacio).
class FrameCache {
  FrameCache._();

  static final instance = FrameCache._();

  static const _maxBytes = 40 * 1024 * 1024;

  /// En orden de uso: la primera es la más antigua.
  final _mem = <String, Uint8List>{};
  int _bytes = 0;
  Directory? _dir;

  /// Clave por defecto: la dirección sin usuario ni contraseña.
  static String keyForUrl(String url) => url.replaceAll(RegExp(r'//[^@/\s]+@'), '//');

  /// Solo memoria (inmediato).
  Uint8List? peek(String key) {
    final v = _mem.remove(key);
    if (v != null) _mem[key] = v;
    return v;
  }

  /// Memoria o, si no está, el archivo guardado.
  Future<Uint8List?> get(String key) async {
    final m = peek(key);
    if (m != null) return m;
    try {
      final f = await _file(key);
      if (await f.exists()) {
        final bytes = await f.readAsBytes();
        if (bytes.isNotEmpty) {
          _put(key, bytes);
          return bytes;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> save(String key, Uint8List bytes) async {
    if (bytes.isEmpty) return;
    _put(key, bytes);
    try {
      final f = await _file(key);
      await f.writeAsBytes(bytes);
    } catch (_) {}
  }

  void _put(String key, Uint8List bytes) {
    final old = _mem.remove(key);
    if (old != null) _bytes -= old.length;
    _mem[key] = bytes;
    _bytes += bytes.length;
    while (_bytes > _maxBytes && _mem.length > 1) {
      final k = _mem.keys.first;
      _bytes -= _mem.remove(k)!.length;
    }
  }

  Future<File> _file(String key) async {
    var dir = _dir;
    if (dir == null) {
      dir = Directory('${(await getTemporaryDirectory()).path}/ultimas_imagenes');
      if (!await dir.exists()) await dir.create(recursive: true);
      _dir = dir;
    }
    return File('${dir.path}/${sha1.convert(utf8.encode(key))}.jpg');
  }
}
