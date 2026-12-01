import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/camera_group.dart';
import '../models/device.dart';
import '../models/network.dart';
import '../models/profile.dart';
import '../theme.dart';

/// Guarda y entrega los equipos y las preferencias de la app.
/// - Los datos normales van en SharedPreferences.
/// - Las contraseñas van en el almacenamiento seguro del teléfono
///   (Keychain en iPhone, Keystore en Android).
class AppStore extends ChangeNotifier {
  static const _devicesKey = 'devices_v1';
  static const _columnsKey = 'grid_columns';
  static const _accentKey = 'accent_index';
  static const _labelsKey = 'show_labels';
  static const _gridHdKey = 'grid_hd';
  static const _autoUpdateKey = 'auto_update';
  static const _brandFilterKey = 'brand_filter';
  static const _groupByBrandKey = 'group_by_brand';
  static const _groupsKey = 'camera_groups_v1';
  static const _profilesKey = 'profiles_v1';
  static const _autoSplitKey = 'auto_split_by_ip_v2';
  static const _networksKey = 'networks_v1';
  static const _separateKey = 'separate_networks';

  final _secure = const FlutterSecureStorage();
  final List<Device> _devices = [];
  final List<CameraGroup> _groups = [];
  final List<ClientProfile> _profiles = [];

  /// Cliente abierto (null = en la pantalla de clientes).
  String? _activeProfileId;

  bool _inProfile(Device d) => _activeProfileId != null && d.profileId == _activeProfileId;

  /// Equipos del cliente abierto.
  List<Device> get _scoped => _devices.where(_inProfile).toList();
  final List<KnownNetwork> _networks = [];

  NetInfo? _net;
  KnownNetwork? _here;
  bool _separate = true;
  bool _showAll = false;
  bool _probed = false;
  Set<String> _reachable = {};
  SharedPreferences? _prefs;

  int _gridColumns = 2;
  int _accentIndex = 0;
  bool _showLabels = true;
  bool _gridHd = false;
  bool _autoUpdate = true;
  Brand? _brandFilter;
  bool _groupByBrand = false;

  /// Equipos del cliente abierto.
  List<Device> get devices => List.unmodifiable(_scoped);

  /// Columnas del mosaico: 1, 2, 3 o 4 (vistas de 1, 4, 9 o 16 cámaras).
  int get gridColumns => _gridColumns;

  Color get accent => accentOptions[_accentIndex];
  int get accentIndex => _accentIndex;

  /// Mostrar el nombre sobre cada cámara en el mosaico.
  bool get showLabels => _showLabels;

  /// Usar alta calidad también en el mosaico (gasta más datos y batería).
  bool get gridHd => _gridHd;

  /// Buscar actualizaciones al abrir la app.
  bool get autoUpdate => _autoUpdate;

  /// Marca elegida en "En vivo" (null = todas).
  Brand? get brandFilter => _brandFilter;

  /// Mostrar las cámaras separadas por marca (con un título por marca).
  bool get groupByBrand => _groupByBrand;

  /// Marcas que hay entre los equipos guardados, en orden fijo.
  List<Brand> get brands {
    final present = cameras.map((c) => c.device.brand).toSet();
    return Brand.values.where(present.contains).toList();
  }

  /// Cámaras de una marca, en el orden de los equipos.
  List<CameraRef> camerasOf(Brand brand) =>
      cameras.where((c) => c.device.brand == brand).toList();

  /// Cámaras como se ven en "En vivo": filtradas por marca y, si está
  /// activado, ordenadas por marca (Hikvision primero, luego Dahua).
  List<CameraRef> get visibleCameras {
    final filter = _brandFilter;
    if (filter != null && brands.contains(filter)) return camerasOf(filter);
    if (_groupByBrand) return [for (final b in brands) ...camerasOf(b)];
    return cameras;
  }

  /// Cámaras a mostrar en En vivo: las de la red actual, sin las ocultas y
  /// cada una una sola vez. Si una cámara se agregó sola y también está en un
  /// grabador, se muestra en el lugar de su canal, pero conectando directo a
  /// la cámara (más estable) y con el "● REC" del grabador, que es quien graba.
  /// Los canales del grabador sin cámara conectada no se muestran.
  List<CameraRef> get cameras => composeCameras(_scoped, isHere);

  /// Cómo mostrar una cámara elegida en un grupo: si también está en un NVR,
  /// se conecta directo y el "● REC" sale del NVR (igual que en En vivo).
  CameraRef present(CameraRef c) {
    final d = c.device;
    if (!d.isRecorder) {
      final dup = duplicateOf(d);
      if (dup != null && dup.device.isRecorder && dup.device.host != d.host) {
        return CameraRef(d, c.channel, alias: c.alias, recordedBy: CameraRef(dup.device, dup.channel));
      }
      return c;
    }
    for (final x in _scoped) {
      if (x.isRecorder || !isHere(x) || x.hiddenChannels.contains(1)) continue;
      final dup = duplicateOf(x);
      if (dup != null && dup.device.id == d.id && dup.channel == c.channel && x.host != d.host) {
        final nvrName = d.channelNames[c.channel]?.trim() ?? '';
        final own = x.channelNames[1]?.trim() ?? '';
        return CameraRef(x, 1,
            alias: own.isNotEmpty ? own : (nvrName.isNotEmpty ? nvrName : null), recordedBy: c);
      }
    }
    return c;
  }

