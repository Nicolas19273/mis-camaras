import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/models/device.dart';
import 'package:mis_camaras/onvif/onvif_client.dart';
import 'package:mis_camaras/services/device_clock.dart';
import 'package:mis_camaras/services/network_config.dart';

/// Red y hora por ONVIF, para las marcas sin API propia (Vivotek, Axis,
/// Hanwha, Uniview y otras). Se ejecutan con: flutter test
void main() {
  const ifacesFija = '''
<env:Envelope xmlns:env="http://www.w3.org/2003/05/soap-envelope" xmlns:tds="http://www.onvif.org/ver10/device/wsdl" xmlns:tt="http://www.onvif.org/ver10/schema"><env:Body>
<tds:GetNetworkInterfacesResponse><tds:NetworkInterfaces token="eth0"><tt:Enabled>true</tt:Enabled>
<tt:Info><tt:Name>eth0</tt:Name><tt:HwAddress>00:02:D1:AA:BB:CC</tt:HwAddress><tt:MTU>1500</tt:MTU></tt:Info>
<tt:IPv4><tt:Enabled>true</tt:Enabled><tt:Config>
<tt:Manual><tt:Address>192.168.1.70</tt:Address><tt:PrefixLength>24</tt:PrefixLength></tt:Manual>
<tt:LinkLocal><tt:Address>169.254.10.2</tt:Address><tt:PrefixLength>16</tt:PrefixLength></tt:LinkLocal>
<tt:DHCP>false</tt:DHCP></tt:Config></tt:IPv4></tds:NetworkInterfaces></tds:GetNetworkInterfacesResponse>
</env:Body></env:Envelope>''';

  const ifacesDhcp = '''
<SOAP-ENV:Envelope><SOAP-ENV:Body><tds:GetNetworkInterfacesResponse>
<tds:NetworkInterfaces token="NetworkInterfaceToken_1"><tt:Info><tt:HwAddress>bc:51:fe:01:02:03</tt:HwAddress></tt:Info>
<tt:IPv4><tt:Enabled>true</tt:Enabled><tt:Config><tt:FromDHCP><tt:Address>192.168.0.33</tt:Address><tt:PrefixLength>23</tt:PrefixLength></tt:FromDHCP>
<tt:DHCP>true</tt:DHCP></tt:Config></tt:IPv4></tds:NetworkInterfaces>
</tds:GetNetworkInterfacesResponse></SOAP-ENV:Body></SOAP-ENV:Envelope>''';

  test('lee la red con IP fija (Vivotek)', () {
    final n = parseOnvifNetwork(ifacesFija, gateway: '192.168.1.1')!;
    expect(n.token, 'eth0');
    expect(n.dhcp, isFalse);
    expect(n.ip, '192.168.1.70');
    expect(n.prefix, 24);
    expect(n.gateway, '192.168.1.1');
    expect(n.mac, '00:02:D1:AA:BB:CC');
  });

  test('lee la red con DHCP', () {
    final n = parseOnvifNetwork(ifacesDhcp)!;
    expect(n.token, 'NetworkInterfaceToken_1');
    expect(n.dhcp, isTrue);
    expect(n.ip, '192.168.0.33');
    expect(n.prefix, 23);
    expect(n.gateway, isNull);
  });

  test('sin interfaz no inventa datos', () {
    expect(parseOnvifNetwork('<x/>'), isNull);
  });

  test('arma el cambio de IP fija', () {
    final xml = buildOnvifSetInterface('eth0', dhcp: false, ip: '192.168.1.80', prefix: 24);
    expect(xml, contains('<tds:InterfaceToken>eth0</tds:InterfaceToken>'));
    expect(xml, contains('<tt:Address>192.168.1.80</tt:Address>'));
    expect(xml, contains('<tt:PrefixLength>24</tt:PrefixLength>'));
    expect(xml, contains('<tt:DHCP>false</tt:DHCP>'));
  });

  test('con DHCP no manda IP manual', () {
    final xml = buildOnvifSetInterface('eth0', dhcp: true, ip: '', prefix: 24);
    expect(xml, isNot(contains('<tt:Manual>')));
    expect(xml, contains('<tt:DHCP>true</tt:DHCP>'));
  });

  test('puerta de enlace', () {
    expect(buildOnvifSetGateway('192.168.1.1'), contains('<tds:IPv4Address>192.168.1.1</tds:IPv4Address>'));
  });

  test('máscara y prefijo', () {
    expect(prefixFromMask('255.255.255.0'), 24);
    expect(prefixFromMask('255.255.254.0'), 23);
    expect(maskFromPrefix(24), '255.255.255.0');
    expect(maskFromPrefix(23), '255.255.254.0');
    expect(maskFromPrefix(16), '255.255.0.0');
  });

  test('hora: se manda en UTC y conserva la zona horaria', () {
    final xml = buildOnvifSetTime(DateTime.utc(2026, 12, 3, 13, 5, 9), tz: 'CLT3CLST,M9.1.6/24,M4.1.6/24');
    expect(xml, contains('<tds:DateTimeType>Manual</tds:DateTimeType>'));
    expect(xml, contains('<tt:Year>2026</tt:Year><tt:Month>12</tt:Month><tt:Day>3</tt:Day>'));
    expect(xml, contains('<tt:Hour>13</tt:Hour><tt:Minute>5</tt:Minute><tt:Second>9</tt:Second>'));
    expect(xml, contains('<tt:TZ>CLT3CLST,M9.1.6/24,M4.1.6/24</tt:TZ>'));
    expect(buildOnvifSetTime(DateTime.utc(2026), tz: null), isNot(contains('TimeZone')));
  });

  test('qué marcas pueden cambiar IP y hora', () {
    const vivotek = Device(id: 'v', name: 'V', brand: Brand.vivotek, host: '192.168.1.70', password: 'x');
    const nvrUniview = Device(
        id: 'u', name: 'U', brand: Brand.uniview, host: '192.168.1.90', password: 'x', channels: 8);
    const hik = Device(id: 'h', name: 'H', brand: Brand.hikvision, host: '192.168.1.64', password: 'x');
    expect(NetworkConfig.supports(vivotek), isTrue);
    expect(NetworkConfig.viaOnvif(vivotek), isTrue);
    expect(NetworkConfig.supports(nvrUniview), isFalse, reason: 'grabadores de otras marcas: desde su web');
    expect(NetworkConfig.supports(hik), isTrue);
    expect(NetworkConfig.viaOnvif(hik), isFalse);
    expect(DeviceClock.supports(vivotek), isTrue);
  });
}
