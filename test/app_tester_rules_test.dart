import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/services/app_tester_rules.dart';

const _hikNet = '''<?xml version="1.0" encoding="UTF-8"?>
<IPAddress version="2.0" xmlns="http://www.hikvision.com/ver20/XMLSchema">
<ipVersion>dual</ipVersion>
<addressingType>static</addressingType>
<ipAddress>192.168.1.65</ipAddress>
<subnetMask>255.255.255.0</subnetMask>
<ipv6Address>::</ipv6Address>
<bitMask>0</bitMask>
<DefaultGateway>
<ipAddress>192.168.1.1</ipAddress>
<ipv6Address>::</ipv6Address>
</DefaultGateway>
<PrimaryDNS>
<ipAddress>0.0.0.0</ipAddress>
</PrimaryDNS>
<SecondaryDNS>
<ipAddress>0.0.0.0</ipAddress>
</SecondaryDNS>
<Ipv6Mode>
<ipV6AddressingType>ra</ipV6AddressingType>
</Ipv6Mode>
</IPAddress>''';

const _hikMain = '''<?xml version="1.0" encoding="UTF-8"?>
<StreamingChannel version="2.0" xmlns="http://www.hikvision.com/ver20/XMLSchema">
<id>101</id>
<channelName>Camera 01</channelName>
<enabled>true</enabled>
<Transport>
<Unicast><enabled>true</enabled></Unicast>
<Multicast><enabled>false</enabled></Multicast>
</Transport>
<Video>
<enabled>true</enabled>
<videoInputChannelID>1</videoInputChannelID>
<videoCodecType>H.265</videoCodecType>
<videoResolutionWidth>1920</videoResolutionWidth>
<videoResolutionHeight>1080</videoResolutionHeight>
<maxFrameRate>2000</maxFrameRate>
<GovLength>100</GovLength>
<SmartCodec><enabled>true</enabled></SmartCodec>
</Video>
</StreamingChannel>''';