  /// Canal de un NVR sin cámara conectada (según la lista del propio NVR).
  /// Solo se decide en grabadores cuyos canales de red empiezan en el 1; en
  /// DVR/XVR los primeros canales son analógicos y no aparecen en esa lista.
  bool isEmptyChannel(Device d, int channel) => isEmptyRecorderChannel(d, channel);

  /// Equipos cuya grabación se revisa (las cámaras que graba un NVR no:
  /// su "● REC" sale del NVR).
  List<Device> get monitoredDevices => [
        for (final d in activeDevices)
          if (duplicateOf(d) == null) d,
      ];

  // --- Redes ---------------------------------------------------------------------

  List<KnownNetwork> get networks => List.unmodifiable(_networks);

  /// Red a la que está conectado el teléfono (null = no se sabe todavía).
  NetInfo? get netInfo => _net;

  /// Red conocida en la que está el teléfono (null = otra red o datos móviles).
  KnownNetwork? get currentNetwork => _here;

  /// Mostrar solo los equipos de la red actual.
  bool get separateNetworks => _separate;

  /// Mostrar por ahora también los equipos de otras redes.
  bool get showAllNetworks => _showAll;

  /// true cuando ya se probó qué equipos responden en esta red.
  bool get probed => _probed;

  KnownNetwork? networkById(String? id) {
    for (final n in _networks) {
      if (n.id == id) return n;
    }
    return null;
  }

  /// ¿Este equipo es de la red actual? Los de otras redes quedan "en espera":
  /// no se muestran ni se conectan, para no confundir.
  bool isHere(Device d) {
    if (!_separate || _showAll || _net == null) return true;
    final n = d.network;
    if (n == Device.anyNetwork || !d.isLocalHost) return true;
    if (n == null) return !_probed || _reachable.contains(d.id);
    return _here != null && n == _here!.id;
  }

  /// Equipos de la red actual.
  List<Device> get activeDevices => _scoped.where(isHere).toList();

  /// Equipos de otras redes (en espera).
  List<Device> get standbyDevices => _scoped.where((d) => !isHere(d)).toList();

  /// Actualiza la red actual. Devuelve true si cambió.
  bool updateNetInfo(NetInfo info) {
    final before = '${_here?.id}|${_net?.wifi}|${_net?.subnet}';
    _net = info;
    var match = matchNetwork(_networks, info);
    if (match != null) {
      final completed = match.adopt(info);
      if (completed.ssid != match.ssid || completed.gateway != match.gateway || completed.name != match.name) {
        _networks[_networks.indexWhere((n) => n.id == match!.id)] = completed;
        match = completed;
        _persistNetworks();
      }
    }
    _here = match;
    final changed = before != '${_here?.id}|${info.wifi}|${info.subnet}';
    if (changed) {
      _probed = false;
      notifyListeners();
    }
    return changed;
  }

  /// La red actual como red conocida (la crea si es nueva).
  KnownNetwork? ensureCurrentNetwork() {
    final here = _here;
    if (here != null) return here;
    final info = _net;
    if (info == null || !info.hasNetwork) return null;
    final n = KnownNetwork(
      id: newId(),
      name: KnownNetwork.defaultName(info),
      subnet: info.subnet!,
      ssid: info.ssid,
      gateway: info.gateway,
    );
    _networks.add(n);
    _here = n;
    _persistNetworks();
    notifyListeners();
    return n;
  }

  /// Equipos que respondieron en esta red (los que todavía no tenían red).
  void setProbed(Set<String> reachable) {
    _probed = true;
    _reachable = reachable;
    notifyListeners();
  }

  Future<void> assignNetwork(Iterable<String> deviceIds, String? networkId) async {
    final ids = deviceIds.toSet();
    for (var i = 0; i < _devices.length; i++) {
      if (!ids.contains(_devices[i].id)) continue;
      _devices[i] = networkId == null
          ? _devices[i].copyWith(clearNetwork: true)
          : _devices[i].copyWith(network: networkId);
    }
    notifyListeners();
    await _persistDevices();
  }

  Future<void> renameNetwork(String id, String name) async {
    final i = _networks.indexWhere((n) => n.id == id);
    if (i < 0 || name.trim().isEmpty) return;
    _networks[i] = _networks[i].copyWith(name: name.trim());
    if (_here?.id == id) _here = _networks[i];
    notifyListeners();
    await _persistNetworks();
  }

