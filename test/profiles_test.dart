import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/models/camera_group.dart';
import 'package:mis_camaras/models/device.dart';
import 'package:mis_camaras/models/network.dart';
import 'package:mis_camaras/models/profile.dart';
import 'package:mis_camaras/services/app_store.dart';

/// Pruebas de los clientes (perfiles), su PIN y el paso desde la app antigua.
void main() {
  group('Cliente', () {
    test('Iniciales para el avatar', () {
      expect(const ClientProfile(id: '1', name: 'Juan Pérez').initials, 'JP');
      expect(const ClientProfile(id: '1', name: 'ferretería').initials, 'FE');
      expect(const ClientProfile(id: '1', name: '  Casa   de   playa ').initials, 'CD');
      expect(const ClientProfile(id: '1', name: 'X').initials, 'X');
    });

    test('Se guarda y se lee igual', () {
      final p = ClientProfile(
        id: 'p1',
        name: 'Local Centro',
        address: 'Av. Siempre Viva 123',
        phone: '+56 9 1234 5678',
        contact: 'Ana',
        notes: 'NVR en la bodega',
        colorIndex: 3,
        createdAt: DateTime(2026, 11, 2, 10),
        lastOpenedAt: DateTime(2026, 12, 1, 9),
      );
      final back = ClientProfile.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
      expect(back.name, 'Local Centro');
      expect(back.address, 'Av. Siempre Viva 123');
      expect(back.phone, '+56 9 1234 5678');
      expect(back.contact, 'Ana');
      expect(back.notes, 'NVR en la bodega');
      expect(back.colorIndex, 3);
      expect(back.createdAt, DateTime(2026, 11, 2, 10));
      expect(back.lastOpenedAt, DateTime(2026, 12, 1, 9));
      expect(back.hasPin, isFalse);
    });

    test('El PIN se comprueba sin guardarse en claro', () {
      final p = const ClientProfile(id: 'p1', name: 'Casa').withPin('4821');
      expect(p.hasPin, isTrue);
      expect(p.checkPin('4821'), isTrue);
      expect(p.checkPin('4822'), isFalse);
      expect(p.checkPin(''), isFalse);
      expect(jsonEncode(p.toJson()).contains('4821'), isFalse);

      final back = ClientProfile.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
      expect(back.checkPin('4821'), isTrue);

      // Cada PIN lleva su propia sal: el mismo PIN no deja la misma huella.
      final q = const ClientProfile(id: 'p2', name: 'Otra').withPin('4821');
      expect(q.pinHash, isNot(p.pinHash));
    });

    test('Quitar el PIN', () {
      final p = const ClientProfile(id: 'p1', name: 'Casa', address: 'Calle 1').withPin('1234').withPin(null);
      expect(p.hasPin, isFalse);
      expect(p.checkPin('1234'), isFalse);
      expect(p.address, 'Calle 1');
    });
  });

  group('Equipos por cliente', () {
    test('El equipo y el grupo recuerdan su cliente', () {
      const d = Device(id: 'd1', name: 'NVR', brand: Brand.dahua, host: '192.168.1.108', profileId: 'p1');
      final dBack = Device.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);
      expect(dBack.profileId, 'p1');
      expect(d.copyWith(name: 'NVR bodega').profileId, 'p1');

      const g = CameraGroup(id: 'g1', name: 'Patio', profileId: 'p1');
      final gBack = CameraGroup.fromJson(jsonDecode(jsonEncode(g.toJson())) as Map<String, dynamic>);
      expect(gBack.profileId, 'p1');
    });

    test('Lo de antes pasa a un cliente "Mis cámaras"', () {
      const devices = [
        Device(id: 'd1', name: 'NVR', brand: Brand.dahua, host: '192.168.1.108'),
        Device(id: 'd2', name: 'Patio', brand: Brand.hikvision, host: '192.168.1.64'),
      ];
      const groups = [CameraGroup(id: 'g1', name: 'Exterior')];
      final m = assignOrphans(const [], devices, groups);
      expect(m.changed, isTrue);
      expect(m.profiles, hasLength(1));
      expect(m.profiles.first.name, 'Mis cámaras');
      final id = m.profiles.first.id;
      expect(m.devices.every((d) => d.profileId == id), isTrue);
      expect(m.groups.single.profileId, id);
    });

    test('Sin nada que mover no cambia nada', () {
      const p = ClientProfile(id: 'p1', name: 'Casa');
      const devices = [Device(id: 'd1', name: 'NVR', brand: Brand.dahua, host: '10.0.0.2', profileId: 'p1')];
      final m = assignOrphans(const [p], devices, const []);
      expect(m.changed, isFalse);
      expect(assignOrphans(const [], const [], const []).changed, isFalse);
    });

    test('Un equipo de un cliente borrado no se pierde', () {
      const p = ClientProfile(id: 'p1', name: 'Casa');
      const devices = [
        Device(id: 'd1', name: 'NVR', brand: Brand.dahua, host: '10.0.0.2', profileId: 'p1'),
        Device(id: 'd2', name: 'Suelta', brand: Brand.axis, host: '10.0.0.9', profileId: 'borrado'),
      ];
      final m = assignOrphans(const [p], devices, const []);
      expect(m.changed, isTrue);
      expect(m.profiles, hasLength(2));
      expect(m.devices.first.profileId, 'p1');
      expect(m.devices.last.profileId, isNot('borrado'));
      expect(m.devices.last.profileId, isNot('p1'));
    });

    test('Ordenar dentro de un cliente no desordena a los demás', () {
      // a* = cliente abierto, b* = otro cliente.
      final list = ['a1', 'b1', 'a2', 'b2', 'a3'];
      bool visible(String s) => s.startsWith('a');
      // Arrastrar a1 al final (índices de la lista visible: 0 → 3).
      reorderSubset(list, visible, 0, 3);
      expect(list, ['a2', 'b1', 'a3', 'b2', 'a1']);
      // Y de vuelta al principio (2 → 0).
      reorderSubset(list, visible, 2, 0);
      expect(list, ['a1', 'b1', 'a2', 'b2', 'a3']);
    });
  });

  group('Separar por IP', () {
    const casa = KnownNetwork(id: 'a', name: 'Casa', subnet: '192.168.1', ssid: 'MiCasa');
    const papa = KnownNetwork(id: 'b', name: 'Casa papá', subnet: '192.168.1', ssid: 'Papa5G');
    const local = KnownNetwork(id: 'c', name: 'Local', subnet: '192.168.0');

    test('Se separan por IP aunque todos quedaran marcados en el mismo WiFi', () {
      const devices = [
        Device(id: '1', name: 'NVR', brand: Brand.dahua, host: '192.168.1.108', network: 'a'),
        Device(id: '2', name: 'Cam', brand: Brand.hikvision, host: '192.168.0.64', network: 'a'),
        Device(id: '3', name: 'DVR', brand: Brand.dahua, host: '10.0.0.5', network: 'a'),
        Device(id: '4', name: 'Patio', brand: Brand.hikvision, host: '192.168.1.64', network: 'a'),
        Device(id: '5', name: 'Bodega', brand: Brand.hikvision, host: '192.168.10.2', network: 'a'),
        Device(id: '6', name: 'Caja', brand: Brand.hikvision, host: '192.168.2.9', network: 'a'),
      ];
      final b = bucketsByNetwork(devices, const [casa]);
      // Ordenados por IP (192.168.2 antes que 192.168.10).
      expect(b.map((x) => x.label), [
        'Red 10.0.0.x',
        'Red 192.168.0.x',
        'Casa (192.168.1.x)',
        'Red 192.168.2.x',
        'Red 192.168.10.x',
      ]);
      expect(b[2].devices.map((d) => d.id), ['1', '4']);
    });

    test('Dos casas con la misma IP y WiFi distintos no se mezclan', () {
      const devices = [
        Device(id: '1', name: 'NVR casa', brand: Brand.dahua, host: '192.168.1.108', network: 'a'),
        Device(id: '2', name: 'Patio', brand: Brand.hikvision, host: '192.168.1.64', network: 'a'),
        Device(id: '3', name: 'NVR papá', brand: Brand.dahua, host: '192.168.1.108', network: 'b'),
        Device(id: '4', name: 'Sin red', brand: Brand.axis, host: '192.168.1.70'),
      ];
      final b = bucketsByNetwork(devices, const [casa, papa]);
      expect(b.map((x) => x.label), ['Casa (192.168.1.x)', 'Casa papá (192.168.1.x)']);
      expect(b.first.devices.map((d) => d.id), ['1', '2', '4']);
    });

    test('Los que tienen nombre en vez de IP van aparte, al final', () {
      const devices = [
        Device(id: '1', name: 'Cam 1', brand: Brand.axis, host: '10.0.0.20'),
        Device(id: '2', name: 'DVR', brand: Brand.dahua, host: '192.168.0.50'),
        Device(id: '3', name: 'Remoto', brand: Brand.hikvision, host: 'micasa.ddns.net', network: Device.anyNetwork),
        Device(id: '4', name: 'Cam 2', brand: Brand.axis, host: '10.0.0.21'),
      ];
      final b = bucketsByNetwork(devices, const [local]);
      expect(b.map((x) => x.label), ['Red 10.0.0.x', 'Local (192.168.0.x)', 'micasa.ddns.net']);
      expect(b.first.devices.length, 2);
      expect(b.last.key, 'h:micasa.ddns.net');
    });

    test('Orden de IP como números', () {
      final hosts = ['192.168.1.108', 'nvr.local', '192.168.1.64', '10.0.0.2', '192.168.1.9']
        ..sort(compareHosts);
      expect(hosts, ['10.0.0.2', '192.168.1.9', '192.168.1.64', '192.168.1.108', 'nvr.local']);
    });

    test('Los grupos quedan con las cámaras de cada cliente', () {
      const g = CameraGroup(id: 'g1', name: 'Exterior', members: ['1#1', '2#1', '3#4'], profileId: 'p1');
      const empty = CameraGroup(id: 'g2', name: 'Vacío', profileId: 'p1');
      var n = 0;
      final out = splitGroups(const [g, empty], {'1': 'p1', '2': 'p1', '3': 'p2'}, () => 'nuevo${n++}');
      expect(out, hasLength(3));
      expect(out[0].id, 'g1');
      expect(out[0].profileId, 'p1');
      expect(out[0].members, ['1#1', '2#1']);
      expect(out[1].id, 'nuevo0');
      expect(out[1].profileId, 'p2');
      expect(out[1].members, ['3#4']);
      expect(out[2].id, 'g2');
    });
  });
}
