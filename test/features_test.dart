import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/features/day_summary.dart';
import 'package:mis_camaras/features/plates.dart';
import 'package:mis_camaras/features/voice_command.dart';
import 'package:mis_camaras/models/device.dart';

/// Funciones nuevas: patentes, resumen del día y comandos de voz.
void main() {
  group('Patentes', () {
    test('Formatos chilenos y separadores', () {
      expect(findPlates('BB·BB·12'), ['BBBB12']);
      expect(findPlates('CHILE\nGH-KL 34'), ['GHKL34']);
      expect(findPlates('ab 1234'), ['AB1234']);
      expect(findPlates('BCD12'), ['BCD12']);
    });

    test('Corrige una confusión típica del lector', () {
      // 0 leído en vez de D en la parte de letras; O en vez de 0 en los números.
      expect(findPlates('B0BB12'), ['BDBB12']);
      expect(findPlates('BBBB1O'), ['BBBB10']);
    });

    test('No confunde la fecha ni el nombre de la cámara', () {
      expect(findPlates('2026-12-08 10:24:13'), isEmpty);
      expect(findPlates('CAMARA 01 ENTRADA'), isEmpty);
      expect(findPlates('ENTRADA PRINCIPAL'), isEmpty);
    });

    test('Se ve como en la placa', () {
      expect(formatPlate('BBBB12'), 'BB·BB·12');
      expect(formatPlate('AB1234'), 'AB·12·34');
      expect(formatPlate('BCD12'), 'BCD·12');
    });

    test('La misma patente seguida no cuenta dos veces', () {
      final t0 = DateTime(2026, 12, 8, 10);
      var (list, r, isNew) = mergeSighting([], 'BBBB12', 'Entrada', t0);
      expect(isNew, isTrue);
      (list, r, isNew) = mergeSighting(list, 'BBBB12', 'Entrada', t0.add(const Duration(seconds: 40)));
      expect(isNew, isFalse);
      expect(r.count, 1);
      (list, r, isNew) = mergeSighting(list, 'BBBB12', 'Portón', t0.add(const Duration(minutes: 30)));
      expect(isNew, isTrue);
      expect(r.count, 2);
      expect(r.camera, 'Portón');
      expect(list.length, 1);
      final back = PlateRecord.fromJson(r.toJson());
      expect(back.count, 2);
      expect(back.times.length, 2);
    });
  });

  group('Resumen del día', () {
    const nvrH = Device(id: 'n', name: 'NVR', brand: Brand.hikvision, host: '192.168.1.10', channels: 8, password: 'cl@ve');
    const nvrD = Device(id: 'd', name: 'XVR', brand: Brand.dahua, host: '192.168.1.20', channels: 4, password: 'x');

    test('Dirección para ver lo grabado', () {
      final t = DateTime(2026, 12, 8, 9, 5, 7);
      expect(playbackUrl(nvrH, 3, t), 'rtsp://admin:cl%40ve@192.168.1.10:554/Streaming/tracks/301?starttime=20261208T090507Z');
      expect(
        playbackUrl(nvrD, 2, t),
        'rtsp://admin:x@192.168.1.20:554/cam/playback?channel=2&subtype=0&starttime=2026_12_08_09_05_07&endtime=2026_12_08_11_05_07',
      );
    });

    test('Junta tramos seguidos y descarta la grabación continua', () {
      final d = DateTime(2026, 12, 8);
      final spans = [
        (start: d.add(const Duration(hours: 10)), end: d.add(const Duration(hours: 10, seconds: 20))),
        (start: d.add(const Duration(hours: 10, seconds: 30)), end: d.add(const Duration(hours: 10, seconds: 50))),
        (start: d.add(const Duration(hours: 11)), end: d.add(const Duration(hours: 11, seconds: 15))),
        (start: d.add(const Duration(hours: 1)), end: d.add(const Duration(hours: 2))),
      ];
      final out = mergeSpans(spans);
      expect(out.length, 2);
      expect(out.first.end, d.add(const Duration(hours: 10, seconds: 50)));
    });

    test('Lee los archivos de Dahua', () {
      const body = 'found=2\r\nitems[0].Channel=1\r\nitems[0].StartTime=2026-12-08 10:00:01\r\n'
          'items[0].EndTime=2026-12-08 10:00:41\r\nitems[1].StartTime=2026-12-08 12:30:00\r\nitems[1].EndTime=2026-12-08 12:31:10\r\n';
      final spans = parseDahuaFileSpans(body);
      expect(spans.length, 2);
      expect(spans.first.start, DateTime(2026, 12, 8, 10, 0, 1));
    });

    test('Búsqueda Hikvision por tipo y conteo por hora', () {
      final xml = buildHikvisionTypedSearch('ID', 101, DateTime(2026, 12, 8), DateTime(2026, 12, 8, 23, 59, 59), 'MOTION');
      expect(xml, contains('//recordType.meta.std-cgi.com/MOTION'));
      expect(xml, contains('<trackID>101</trackID>'));
      final cam = CameraRef(nvrH, 1);
      final events = [
        MotionEvent(camera: cam, start: DateTime(2026, 12, 8, 10, 1), end: DateTime(2026, 12, 8, 10, 2)),
        MotionEvent(camera: cam, start: DateTime(2026, 12, 8, 10, 30), end: DateTime(2026, 12, 8, 10, 31)),
        MotionEvent(camera: cam, start: DateTime(2026, 12, 8, 18, 0), end: DateTime(2026, 12, 8, 18, 1)),
      ];
      final h = perHour(events);
      expect(h[10], 2);
      expect(h[18], 1);
      expect(hourlySamples(cam, DateTime(2026, 12, 8), now: DateTime(2026, 12, 8, 3, 30)).length, 4);
    });
  });

  group('Comandos de voz', () {
    test('Entiende qué hacer', () {
      expect(parseVoice('Muéstrame la entrada').toString(), 'VoiceAction.openCamera(entrada)');
      expect(parseVoice('foto del patio').toString(), 'VoiceAction.photo(patio)');
      expect(parseVoice('resumen del día de la bodega').toString(), 'VoiceAction.summary(bodega)');
      expect(parseVoice('¿Qué pasó hoy?').action, VoiceAction.summary);
      expect(parseVoice('ver las patentes').action, VoiceAction.plates);
      expect(parseVoice('grupo exterior').toString(), 'VoiceAction.group(exterior)');
      expect(parseVoice('mosaico').action, VoiceAction.live);
      expect(parseVoice('cámara uno').toString(), 'VoiceAction.openCamera(1)');
    });

    test('Encuentra la cámara aunque se diga distinto', () {
      final names = ['Entrada principal', 'Patio trasero', 'Bodega', 'Cámara 1'];
      expect(bestMatch('entrada', names), 0);
      expect(bestMatch('patio', names), 1);
      expect(bestMatch('vodega', names), 2);
      expect(bestMatch('1', names), 3);
      expect(bestMatch('cocina', names), isNull);
    });
  });
}
