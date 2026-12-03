import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

/// Guarda cada captura que manda la prueba en la carpeta capturas/.
Future<void> main() => integrationDriver(
      onScreenshot: (String nombre, List<int> bytes, [Map<String, Object?>? args]) async {
        final archivo = File('capturas/$nombre.png');
        await archivo.create(recursive: true);
        await archivo.writeAsBytes(bytes);
        return true;
      },
    );