  /// Olvida una red: sus equipos vuelven a "sin red" hasta que respondan en alguna.
  Future<void> forgetNetwork(String id) async {
    _networks.removeWhere((n) => n.id == id);
    if (_here?.id == id) _here = null;
    for (var i = 0; i < _devices.length; i++) {
      if (_devices[i].network == id) _devices[i] = _devices[i].copyWith(clearNetwork: true);
    }
    _probed = false;
    notifyListeners();
    await _persistNetworks();
    await _persistDevices();
  }

  void setShowAllNetworks(bool value) {
    _showAll = value;
    notifyListeners();
  }

  Future<void> setSeparateNetworks(bool value) async {
    _separate = value;
    notifyListeners();
    await (await _p()).setBool(_separateKey, value);
  }

  // --- Cámaras repetidas ------------------------------------------------------------

  /// Si [d] es una cámara que ya se ve dentro de un grabador (o el mismo
  /// equipo agregado dos veces), devuelve dónde se ve.
  ({Device device, int channel})? duplicateOf(Device d) => findDuplicate(_scoped, d);

  /// Grabador de la red actual que ya muestra la cámara con esa IP.
  Device? recorderShowing(String ip) {
    for (final r in _scoped) {
      if (r.isRecorder && isHere(r) && r.channelHosts.values.contains(ip)) return r;
    }
    return null;
  }

  /// Cámaras repetidas (ocultas en En vivo).
  List<Device> get duplicates => _scoped.where((d) => duplicateOf(d) != null).toList();

  /// Borra las cámaras repetidas. Si tenían un nombre propio y el canal del
  /// grabador no, el nombre pasa al grabador.
  Future<int> removeDuplicates() async {
    final dups = duplicates;
    for (final d in dups) {
      final where = duplicateOf(d);
      if (where != null && where.device.isRecorder) {
        final r = deviceById(where.device.id)!;
        final current = r.channelNames[where.channel]?.trim() ?? '';
        if (current.isEmpty && d.name.trim().isNotEmpty) {
          await saveDevice(r.copyWith(channelNames: {...r.channelNames, where.channel: d.name.trim()}));
        }
      }
      await deleteDevice(d.id);
    }
    return dups.length;
  }

  Future<void> setKeepDuplicate(Device d, bool keep) async {
    final current = deviceById(d.id);
    if (current != null) await saveDevice(current.copyWith(keepDuplicate: keep));
  }

  /// Todas las cámaras de todos los equipos, incluidas las ocultas del mosaico.
  List<CameraRef> get allCameras => [
        for (final d in _scoped)
          for (var ch = 1; ch <= d.channels; ch++) CameraRef(d, ch),
      ];

  // --- Grupos ----------------------------------------------------------------

  /// Grupos armados por la persona, en su orden.
  List<CameraGroup> get groups =>
      List.unmodifiable(_groups.where((g) => _activeProfileId != null && g.profileId == _activeProfileId));

  /// Cámaras de un grupo (las que todavía existen), en el orden del grupo.
  List<CameraRef> camerasOfGroup(CameraGroup group) => group.resolve(_scoped);

