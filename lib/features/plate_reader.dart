import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../models/device.dart';
import '../services/app_store.dart';
import 'plate_ocr.dart';
import 'plates.dart';
import 'snapshot.dart';

/// Última lectura (para mostrarla en vivo en la pantalla de patentes).
class LiveRead {
  const LiveRead(this.plate, this.camera, this.at, this.isNew);

  final String plate;
  final String camera;
  final DateTime at;
  final bool isNew;
}

/// Lector de patentes: mientras el cliente está abierto en la app (y el
/// teléfono en su red), saca fotos HD de las cámaras elegidas cada pocos
/// segundos, lee las patentes y las registra en ese cliente.
class PlateReaderService extends ChangeNotifier with WidgetsBindingObserver {
  PlateReaderService._();

  static final instance = PlateReaderService._();

  AppStore? _store;
  String? _profileId;
  bool _on = false;
  List<String> _cameraKeys = const [];
  Timer? _timer;
  bool _busy = false;
  bool _background = false;

  /// Segundos entre fotos de cada cámara.
  int interval = 3;

  String status = 'Apagado';
  final recent = <LiveRead>[];
  int readsToday = 0;

  bool get on => _on;
  List<String> get cameraKeys => _cameraKeys;
  bool get running => _timer != null;

  /// Se llama al entrar a un cliente.
  Future<void> attach(AppStore store) async {
    if (_store == null) WidgetsBinding.instance.addObserver(this);
    _store = store;
    _profileId = store.activeProfile?.id;
    recent.clear();
    readsToday = 0;
    await reload();
  }

  /// Se llama al salir del cliente.
  void detach() {
    _stop();
    _profileId = null;
    status = 'Apagado';
    notifyListeners();
  }

  Future<void> reload() async {
    final id = _profileId;
    if (id == null) return;
    _on = await PlateStore.readerOn(id);
    _cameraKeys = await PlateStore.readerCameras(id);
    _restart();
  }

  Future<void> setOn(bool value) async {
    final id = _profileId;
    if (id == null) return;
    _on = value;
    await PlateStore.setReaderOn(id, value);
    _restart();
  }

  Future<void> setCameras(List<String> keys) async {
    final id = _profileId;
    if (id == null) return;
    _cameraKeys = keys;
    await PlateStore.setReaderCameras(id, keys);
    _restart();
  }

  void setInterval(int seconds) {
    interval = seconds;
    _restart();
  }

  List<CameraRef> _cameras() {
    final store = _store;
    if (store == null) return const [];
    return [
      for (final c in store.allCameras)
        if (_cameraKeys.contains(cameraKey(c))) c,
    ];
  }

  static String cameraKey(CameraRef c) => '${c.device.id}#${c.channel}';

  void _restart() {
    _stop();
    if (!_on || _profileId == null || _background) {
      status = _on ? 'En pausa' : 'Apagado';
      notifyListeners();
      return;
    }
    if (_cameraKeys.isEmpty) {
      status = 'Elige qué cámaras leen patentes';
      notifyListeners();
      return;
    }
    _timer = Timer.periodic(Duration(seconds: interval), (_) => _tick());
    status = 'Leyendo…';
    notifyListeners();
    _tick();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _tick() async {
    final store = _store;
    final id = _profileId;
    if (_busy || store == null || id == null) return;
    _busy = true;
    try {
      final cams = _cameras().where((c) => store.isHere(c.device)).toList();
      if (cams.isEmpty) {
        status = 'Las cámaras elegidas no están en esta red';
        notifyListeners();
        return;
      }
      status = cams.length == 1 ? 'Leyendo ${cams.first.label}' : 'Leyendo ${cams.length} cámaras';
      for (final cam in cams) {
        if (_profileId != id || !_on) break;
        final jpeg = await HdSnapshot.fetch(cam, timeout: const Duration(seconds: 8));
        if (jpeg == null) continue;
        final hits = await PlateOcr.read(jpeg);
        for (final h in hits) {
          final photo = await PlateOcr.crop(jpeg, h.box);
          final (_, isNew) = await PlateStore.register(id, h.plate, cam.label, photo: photo);
          recent.insert(0, LiveRead(h.plate, cam.label, DateTime.now(), isNew));
          if (recent.length > 20) recent.removeLast();
          if (isNew) {
            readsToday++;
            HapticFeedback.mediumImpact();
          }
        }
      }
      notifyListeners();
    } catch (_) {
      // Una falla puntual (cámara lenta, lector ocupado) no detiene el lector.
    } finally {
      _busy = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _background = true;
      _restart();
    } else if (state == AppLifecycleState.resumed && _background) {
      _background = false;
      _restart();
    }
  }
}
