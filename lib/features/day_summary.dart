import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/device.dart';
import '../recording/recording.dart';
import '../recording/recording_api.dart';
import '../services/camera_http.dart';
import '../services/frame_cache.dart';

/// Un movimiento grabado (o, si no hay movimientos marcados, una hora del día).
class MotionEvent {
  const MotionEvent({required this.camera, required this.start, required this.end, this.hourly = false});

  final CameraRef camera;
  final DateTime start;
  final DateTime end;

  /// true = no es un movimiento: es la muestra de esa hora.
  final bool hourly;

  Duration get duration => end.difference(start);
  String get key => 'evt:${camera.device.id}#${camera.channel}#${start.millisecondsSinceEpoch}';
}

/// Dónde están las grabaciones de una cámara (el grabador, si la graba él).
({Device device, int channel})? recordingSourceOf(CameraRef c) {
  final rec = c.recordingSource;
  if (RecordingApi.supports(rec.device)) return (device: rec.device, channel: rec.channel);
  return null;
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Dirección RTSP para ver lo grabado desde [start].
String playbackUrl(Device d, int channel, DateTime start) {
  final user = Uri.encodeComponent(d.username);
  final pass = Uri.encodeComponent(d.password);
  final auth = d.username.isEmpty ? '' : '$user:$pass@';
  final base = 'rtsp://$auth${d.host}:${d.rtspPort}';
  if (d.brand == Brand.hikvision) {
    // Hikvision usa su hora local con "Z" al final.
    final t = '${start.year}${_two(start.month)}${_two(start.day)}T${_two(start.hour)}${_two(start.minute)}${_two(start.second)}Z';
    return '$base/Streaming/tracks/${channel * 100 + 1}?starttime=$t';
  }
  String dt(DateTime t) => '${t.year}_${_two(t.month)}_${_two(t.day)}_${_two(t.hour)}_${_two(t.minute)}_${_two(t.second)}';
  return '$base/cam/playback?channel=$channel&subtype=0&starttime=${dt(start)}&endtime=${dt(start.add(const Duration(hours: 2)))}';
}

/// Búsqueda Hikvision de un tipo de grabación (MOTION, VMD...).
String buildHikvisionTypedSearch(String searchId, int track, DateTime from, DateTime to, String type,
    {int position = 0, int maxResults = 50}) {
  return '<?xml version="1.0" encoding="utf-8"?><CMSearchDescription>'
      '<searchID>$searchId</searchID>'
      '<trackList><trackID>$track</trackID></trackList>'
      '<timeSpanList><timeSpan><startTime>${hikvisionTime(from)}</startTime>'
      '<endTime>${hikvisionTime(to)}</endTime></timeSpan></timeSpanList>'
      '<maxResults>$maxResults</maxResults><searchResultPostion>$position</searchResultPostion>'
      '<metadataList><metadataDescriptor>//recordType.meta.std-cgi.com/$type</metadataDescriptor></metadataList>'
      '</CMSearchDescription>';
}

/// Dahua: "items[0].StartTime=..." / "items[0].EndTime=..." → tramos.
List<({DateTime start, DateTime end})> parseDahuaFileSpans(String body) {
  final starts = <int, DateTime>{};
  final ends = <int, DateTime>{};
  for (final m in RegExp(r'items\[(\d+)\]\.(StartTime|EndTime)=(.+)').allMatches(body)) {
    final i = int.parse(m.group(1)!);
    final t = parseDeviceTime(m.group(3));
    if (t == null) continue;
    (m.group(2) == 'StartTime' ? starts : ends)[i] = t;
  }
  return [
    for (final i in starts.keys)
      if (ends[i] != null) (start: starts[i]!, end: ends[i]!),
  ];
}

/// Ordena y junta tramos que casi se tocan (menos de [gap] entre uno y otro).
/// Se descartan los de más de [maxLength] (son grabación continua, no movimientos).
List<({DateTime start, DateTime end})> mergeSpans(
  List<({DateTime start, DateTime end})> spans, {
  Duration gap = const Duration(seconds: 20),
  Duration maxLength = const Duration(minutes: 30),
}) {
  final list = spans.where((s) => s.end.isAfter(s.start) && s.end.difference(s.start) <= maxLength).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  final out = <({DateTime start, DateTime end})>[];
  for (final s in list) {
    if (out.isNotEmpty && s.start.difference(out.last.end) < gap) {
      final last = out.removeLast();
      out.add((start: last.start, end: s.end.isAfter(last.end) ? s.end : last.end));
    } else {
      out.add(s);
    }
  }
  return out;
}

/// Movimientos 0-23 h: cuántos empiezan en cada hora.
List<int> perHour(Iterable<MotionEvent> events) {
  final h = List.filled(24, 0);
  for (final e in events) {
    if (!e.hourly) h[e.start.hour]++;
  }
  return h;
}

class MotionSearchException implements Exception {
  MotionSearchException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Busca los movimientos grabados de una cámara entre [from] y [to].
Future<List<MotionEvent>> findMotion(CameraRef camera, DateTime from, DateTime to) async {
  final src = recordingSourceOf(camera);
  if (src == null) throw MotionSearchException('Esta cámara no tiene grabaciones que la app pueda buscar.');
  final http = CameraHttp(src.device);
  try {
    final spans = src.device.brand == Brand.hikvision
        ? await _hikMotion(http, src.channel, from, to)
        : await _dahuaMotion(http, src.channel, from, to);
    return [
      for (final s in mergeSpans(spans)) MotionEvent(camera: camera, start: s.start, end: s.end),
    ];
  } finally {
    http.close();
  }
}

final _random = Random();

String _searchId() {
  String hex(int n) => List.generate(n, (_) => _random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-${hex(4)}-${hex(4)}-${hex(12)}'.toUpperCase();
}

Future<List<({DateTime start, DateTime end})>> _hikMotion(CameraHttp http, int channel, DateTime from, DateTime to) async {
  // Según el modelo el tipo se llama de una u otra forma: se prueban en orden.
  for (final type in ['MOTION', 'VMD', 'EDR', 'AllEvent']) {
    final spans = <({DateTime start, DateTime end})>[];
    var answered = false;
    final id = _searchId();
    for (var page = 0; page < 8; page++) {
      final r = await http.send(
        'POST',
        '/ISAPI/ContentMgmt/search',
        body: buildHikvisionTypedSearch(id, channel * 100 + 1, from, to, type, position: page * 50),
        contentType: 'application/xml',
        timeout: const Duration(seconds: 20),
      );
      if (r.statusCode == 401 || r.statusCode == 403) throw MotionSearchException('Usuario o contraseña sin permiso para buscar grabaciones.');
      if (r.statusCode != 200) break;
      answered = true;
      final res = parseHikvisionSearch(r.body);
      spans.addAll([for (final s in res.spans) (start: s.start, end: s.end)]);
      if (!res.more || res.spans.isEmpty) break;
    }
    if (answered && mergeSpans(spans).isNotEmpty) return spans;
  }
  return const [];
}

Future<List<({DateTime start, DateTime end})>> _dahuaMotion(CameraHttp http, int channel, DateTime from, DateTime to) async {
  Future<String?> get(String path) async {
    final r = await http.send('GET', path, timeout: const Duration(seconds: 20));
    if (r.statusCode == 401 || r.statusCode == 403) throw MotionSearchException('Usuario o contraseña sin permiso para buscar grabaciones.');
    return r.statusCode == 200 ? r.body : null;
  }

  final created = await get('/cgi-bin/mediaFileFind.cgi?action=factory.create');
  final object = created == null ? null : RegExp(r'result=(\S+)').firstMatch(created)?.group(1);
  if (object == null) throw MotionSearchException('El grabador no permitió buscar grabaciones.');
  final spans = <({DateTime start, DateTime end})>[];
  try {
    final start = Uri.encodeComponent(dahuaTime(from));
    final end = Uri.encodeComponent(dahuaTime(to));
    final found = await get('/cgi-bin/mediaFileFind.cgi?action=findFile&object=$object'
        '&condition.Channel=$channel&condition.StartTime=$start&condition.EndTime=$end'
        '&condition.Types[0]=dav&condition.Events[0]=VideoMotion');
    if (found != null) {
      for (var page = 0; page < 10; page++) {
        final next = await get('/cgi-bin/mediaFileFind.cgi?action=findNextFile&object=$object&count=100');
        if (next == null) break;
        final batch = parseDahuaFileSpans(next);
        spans.addAll(batch);
        if (batch.length < 100) break;
      }
      await get('/cgi-bin/mediaFileFind.cgi?action=close&object=$object');
    }
  } finally {
    try {
      await get('/cgi-bin/mediaFileFind.cgi?action=destroy&object=$object');
    } catch (_) {}
  }
  return spans;
}

/// Muestras del día hora por hora (cuando el grabador no marca movimientos).
List<MotionEvent> hourlySamples(CameraRef camera, DateTime day, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final out = <MotionEvent>[];
  for (var h = 0; h < 24; h++) {
    final t = DateTime(day.year, day.month, day.day, h, 0, 30);
    if (t.isAfter(n.subtract(const Duration(minutes: 2)))) break;
    out.add(MotionEvent(camera: camera, start: t, end: t.add(const Duration(minutes: 1)), hourly: true));
  }
  return out.reversed.toList();
}

/// Saca una foto de lo grabado en un momento (para las miniaturas).
/// De a dos a la vez, y se guardan para no pedirlas de nuevo.
class EventThumbs {
  EventThumbs._();
  static final instance = EventThumbs._();

  static const _parallel = 2;
  final _queue = <_Job>[];
  int _running = 0;

  Future<Uint8List?> get(MotionEvent e) async {
    final cached = await FrameCache.instance.get(e.key);
    if (cached != null) return cached;
    final src = recordingSourceOf(e.camera);
    if (src == null) return null;
    final job = _Job(e.key, playbackUrl(src.device, src.channel, e.start.add(const Duration(seconds: 2))));
    _queue.add(job);
    _pump();
    return job.done.future;
  }

  /// Ya no se necesita (la miniatura salió de la pantalla).
  void cancel(MotionEvent e) {
    for (final j in _queue.where((j) => j.key == e.key)) {
      if (!j.done.isCompleted) j.done.complete(null);
    }
    _queue.removeWhere((j) => j.key == e.key);
  }

  void _pump() {
    while (_running < _parallel && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      _running++;
      _run(job).whenComplete(() {
        _running--;
        _pump();
      });
    }
  }

  Future<void> _run(_Job job) async {
    final player = Player();
    // La salida de video hace falta para poder sacar la foto.
    VideoController(player);
    try {
      final dynamic platform = player.platform;
      try {
        await platform.setProperty('rtsp-transport', 'tcp');
        await platform.setProperty('network-timeout', '10');
      } catch (_) {}
      await player.setVolume(0);
      await player.open(Media(job.url));
      // Espera el primer cuadro (hasta 12 s).
      final deadline = DateTime.now().add(const Duration(seconds: 12));
      while ((player.state.width ?? 0) == 0 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      Uint8List? bytes;
      if ((player.state.width ?? 0) > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        bytes = await player.screenshot();
      }
      if (bytes != null && bytes.isNotEmpty) await FrameCache.instance.save(job.key, bytes);
      if (!job.done.isCompleted) job.done.complete(bytes);
    } catch (_) {
      if (!job.done.isCompleted) job.done.complete(null);
    } finally {
      await player.dispose();
    }
  }
}

class _Job {
  _Job(this.key, this.url);
  final String key;
  final String url;
  final done = Completer<Uint8List?>();
}
