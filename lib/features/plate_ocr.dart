import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';
import 'dart:ui' as ui;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

import 'plates.dart';

/// Una patente encontrada en una foto, con dónde está.
class PlateHit {
  const PlateHit(this.plate, this.box);

  final String plate;

  /// Rectángulo del texto en la foto (en píxeles de la foto).
  final Rect box;
}

/// Lee patentes en una foto con el lector de texto del teléfono (sin internet).
class PlateOcr {
  static TextRecognizer? _recognizer;

  static Future<List<PlateHit>> read(Uint8List jpeg, {PlateRegion region = PlateRegion.chile}) async {
    final rec = _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/ocr_${DateTime.now().microsecondsSinceEpoch}.jpg');
    await f.writeAsBytes(jpeg);
    try {
      final result = await rec.processImage(InputImage.fromFilePath(f.path));
      final hits = <PlateHit>[];
      void add(String text, Rect box) {
        for (final p in findPlates(text, region: region)) {
          if (!hits.any((h) => h.plate == p)) hits.add(PlateHit(p, box));
        }
      }

      for (final block in result.blocks) {
        for (final line in block.lines) {
          add(line.text, line.boundingBox);
        }
        // A veces la patente queda partida en dos líneas ("BBBB" / "12").
        if (block.lines.length > 1) add(block.lines.map((l) => l.text).join(' '), block.boundingBox);
      }
      return hits;
    } finally {
      try {
        await f.delete();
      } catch (_) {}
    }
  }

  /// Recorte (PNG) alrededor de la patente, con algo del auto, de hasta 480 px de ancho.
  static Future<Uint8List?> crop(Uint8List jpeg, Rect box) async {
    try {
      final codec = await ui.instantiateImageCodec(jpeg);
      final image = (await codec.getNextFrame()).image;
      final w = image.width.toDouble();
      final h = image.height.toDouble();
      final cw = max(box.width * 3.2, 160.0);
      final ch = max(box.height * 5.0, 110.0);
      final src = Rect.fromCenter(center: box.center, width: cw, height: ch).intersect(Rect.fromLTWH(0, 0, w, h));
      if (src.isEmpty) return null;
      final scale = min(1.0, 480 / src.width);
      final outW = max(1, (src.width * scale).round());
      final outH = max(1, (src.height * scale).round());
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(image, src, Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()), Paint()..filterQuality = FilterQuality.high);
      final out = await recorder.endRecording().toImage(outW, outH);
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      out.dispose();
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }
}