void main() {
  group('red', () {
    test('IPs, redes y DNS', () {
      expect(isValidIpv4('192.168.1.1'), isTrue);
      expect(isValidIpv4('192.168.1'), isFalse);
      expect(isValidIpv4('300.1.1.1'), isFalse);
      expect(sameSubnet('192.168.1.1', '192.168.1.65', '255.255.255.0'), isTrue);
      expect(sameSubnet('192.168.0.1', '192.168.1.65', '255.255.255.0'), isFalse);
      expect(usableDns('0.0.0.0'), isFalse);
      expect(usableDns(''), isFalse);
      expect(usableDns('8.8.8.8'), isTrue);
      expect(usableDns('192.168.1.1'), isTrue);
    });

    test('puerta de enlace', () {
      expect(gatewayProblem('', '192.168.1.65', '255.255.255.0'), isNotNull);
      expect(gatewayProblem('0.0.0.0', '192.168.1.65', '255.255.255.0'), isNotNull);
      expect(gatewayProblem('10.0.0.1', '192.168.1.65', '255.255.255.0'), contains('misma red'));
      expect(gatewayProblem('192.168.1.1', '192.168.1.65', '255.255.255.0'), isNull);
      expect(guessGateway('192.168.1.65'), '192.168.1.1');
    });

    test('lee y arregla la red de Hikvision sin tocar la IP ni el router', () {
      final n = parseHikNet(_hikNet);
      expect(n.ip, '192.168.1.65');
      expect(n.mask, '255.255.255.0');
      expect(n.gateway, '192.168.1.1');
      expect(n.dns1, '0.0.0.0');
      expect(n.dhcp, isFalse);
      final fixed = parseHikNet(hikNetFixXml(_hikNet, dns1: publicDns1, dns2: publicDns2));
      expect(fixed.dns1, '8.8.8.8');
      expect(fixed.dns2, '1.1.1.1');
      expect(fixed.ip, '192.168.1.65');
      expect(fixed.gateway, '192.168.1.1');
    });

    test('agrega DNS y router aunque el equipo no los traiga', () {
      const bare = '<IPAddress><addressingType>static</addressingType><ipAddress>10.0.0.9</ipAddress>'
          '<subnetMask>255.255.255.0</subnetMask></IPAddress>';
      final fixed = parseHikNet(hikNetFixXml(bare, dns1: '8.8.8.8', gateway: '10.0.0.1'));
      expect(fixed.dns1, '8.8.8.8');
      expect(fixed.gateway, '10.0.0.1');
      expect(fixed.ip, '10.0.0.9');
    });
  });

  test('contraseñas débiles', () {
    expect(passwordWeakness('admin'), isNotNull);
    expect(passwordWeakness('12345678'), isNotNull);
    expect(passwordWeakness('abc'), isNotNull);
    expect(passwordWeakness('soloLetras'), isNull);
    expect(passwordWeakness('Clave2024'), isNull);
    expect(passwordWeakness(''), isNotNull);
  });

  group('video para la app', () {
    test('H.265+ y una imagen completa cada 5 s: lento', () {
      final s = parseHikStream(_hikMain);
      expect(s.enabled, isTrue);
      expect(s.codec, 'H.265');
      expect(s.fps, 20);
      expect(s.gop, 100);
      expect(s.smartCodec, isTrue);
      expect(mainStreamProblem(s), contains('H.265+'));
    });

    test('arreglado: sin H.265+ y una imagen completa por segundo', () {
      final fixed = parseHikStream(hikStreamFixXml(_hikMain, gop: 20, smartOff: true));
      expect(fixed.smartCodec, isFalse);
      expect(fixed.gop, 20);
      expect(fixed.fps, 20);
      expect(mainStreamProblem(fixed), isNull);
      // No toca el resto.
      expect(fixed.codec, 'H.265');
      expect(hikStreamFixXml(_hikMain, gop: 20, smartOff: true), contains('<Unicast><enabled>true</enabled></Unicast>'));
    });

    test('activa el video secundario sin tocar el multicast', () {
      final sub = _hikMain.replaceFirst('<id>101</id>', '<id>102</id>').replaceFirst(
          '<channelName>Camera 01</channelName>\n<enabled>true</enabled>', '<channelName>Camera 01</channelName>\n<enabled>false</enabled>');
      expect(parseHikStream(sub).enabled, isFalse);
      final on = hikStreamFixXml(sub, enable: true);
      expect(parseHikStream(on).enabled, isTrue);
      expect(on, contains('<Multicast><enabled>false</enabled></Multicast>'));
    });

    test('GOP largo sin H.265+ también avisa', () {
      expect(mainStreamProblem(const StreamConf(fps: 25, gop: 100, smartCodec: false)), contains('cada 4.0 s'));
      expect(mainStreamProblem(const StreamConf(fps: 25, gop: 50, smartCodec: false)), isNull);
    });
  });

  test('alertas de Hik-Connect: agrega "centro de vigilancia" una sola vez', () {
    const trigger = '<EventTrigger><id>VMD-1</id><eventType>VMD</eventType>'
        '<EventTriggerNotificationList><EventTriggerNotification><id>record-1</id>'
        '<notificationMethod>record</notificationMethod></EventTriggerNotification>'
        '</EventTriggerNotificationList></EventTrigger>';
    expect(hikTriggerHasCenter(trigger), isFalse);
    final fixed = hikTriggerAddCenter(trigger);
    expect(hikTriggerHasCenter(fixed), isTrue);
    expect(fixed, contains('<notificationMethod>record</notificationMethod>'));
    expect(hikTriggerAddCenter(fixed), fixed);
    const empty = '<EventTrigger><id>VMD-1</id><EventTriggerNotificationList/></EventTrigger>';
    expect(hikTriggerHasCenter(hikTriggerAddCenter(empty)), isTrue);
  });

  test('Dahua: líneas table, codificación inteligente y setConfig', () {
    final kv = dahuaKv('table.SmartEncode[0][0].Enable=true\r\ntable.SmartEncode[0][1].Enable=false\r\n'
        'table.Network.eth0.DnsServers[0]=0.0.0.0\r\n');
    expect(kv['Network.eth0.DnsServers[0]'], '0.0.0.0');
    expect(dahuaSmartOnKeys(kv), ['SmartEncode[0][0].Enable']);
    expect(dahuaSetQuery({'Network.eth0.DnsServers[0]': '8.8.8.8', 'T2UServer.Enable': 'true'}),
        'Network.eth0.DnsServers[0]=8.8.8.8&T2UServer.Enable=true');
  });
}
