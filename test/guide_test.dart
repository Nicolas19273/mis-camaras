import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/guide/guide_content.dart';
import 'package:mis_camaras/services/cloud_access.dart';

/// Guía de configuración: nube de Hikvision/Dahua, números de serie y contenido.
void main() {
  group('Hik-Connect (EZVIZ)', () {
    const online = '<?xml version="1.0" encoding="UTF-8"?>'
        '<EZVIZ version="2.0" xmlns="http://www.hikvision.com/ver20/XMLSchema">'
        '<enabled>true</enabled><registerStatus>true</registerStatus><redirect>true</redirect>'
        '<serverAddress><addressingFormatType>hostname</addressingFormatType><hostName>dev.hik-connect.com</hostName></serverAddress>'
        '<verificationCode>K7PX42MQ</verificationCode></EZVIZ>';

    test('Lee activado, en línea y el código', () {
      final s = parseEzviz(online);
      expect(s.enabled, isTrue);
      expect(s.online, isTrue);
      expect(s.verificationCode, 'K7PX42MQ');
    });

    test('Desactivado, sin estado y con código oculto', () {
      final s = parseEzviz('<EZVIZ><enabled>false</enabled><verificationCode>******</verificationCode></EZVIZ>');
      expect(s.enabled, isFalse);
      expect(s.online, isNull);
      expect(s.verificationCode, isNull);
    });

    test('Activar: cambia enabled y pone el código nuevo', () {
      final xml = ezvizEnableXml(online.replaceFirst('<enabled>true</enabled>', '<enabled>false</enabled>'), code: 'NUEVO123');
      expect(xml, contains('<enabled>true</enabled>'));
      expect(xml, contains('<verificationCode>NUEVO123</verificationCode>'));
      expect(xml, isNot(contains('K7PX42MQ')));
      expect(xml, contains('dev.hik-connect.com'));
    });

    test('Activar: agrega el código si no venía', () {
      final xml = ezvizEnableXml('<EZVIZ version="2.0"><enabled>false</enabled><redirect>true</redirect></EZVIZ>', code: 'AB12CD34');
      expect(xml, contains('<enabled>true</enabled><verificationCode>AB12CD34</verificationCode>'));
      expect(ezvizEnableXml('', code: 'AB12CD34'), ezvizMinimalXml(code: 'AB12CD34'));
    });
  });

  test('Dahua: P2P activado o no', () {
    expect(parseDahuaP2pEnabled('table.T2UServer.Enable=true\r\ntable.T2UServer.Port=8800\r\n'), isTrue);
    expect(parseDahuaP2pEnabled('table.T2UServer.Enable=false\r\n'), isFalse);
    expect(parseDahuaP2pEnabled('Error\r\nBad Request!'), isNull);
  });

  test('Número de serie de 9 caracteres para Hik-Connect', () {
    expect(hikCloudSerial('DS-7608NI-K2/8P0820201010CCRRF12345678WCVU'), 'F12345678');
    expect(hikCloudSerial('DS-2CD2142FWD-I20170518AAWR747223001'), '747223001');
    expect(hikCloudSerial('f12345678'), 'F12345678');
    expect(hikCloudSerial('XYZ'), isNull);
    expect(hikCloudSerial(null), isNull);
  });

  group('Código de verificación', () {
    test('Reglas', () {
      expect(checkVerificationCode('ABC12345'), isNull);
      expect(checkVerificationCode('abc12345xyz9'), isNull);
      expect(checkVerificationCode('AB12'), isNotNull);
      expect(checkVerificationCode('ABCDEFGH'), isNotNull);
      expect(checkVerificationCode('12345678'), isNotNull);
      expect(checkVerificationCode('ABC 1234'), isNotNull);
      expect(checkVerificationCode('ABCD1234567890'), isNotNull);
    });

    test('Los generados siempre sirven y se dictan fácil', () {
      final r = Random(42);
      for (var i = 0; i < 200; i++) {
        final c = generateVerificationCode(r);
        expect(checkVerificationCode(c), isNull, reason: c);
        expect(c.length, 8);
        expect(RegExp('[O0I1]').hasMatch(c), isFalse, reason: c);
      }
    });
  });

  group('Contenido de las guías', () {
    final all = [hikvisionGuide, dahuaGuide, ...otherGuides];

    test('Cada guía termina en el paso final y tiene ids distintos', () {
      expect(all.map((g) => g.id).toSet().length, all.length);
      for (final g in all) {
        expect(g.steps.length, greaterThanOrEqualTo(6), reason: g.id);
        expect(g.steps.last.art, GuideArt.finish, reason: g.id);
      }
    });

    test('Hikvision y Dahua traen los pasos automáticos de nube y app', () {
      for (final g in [hikvisionGuide, dahuaGuide]) {
        final actions = g.steps.map((s) => s.action).toSet();
        expect(actions, containsAll([GuideAction.pickDevice, GuideAction.network, GuideAction.clock, GuideAction.cloud, GuideAction.addToApp]));
      }
    });

    test('Las negritas están bien cerradas', () {
      for (final g in all) {
        for (final s in g.steps) {
          for (final t in [...s.instructions, ...s.tips, if (s.warning != null) s.warning!]) {
            expect('**'.allMatches(t).length.isEven, isTrue, reason: '${g.id}: $t');
          }
        }
      }
    });
  });
}
