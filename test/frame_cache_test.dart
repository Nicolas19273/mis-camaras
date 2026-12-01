import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/services/frame_cache.dart';

/// La última imagen se guarda por cámara, sin la contraseña en la clave.
void main() {
  test('La clave no lleva usuario ni contraseña', () {
    expect(
      FrameCache.keyForUrl('rtsp://admin:Cl4ve%40@192.168.1.64:554/Streaming/Channels/102'),
      'rtsp://192.168.1.64:554/Streaming/Channels/102',
    );
    expect(FrameCache.keyForUrl('rtsp://10.0.0.5/live'), 'rtsp://10.0.0.5/live');
  });
}
