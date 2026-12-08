import 'dart:typed_data';

import '../models/device.dart';
import '../services/camera_http.dart';

/// Foto en la máxima resolución que entrega la cámara o el grabador.
class HdSnapshot {
  /// Dirección de la foto según la marca (null = la marca no tiene una conocida).
  static String? pathFor(Device d, int channel) => switch (d.brand) {
        Brand.hikvision => '/ISAPI/Streaming/channels/${channel * 100 + 1}/picture',
        Brand.dahua => '/cgi-bin/snapshot.cgi?channel=$channel',
        Brand.vivotek => '/cgi-bin/viewer/video.jpg',
        Brand.axis => '/axis-cgi/jpg/image.cgi?camera=$channel',
        Brand.hanwha => '/stw-cgi/video.cgi?msubmenu=snapshot&action=view&Channel=${channel - 1}',
        _ => null,
      };

  /// Pide la foto. null si la marca no la entrega o no respondió.
  static Future<Uint8List?> fetch(CameraRef camera, {Duration timeout = const Duration(seconds: 15)}) async {
    final d = camera.device;
    final path = pathFor(d, camera.channel);
    if (path == null) return null;
    final http = CameraHttp(d);
    try {
      final r = await http.send('GET', path, timeout: timeout);
      final type = r.headers['content-type'] ?? '';
      if (r.statusCode == 200 && type.contains('image') && r.bodyBytes.length > 2000) return r.bodyBytes;
      return null;
    } catch (_) {
      return null;
    } finally {
      http.close();
    }
  }
}