  CameraGroup? groupById(String id) {
    for (final g in _groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  /// Crea un grupo nuevo o actualiza uno existente (mismo id).
  Future<void> saveGroup(CameraGroup group) async {
    final index = _groups.indexWhere((g) => g.id == group.id);
    if (index >= 0) {
      _groups[index] = group.profileId == null ? group.copyWith(profileId: _groups[index].profileId) : group;
    } else {
      _groups.add(group.profileId == null ? group.copyWith(profileId: _activeProfileId) : group);
    }
    notifyListeners();
    await _persistGroups();
  }

  Future<void> deleteGroup(String id) async {
    _groups.removeWhere((g) => g.id == id);
    notifyListeners();
    await _persistGroups();
  }

  Future<void> moveGroup(int oldIndex, int newIndex) async {
    reorderSubset(_groups, (g) => _activeProfileId != null && g.profileId == _activeProfileId, oldIndex, newIndex);
    notifyListeners();
    await _persistGroups();
  }

  /// Agrega o saca una cámara de un grupo.
  Future<void> setInGroup(String groupId, CameraRef camera, bool inGroup) async {
    final group = groupById(groupId);
    if (group == null) return;
    final key = CameraGroup.keyOfCamera(camera);
    final members = [...group.members]..remove(key);
    if (inGroup) members.add(key);
    await saveGroup(group.copyWith(members: members));
  }

  Device? deviceById(String id) {
    for (final d in _devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  Future<void> load() async {
    final prefs = _prefs = await SharedPreferences.getInstance();
    _gridColumns = (prefs.getInt(_columnsKey) ?? 2).clamp(1, 4);
    _accentIndex = (prefs.getInt(_accentKey) ?? 0).clamp(0, accentOptions.length - 1);
    _showLabels = prefs.getBool(_labelsKey) ?? true;
    _gridHd = prefs.getBool(_gridHdKey) ?? false;
    _autoUpdate = prefs.getBool(_autoUpdateKey) ?? true;
    _groupByBrand = prefs.getBool(_groupByBrandKey) ?? false;
    _separate = prefs.getBool(_separateKey) ?? true;
    final rawNetworks = prefs.getString(_networksKey);
    if (rawNetworks != null) {
      try {
        for (final item in jsonDecode(rawNetworks) as List<dynamic>) {
          _networks.add(KnownNetwork.fromJson(item as Map<String, dynamic>));
        }
      } catch (e) {
        debugPrint('No se pudieron leer las redes guardadas: $e');
      }
    }
    final filter = prefs.getString(_brandFilterKey);
    _brandFilter = null;
    for (final b in Brand.values) {
      if (b.name == filter) _brandFilter = b;
    }

    final rawGroups = prefs.getString(_groupsKey);
    if (rawGroups != null) {
      try {
        for (final item in jsonDecode(rawGroups) as List<dynamic>) {
          _groups.add(CameraGroup.fromJson(item as Map<String, dynamic>));
        }
      } catch (e) {
        debugPrint('No se pudieron leer los grupos guardados: $e');
      }
    }

    final raw = prefs.getString(_devicesKey);
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        for (final item in list) {
          final device = Device.fromJson(item as Map<String, dynamic>);
          final password = await _readPassword(device.id);
          _devices.add(device.copyWith(password: password));
        }
      } catch (e) {
        debugPrint('No se pudieron leer los equipos guardados: $e');
      }
    }

    final rawProfiles = prefs.getString(_profilesKey);
    if (rawProfiles != null) {
      try {
        for (final item in jsonDecode(rawProfiles) as List<dynamic>) {
          _profiles.add(ClientProfile.fromJson(item as Map<String, dynamic>));
        }
      } catch (e) {
        debugPrint('No se pudieron leer los clientes guardados: $e');
      }
    }
    // Lo que había antes de los clientes (o quedó sin cliente) pasa a uno.
    final m = assignOrphans(_profiles, _devices, _groups);
    if (m.changed) {
      _profiles
        ..clear()
        ..addAll(m.profiles);
      _devices
        ..clear()
        ..addAll(m.devices);
      _groups
        ..clear()
        ..addAll(m.groups);
      await _persistProfiles();
      await _persistDevices();
      await _persistGroups();
    }
    // Una sola vez: lo que quedó junto en "Mis cámaras" se separa por IP.
    if (prefs.getBool(_autoSplitKey) != true) {
      await prefs.setBool(_autoSplitKey, true);
      for (final p in [..._profiles]) {
        if (p.name == 'Mis cámaras') await splitProfileByNetwork(p.id, renameFirst: true);
      }
    }
    notifyListeners();
  }

  // --- Equipos --------------------------------------------------------------

  /// Agrega un equipo nuevo o actualiza uno existente (mismo id).
  Future<void> saveDevice(Device device) async {
    final index = _devices.indexWhere((d) => d.id == device.id);
    if (index >= 0) {
      _devices[index] = device.profileId == null ? device.copyWith(profileId: _devices[index].profileId) : device;
    } else {
      _devices.add(device.profileId == null ? device.copyWith(profileId: _activeProfileId) : device);
    }
    notifyListeners();
    await _secure.write(key: _passKey(device.id), value: device.password);
    await _persistDevices();
  }

  Future<void> deleteDevice(String id) async {
    _devices.removeWhere((d) => d.id == id);
    // Sus cámaras también salen de los grupos.
    var groupsChanged = false;
    for (var i = 0; i < _groups.length; i++) {
      final cleaned = _groups[i].withoutDevice(id);
      if (cleaned.members.length != _groups[i].members.length) {
        _groups[i] = cleaned;
        groupsChanged = true;
      }
    }
    notifyListeners();
    await _secure.delete(key: _passKey(id));
    await _persistDevices();
    if (groupsChanged) await _persistGroups();
  }

  /// Cambia el orden de los equipos (arrastrar en la lista de Equipos).
  Future<void> moveDevice(int oldIndex, int newIndex) async {
    reorderSubset(_devices, _inProfile, oldIndex, newIndex);
    notifyListeners();
    await _persistDevices();
  }

  // --- Clientes (perfiles) -----------------------------------------------------

  /// Clientes, del abierto más recientemente al más antiguo.
  List<ClientProfile> get profiles {
    final list = [..._profiles];
    list.sort((a, b) {
      final x = a.lastOpenedAt ?? a.createdAt ?? DateTime(2000);
      final y = b.lastOpenedAt ?? b.createdAt ?? DateTime(2000);
      return y.compareTo(x);
    });
    return list;
  }

  ClientProfile? get activeProfile => profileById(_activeProfileId);

  ClientProfile? profileById(String? id) {
    for (final p in _profiles) {
      if (p.id == id) return p;
    }
    return null;
  }

  List<Device> devicesOf(String profileId) => _devices.where((d) => d.profileId == profileId).toList();

  int cameraCountOf(String profileId) =>
      devicesOf(profileId).fold(0, (sum, d) => sum + d.channels - d.hiddenChannels.length);

  /// Abre un cliente: desde ahora la app muestra solo sus equipos.
  Future<void> openProfile(String id) async {
    final i = _profiles.indexWhere((p) => p.id == id);
    if (i < 0) return;
    _profiles[i] = _profiles[i].copyWith(lastOpenedAt: DateTime.now());
    _activeProfileId = id;
    _showAll = false;
    _probed = false;
    notifyListeners();
    await _persistProfiles();
  }

  void closeProfile() {
    _activeProfileId = null;
    notifyListeners();
  }

  Future<void> saveProfile(ClientProfile profile) async {
    final i = _profiles.indexWhere((p) => p.id == profile.id);
    if (i >= 0) {
      _profiles[i] = profile;
    } else {
      _profiles.add(profile);
    }
    notifyListeners();
    await _persistProfiles();
  }

  /// Borra el cliente con todos sus equipos y grupos (las cámaras no se tocan).
  Future<void> deleteProfile(String id) async {
    for (final d in devicesOf(id)) {
      await _secure.delete(key: _passKey(d.id));
    }
    _devices.removeWhere((d) => d.profileId == id);
    _groups.removeWhere((g) => g.profileId == id);
    _profiles.removeWhere((p) => p.id == id);
    if (_activeProfileId == id) _activeProfileId = null;
    notifyListeners();
    await _persistDevices();
    await _persistGroups();
    await _persistProfiles();
  }

  /// Equipos de un cliente separados por IP.
  List<NetworkBucket> networkBucketsOf(String profileId) => bucketsByNetwork(devicesOf(profileId), _networks);

  String _uniqueProfileName(String base) {
    final names = {for (final p in _profiles) p.name.trim().toLowerCase()};
    if (!names.contains(base.toLowerCase())) return base;
    for (var i = 2;; i++) {
      final n = '$base $i';
      if (!names.contains(n.toLowerCase())) return n;
    }
  }

  /// Separa un cliente en uno por cada IP (192.168.1.x, 192.168.0.x...). La
  /// primera se queda en el cliente original; las demás pasan a clientes nuevos
  /// con el nombre de su IP. Devuelve cuántos clientes nuevos se crearon.
  Future<int> splitProfileByNetwork(String profileId, {bool renameFirst = false}) async {
    final source = profileById(profileId);
    if (source == null) return 0;
    final buckets = networkBucketsOf(profileId);
    if (buckets.length < 2) return 0;

    final targetOf = <String, String>{};
    final now = DateTime.now();
    var created = 0;
    for (var i = 0; i < buckets.length; i++) {
      final b = buckets[i];
      String target;
      if (i == 0) {
        target = profileId;
        final pi = _profiles.indexWhere((p) => p.id == profileId);
        _profiles[pi] = _profiles[pi].copyWith(
          name: renameFirst ? _uniqueProfileName(b.label) : null,
          lastOpenedAt: now,
        );
      } else {
        target = 'p${now.microsecondsSinceEpoch}_$i';
        _profiles.add(ClientProfile(
          id: target,
          name: _uniqueProfileName(b.label),
          notes: 'Separado de "${source.name}" por IP.',
          colorIndex: (_profiles.length) % 8,
          // Así la lista de clientes queda en el orden de las IP.
          createdAt: now.subtract(Duration(seconds: i)),
        ));
        created++;
      }
      for (final d in b.devices) {
        targetOf[d.id] = target;
      }
    }
    for (var i = 0; i < _devices.length; i++) {
      final t = targetOf[_devices[i].id];
      if (t != null) _devices[i] = _devices[i].copyWith(profileId: t);
    }
    // Dentro de cada cliente, los equipos quedan ordenados por IP.
    for (final t in targetOf.values.toSet()) {
      final pos = [for (var i = 0; i < _devices.length; i++) if (_devices[i].profileId == t) i];
      final items = [for (final i in pos) _devices[i]]..sort((x, y) => compareHosts(x.host, y.host));
      for (var k = 0; k < pos.length; k++) {
        _devices[pos[k]] = items[k];
      }
    }
    var seq = 0;
    final mine = _groups.where((g) => g.profileId == profileId).toList();
    final others = _groups.where((g) => g.profileId != profileId).toList();
    _groups
      ..clear()
      ..addAll(others)
      ..addAll(splitGroups(mine, targetOf, () => '${newId()}g${seq++}'));
    notifyListeners();
    await _persistProfiles();
    await _persistDevices();
    await _persistGroups();
    return created;
  }

  /// Pasa equipos a otro cliente (y los saca de los grupos del cliente actual).
  Future<void> moveDevicesToProfile(Set<String> deviceIds, String targetId) async {
    if (profileById(targetId) == null || deviceIds.isEmpty) return;
    final from = <String>{};
    for (var i = 0; i < _devices.length; i++) {
      if (!deviceIds.contains(_devices[i].id)) continue;
      if (_devices[i].profileId != null) from.add(_devices[i].profileId!);
      _devices[i] = _devices[i].copyWith(profileId: targetId);
    }
    for (var i = 0; i < _groups.length; i++) {
      if (!from.contains(_groups[i].profileId) || _groups[i].profileId == targetId) continue;
      var g = _groups[i];
      for (final id in deviceIds) {
        g = g.withoutDevice(id);
      }
      _groups[i] = g;
    }
    notifyListeners();
    await _persistDevices();
    await _persistGroups();
  }

  Future<void> _persistProfiles() async {
    final data = jsonEncode(_profiles.map((p) => p.toJson()).toList());
    await (await _p()).setString(_profilesKey, data);
  }

  /// Marca o desmarca un canal como "no es PTZ".
  Future<void> setNoPtz(String deviceId, int channel, bool noPtz) async {
    final d = deviceById(deviceId);
    if (d == null) return;
    final set = {...d.noPtzChannels};
    noPtz ? set.add(channel) : set.remove(channel);
    await saveDevice(d.copyWith(noPtzChannels: set));
  }

  // --- Respaldo de red (para deshacer un cambio de IP) ------------------------

  /// Guarda la configuración de red anterior de un equipo.
  Future<void> saveNetworkBackup(String deviceId, Map<String, dynamic> data) async {
    await (await _p()).setString('netbackup_$deviceId', jsonEncode(data));
  }

  Map<String, dynamic>? networkBackup(String deviceId) {
    final raw = _prefs?.getString('netbackup_$deviceId');
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // --- Preferencias ----------------------------------------------------------

  Future<void> setGridColumns(int value) async {
    _gridColumns = value.clamp(1, 4);
    notifyListeners();
    await (await _p()).setInt(_columnsKey, _gridColumns);
  }

  Future<void> setAccentIndex(int value) async {
    _accentIndex = value.clamp(0, accentOptions.length - 1);
    notifyListeners();
    await (await _p()).setInt(_accentKey, _accentIndex);
  }

  Future<void> setShowLabels(bool value) async {
    _showLabels = value;
    notifyListeners();
    await (await _p()).setBool(_labelsKey, value);
  }

  Future<void> setGridHd(bool value) async {
    _gridHd = value;
    notifyListeners();
    await (await _p()).setBool(_gridHdKey, value);
  }

  Future<void> setBrandFilter(Brand? brand) async {
    _brandFilter = brand;
    notifyListeners();
    final p = await _p();
    brand == null ? await p.remove(_brandFilterKey) : await p.setString(_brandFilterKey, brand.name);
  }

  Future<void> setGroupByBrand(bool value) async {
    _groupByBrand = value;
    notifyListeners();
    await (await _p()).setBool(_groupByBrandKey, value);
  }

  Future<void> setAutoUpdate(bool value) async {
    _autoUpdate = value;
    notifyListeners();
    await (await _p()).setBool(_autoUpdateKey, value);
  }

  static String newId() => DateTime.now().microsecondsSinceEpoch.toString();

  // --- Interno ---------------------------------------------------------------

  Future<SharedPreferences> _p() async => _prefs ??= await SharedPreferences.getInstance();

  Future<void> _persistDevices() async {
    final data = jsonEncode(_devices.map((d) => d.toJson()).toList());
    await (await _p()).setString(_devicesKey, data);
  }

  Future<void> _persistNetworks() async {
    final data = jsonEncode(_networks.map((n) => n.toJson()).toList());
    await (await _p()).setString(_networksKey, data);
  }

  Future<void> _persistGroups() async {
    final data = jsonEncode(_groups.map((g) => g.toJson()).toList());
    await (await _p()).setString(_groupsKey, data);
  }

  Future<String> _readPassword(String id) async {
    try {
      return await _secure.read(key: _passKey(id)) ?? '';
    } catch (e) {
      debugPrint('No se pudo leer la contraseña guardada: $e');
      return '';
    }
  }

  String _passKey(String id) => 'pass_$id';
}

/// Si [d] es una cámara que ya se ve dentro de un grabador de [devices]
/// (o el mismo equipo agregado dos veces), devuelve dónde se ve.
({Device device, int channel})? findDuplicate(List<Device> devices, Device d) {
  if (d.keepDuplicate || d.isRecorder) return null;
  bool sameNetwork(Device a, Device b) => a.network == null || b.network == null || a.network == b.network;
  final index = devices.indexWhere((x) => x.id == d.id);
  for (var i = 0; i < devices.length; i++) {
    final r = devices[i];
    if (r.id == d.id || !sameNetwork(r, d)) continue;
    if (r.isRecorder) {
      if (r.host == d.host) return (device: r, channel: 1);
      for (final e in r.channelHosts.entries) {
        if (e.value == d.host && e.key <= r.channels) return (device: r, channel: e.key);
      }
    } else if (r.host == d.host && r.httpPort == d.httpPort && i < index) {
      return (device: r, channel: 1);
    }
  }
  return null;
}

/// Canal de un NVR sin cámara conectada (según la lista del propio NVR).
/// Solo se decide en grabadores cuyos canales de red empiezan en el 1; en
/// DVR/XVR los primeros canales son analógicos y no aparecen en esa lista.
bool isEmptyRecorderChannel(Device d, int channel) {
  if (!d.isRecorder || d.channelHosts.isEmpty || !d.channelHosts.containsKey(1)) return false;
  return !d.channelHosts.containsKey(channel);
}

/// Arma la lista de En vivo: cada cámara una sola vez. Si una cámara se
/// agregó sola y también está en un grabador, va en el lugar de su canal,
/// conectando directo a la cámara y con el "● REC" del grabador.
List<CameraRef> composeCameras(List<Device> devices, bool Function(Device) isHere) {
  final covered = <String, Device>{};
  for (final d in devices) {
    final dup = isHere(d) ? findDuplicate(devices, d) : null;
    if (dup != null && dup.device.isRecorder && dup.device.host != d.host && isHere(dup.device)) {
      covered['${dup.device.id}#${dup.channel}'] = d;
    }
  }
  final result = <CameraRef>[];
  for (final d in devices) {
    if (!isHere(d)) continue;
    final dup = findDuplicate(devices, d);
    if (dup != null && (!dup.device.isRecorder || isHere(dup.device))) continue;
    for (var ch = 1; ch <= d.channels; ch++) {
      if (d.hiddenChannels.contains(ch)) continue;
      final direct = covered['${d.id}#$ch'];
      if (direct != null) {
        if (direct.hiddenChannels.contains(1)) continue;
        final own = direct.channelNames[1]?.trim() ?? '';
        final nvrName = d.channelNames[ch]?.trim() ?? '';
        result.add(CameraRef(
          direct,
          1,
          alias: own.isNotEmpty ? own : (nvrName.isNotEmpty ? nvrName : null),
          recordedBy: CameraRef(d, ch),
        ));
        continue;
      }
      if (isEmptyRecorderChannel(d, ch)) continue;
      result.add(CameraRef(d, ch));
    }
  }
  return result;
}



/// Asigna los equipos y grupos sin cliente (o con un cliente que ya no existe)
/// a un cliente "Mis cámaras", creándolo si hace falta. Así nada se pierde al
/// pasar de la app antigua a los clientes.
({List<ClientProfile> profiles, List<Device> devices, List<CameraGroup> groups, bool changed}) assignOrphans(
    List<ClientProfile> profiles, List<Device> devices, List<CameraGroup> groups) {
  final ids = {for (final p in profiles) p.id};
  final orphanDevices = devices.where((d) => d.profileId == null || !ids.contains(d.profileId)).length;
  final orphanGroups = groups.where((g) => g.profileId == null || !ids.contains(g.profileId)).length;
  if (orphanDevices == 0 && orphanGroups == 0) {
    return (profiles: profiles, devices: devices, groups: groups, changed: false);
  }
  final outProfiles = [...profiles];
  var target = outProfiles.where((p) => p.name == 'Mis cámaras').firstOrNull;
  if (target == null) {
    target = ClientProfile(
      id: 'p${DateTime.now().microsecondsSinceEpoch}',
      name: 'Mis cámaras',
      notes: 'Equipos que tenías antes de los clientes.',
      colorIndex: 0,
      createdAt: DateTime.now(),
    );
    outProfiles.add(target);
  }
  final id = target.id;
  return (
    profiles: outProfiles,
    devices: [for (final d in devices) d.profileId == null || !ids.contains(d.profileId) ? d.copyWith(profileId: id) : d],
    groups: [for (final g in groups) g.profileId == null || !ids.contains(g.profileId) ? g.copyWith(profileId: id) : g],
    changed: true,
  );
}

/// Mueve un elemento dentro de los visibles (los del cliente abierto) sin
/// desordenar los de los demás clientes.
void reorderSubset<T>(List<T> list, bool Function(T) visible, int oldIndex, int newIndex) {
  if (newIndex > oldIndex) newIndex -= 1;
  final positions = [for (var i = 0; i < list.length; i++) if (visible(list[i])) i];
  if (oldIndex < 0 || oldIndex >= positions.length) return;
  final items = [for (final i in positions) list[i]];
  final moved = items.removeAt(oldIndex);
  items.insert(newIndex.clamp(0, items.length), moved);
  for (var k = 0; k < positions.length; k++) {
    list[positions[k]] = items[k];
  }
}

/// Equipos que están en una misma red.
class NetworkBucket {
  NetworkBucket(this.key, this.label);

  /// 's:192.168.1' (o 's:192.168.1|n:idDeRed') o 'h:nombre'.
  final String key;
  final String label;
  final devices = <Device>[];
}

/// "192.168.1" para "192.168.1.64"; null si no es una IP.
String? subnetOfHost(String host) {
  final m = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(host.trim());
  return m == null ? null : '${m[1]}.${m[2]}.${m[3]}';
}

/// Agrupa los equipos por IP: los que comparten los tres primeros números
/// (192.168.1.x) van juntos. Solo si en una misma IP hay equipos de dos WiFi
/// distintos con esos números (dos casas con 192.168.1.x) se separan. Los que
/// tienen nombre en vez de IP van cada uno con su nombre. Ordenados por IP.
List<NetworkBucket> bucketsByNetwork(List<Device> devices, List<KnownNetwork> networks) {
  final bySub = <String, List<Device>>{};
  final byHost = <String, List<Device>>{};
  for (final d in devices) {
    final sub = subnetOfHost(d.host);
    if (sub != null) {
      bySub.putIfAbsent(sub, () => []).add(d);
    } else {
      byHost.putIfAbsent(d.host.trim().toLowerCase(), () => []).add(d);
    }
  }
  final out = <NetworkBucket>[];
  final subs = bySub.keys.toList()..sort(compareSubnets);
  for (final sub in subs) {
    final list = bySub[sub]!;
    final legit = {for (final n in networks) if (n.subnet == sub) n.id: n};
    final parts = <String, List<Device>>{};
    for (final d in list) {
      final id = d.network;
      if (id != null && legit.containsKey(id)) parts.putIfAbsent(id, () => []).add(d);
    }
    if (parts.length <= 1) {
      final net = parts.isNotEmpty ? legit[parts.keys.first] : (legit.length == 1 ? legit.values.first : null);
      out.add(NetworkBucket('s:$sub', subnetLabel(sub, net))..devices.addAll(list));
    } else {
      final ids = parts.keys.toList()..sort((a, b) => parts[b]!.length.compareTo(parts[a]!.length));
      final buckets = {for (final id in ids) id: NetworkBucket('s:$sub|n:$id', subnetLabel(sub, legit[id]))};
      for (final d in list) {
        (buckets[d.network] ?? buckets[ids.first]!).devices.add(d);
      }
      out.addAll([for (final id in ids) buckets[id]!]);
    }
  }
  final hosts = byHost.keys.toList()..sort();
  for (final h in hosts) {
    out.add(NetworkBucket('h:$h', h.isEmpty ? 'Sin dirección' : h)..devices.addAll(byHost[h]!));
  }
  return out;
}

/// "Red 192.168.1.x", o "Casa (192.168.1.x)" si esa red tiene nombre propio.
String subnetLabel(String sub, KnownNetwork? net) {
  final plain = 'Red $sub.x';
  final name = net?.name.trim() ?? '';
  if (name.isEmpty || name == plain) return plain;
  return '$name ($sub.x)';
}

List<int> _octets(String s) => s.split('.').map((e) => int.tryParse(e) ?? 0).toList();

/// Ordena "10.0.0" antes que "192.168.0" y "192.168.2" antes que "192.168.10".
int compareSubnets(String a, String b) {
  final x = _octets(a);
  final y = _octets(b);
  for (var i = 0; i < x.length && i < y.length; i++) {
    final c = x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  return x.length.compareTo(y.length);
}

/// Ordena equipos por IP (los que tienen nombre en vez de IP, al final).
int compareHosts(String a, String b) {
  final ia = subnetOfHost(a) != null;
  final ib = subnetOfHost(b) != null;
  if (ia != ib) return ia ? -1 : 1;
  if (!ia) return a.toLowerCase().compareTo(b.toLowerCase());
  return compareSubnets(a.trim(), b.trim());
}

/// Reparte los grupos según a qué cliente quedó cada equipo: un grupo con
/// cámaras en dos clientes queda como un grupo en cada uno.
List<CameraGroup> splitGroups(List<CameraGroup> groups, Map<String, String> targetOf, String Function() newId) {
  final out = <CameraGroup>[];
  for (final g in groups) {
    final byTarget = <String, List<String>>{};
    for (final m in g.members) {
      final cut = m.lastIndexOf('#');
      final deviceId = cut < 0 ? m : m.substring(0, cut);
      final t = targetOf[deviceId] ?? g.profileId ?? '';
      byTarget.putIfAbsent(t, () => []).add(m);
    }
    if (byTarget.isEmpty) {
      out.add(g);
      continue;
    }
    var first = true;
    byTarget.forEach((target, members) {
      out.add(CameraGroup(
        id: first ? g.id : newId(),
        name: g.name,
        colorIndex: g.colorIndex,
        members: members,
        profileId: target.isEmpty ? g.profileId : target,
      ));
      first = false;
    });
  }
  return out;
}
