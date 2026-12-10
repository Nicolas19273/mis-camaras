"""
Dos equipos simulados para probar el modo tester (DMSS / Hik-Connect):
un Hikvision (puerto 8081) y un Dahua (puerto 8082), con contraseña (digest)
y con las fallas típicas de una instalación: nube apagada, DNS 0.0.0.0, sin
router, hora corrida, H.265+ o codificación inteligente, imagen completa cada
5 s, video secundario apagado y alertas apagadas.

Guardan lo que la app cambia, así se puede comprobar que quedó arreglado:
    GET /estado  -> estado actual de los dos (JSON, sin contraseña)
    GET /reiniciar -> vuelve a poner las fallas

    python3 capturas/tester_simulado.py            (8081 y 8082)
Usuario admin, contraseña Prueba123.
"""
import copy
import hashlib
import json
import re
import secrets
import sys
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, unquote, urlsplit

USUARIO, CLAVE = "admin", "Prueba123"

HIK_INICIAL = {
    "ip": "192.168.1.65", "mask": "255.255.255.0", "gateway": "0.0.0.0",
    "dns1": "0.0.0.0", "dns2": "0.0.0.0",
    "hora_corrida_s": 3700,
    "ezviz": False, "codigo": "", "ezviz_desde": None,
    "smart": True, "gop": 100, "fps": 20, "sub": False,
    "movimiento": False, "centro": False,
}
DAHUA_INICIAL = {
    "Network.DefaultInterface": "eth0",
    "Network.eth0.IPAddress": "192.168.1.108",
    "Network.eth0.SubnetMask": "255.255.255.0",
    "Network.eth0.DefaultGateway": "192.168.1.1",
    "Network.eth0.DhcpEnable": "false",
    "Network.eth0.DnsServers[0]": "0.0.0.0",
    "Network.eth0.DnsServers[1]": "0.0.0.0",
    "Network.eth0.PhysicalAddress": "3c:ef:8c:11:22:33",
    "T2UServer.Enable": "false",
    "Encode[0].MainFormat[0].Video.Compression": "H.265",
    "Encode[0].MainFormat[0].Video.FPS": "25",
    "Encode[0].MainFormat[0].Video.GOP": "125",
    "Encode[0].ExtraFormat[0].VideoEnable": "false",
    "Encode[0].ExtraFormat[0].Video.Compression": "H.264",
    "Encode[0].ExtraFormat[0].Video.FPS": "15",
    "SmartEncode[0][0].Enable": "true",
    "SmartEncode[0][1].Enable": "false",
    "MotionDetect[0].Enable": "false",
}
estado = {}
cambios = []
candado = threading.Lock()


def reiniciar():
    with candado:
        estado["hik"] = copy.deepcopy(HIK_INICIAL)
        estado["dahua"] = copy.deepcopy(DAHUA_INICIAL)
        estado["dahua_hora_corrida_s"] = 0
        cambios.clear()


reiniciar()


def md5(s: str) -> str:
    return hashlib.md5(s.encode()).hexdigest()


def anotar(equipo, que):
    cambios.append({"equipo": equipo, "cambio": que, "hora": time.time()})


def ahora_local(corrida):
    return datetime.fromtimestamp(time.time() + corrida, tz=timezone.utc).replace(tzinfo=None)


class Base(BaseHTTPRequestHandler):
    realm = "IP Camera"
    nonces = set()

    def log_message(self, *args):
        pass

    def responder(self, codigo, cuerpo, tipo="application/xml", extra=None):
        datos = cuerpo.encode() if isinstance(cuerpo, str) else cuerpo
        self.send_response(codigo)
        self.send_header("Content-Type", tipo)
        self.send_header("Content-Length", str(len(datos)))
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(datos)

    def pedir_clave(self):
        nonce = secrets.token_hex(16)
        Base.nonces.add(nonce)
        self.responder(401, "<html>401 Unauthorized</html>", "text/html", {
            "WWW-Authenticate": f'Digest realm="{self.realm}", qop="auth", nonce="{nonce}", opaque="", stale="FALSE"',
        })

    def autorizado(self):
        h = self.headers.get("Authorization", "")
        if not h.lower().startswith("digest "):
            return False
        p = dict(re.findall(r'(\w+)="?([^",]*)"?', h[7:]))
        if p.get("username") != USUARIO or p.get("nonce") not in Base.nonces:
            return False
        ha1 = md5(f"{USUARIO}:{p.get('realm', self.realm)}:{CLAVE}")
        ha2 = md5(f"{self.command}:{p.get('uri', '')}")
        if p.get("qop"):
            esperado = md5(f"{ha1}:{p['nonce']}:{p.get('nc', '')}:{p.get('cnonce', '')}:{p['qop']}:{ha2}")
        else:
            esperado = md5(f"{ha1}:{p['nonce']}:{ha2}")
        return esperado == p.get("response")

    def cuerpo(self):
        n = int(self.headers.get("Content-Length") or 0)
        return self.rfile.read(n).decode("utf-8", "ignore") if n else ""

    def comun(self):
        ruta = urlsplit(self.path).path
        if ruta == "/estado":
            with candado:
                self.responder(200, json.dumps({**estado, "cambios": cambios}, indent=1), "application/json")
            return True
        if ruta == "/reiniciar":
            reiniciar()
            self.responder(200, "ok", "text/plain")
            return True
        return False


def ok_xml():
    return ('<?xml version="1.0" encoding="UTF-8"?><ResponseStatus version="2.0">'
            '<requestURL></requestURL><statusCode>1</statusCode><statusString>OK</statusString>'
            '<subStatusCode>ok</subStatusCode></ResponseStatus>')


def valor(xml, tag, bloque=None):
    if bloque:
        b = re.search(rf"<{bloque}[^>]*>([\s\S]*?)</{bloque}>", xml)
        if not b:
            return None
        xml = b.group(1)
    m = re.search(rf"<{tag}>([\s\S]*?)</{tag}>", xml)
    return m.group(1).strip() if m else None


class Hik(Base):
    realm = "DS-2DE4425IW-DE"

    def xml(self, ruta):
        h = estado["hik"]
        if ruta == "/ISAPI/System/deviceInfo":
            return ("<DeviceInfo><deviceName>Domo Prueba</deviceName><deviceType>IPDome</deviceType>"
                    "<model>DS-2DE4425IW-DE</model><serialNumber>DS-2DE4425IW-DE20211012CCWRJ12345678WCVU</serialNumber>"
                    "<macAddress>44:47:cc:01:02:03</macAddress><firmwareVersion>V5.7.3</firmwareVersion>"
                    "<firmwareReleasedDate>build 220112</firmwareReleasedDate></DeviceInfo>")
        if ruta == "/ISAPI/System/Network/interfaces/1/ipAddress":
            return ('<?xml version="1.0" encoding="UTF-8"?><IPAddress version="2.0" xmlns="http://www.hikvision.com/ver20/XMLSchema">'
                    f"<ipVersion>dual</ipVersion><addressingType>static</addressingType><ipAddress>{h['ip']}</ipAddress>"
                    f"<subnetMask>{h['mask']}</subnetMask><DefaultGateway><ipAddress>{h['gateway']}</ipAddress></DefaultGateway>"
                    f"<PrimaryDNS><ipAddress>{h['dns1']}</ipAddress></PrimaryDNS><SecondaryDNS><ipAddress>{h['dns2']}</ipAddress></SecondaryDNS>"
                    "<Ipv6Mode><ipV6AddressingType>ra</ipV6AddressingType></Ipv6Mode></IPAddress>")
        if ruta == "/ISAPI/System/Network/interfaces/1":
            return "<NetworkInterface><id>1</id><Link><MACAddress>44:47:cc:01:02:03</MACAddress></Link></NetworkInterface>"
        if ruta == "/ISAPI/System/time":
            t = ahora_local(h["hora_corrida_s"]).strftime("%Y-%m-%dT%H:%M:%SZ")
            return f"<Time><timeMode>NTP</timeMode><localTime>{t}</localTime><timeZone>CST+0:00:00</timeZone></Time>"
        if ruta == "/ISAPI/System/Network/EZVIZ":
            en_linea = bool(h["ezviz"] and h["ezviz_desde"] and time.time() - h["ezviz_desde"] > 6
                            and h["dns1"] not in ("0.0.0.0", "") and h["gateway"] not in ("0.0.0.0", ""))
            return (f'<EZVIZ version="2.0" xmlns="http://www.hikvision.com/ver20/XMLSchema"><enabled>{str(h["ezviz"]).lower()}</enabled>'
                    f"<registerStatus>{str(en_linea).lower()}</registerStatus><redirect>true</redirect>"
                    f"<serverAddress><addressingFormatType>hostname</addressingFormatType><hostName>litedev.hik-connect.com</hostName></serverAddress>"
                    f"<verificationCode>{'******' if h['codigo'] else ''}</verificationCode><offlineStatus>{'' if en_linea else 'notRegistered'}</offlineStatus></EZVIZ>")
        if ruta in ("/ISAPI/Streaming/channels/101", "/ISAPI/Streaming/channels/102"):
            principal = ruta.endswith("101")
            activo = True if principal else h["sub"]
            fps = h["fps"] if principal else 15
            gop = h["gop"] if principal else 15
            smart = str(h["smart"] if principal else False).lower()
            return (f'<StreamingChannel version="2.0" xmlns="http://www.hikvision.com/ver20/XMLSchema"><id>{ruta[-3:]}</id>'
                    f"<channelName>Domo</channelName><enabled>{str(activo).lower()}</enabled>"
                    "<Transport><Unicast><enabled>true</enabled></Unicast><Multicast><enabled>false</enabled></Multicast></Transport>"
                    f"<Video><enabled>true</enabled><videoInputChannelID>1</videoInputChannelID>"
                    f"<videoCodecType>{'H.265' if principal else 'H.264'}</videoCodecType>"
                    f"<videoResolutionWidth>{1920 if principal else 704}</videoResolutionWidth>"
                    f"<videoResolutionHeight>{1080 if principal else 480}</videoResolutionHeight>"
                    f"<maxFrameRate>{fps * 100}</maxFrameRate><GovLength>{gop}</GovLength>"
                    f"<SmartCodec><enabled>{smart}</enabled></SmartCodec></Video></StreamingChannel>")
        if ruta == "/ISAPI/System/Video/inputs/channels/1/motionDetection":
            return (f"<MotionDetection><enabled>{str(h['movimiento']).lower()}</enabled><enableHighlight>false</enableHighlight>"
                    "<MotionDetectionLayout><sensitivityLevel>60</sensitivityLevel></MotionDetectionLayout></MotionDetection>")
        if ruta == "/ISAPI/Event/triggers/VMD-1":
            centro = ("<EventTriggerNotification><id>center</id><notificationMethod>center</notificationMethod>"
                      "</EventTriggerNotification>") if h["centro"] else ""
            return ("<EventTrigger><id>VMD-1</id><eventType>VMD</eventType><videoInputChannelID>1</videoInputChannelID>"
                    "<EventTriggerNotificationList><EventTriggerNotification><id>record-1</id>"
                    f"<notificationMethod>record</notificationMethod></EventTriggerNotification>{centro}"
                    "</EventTriggerNotificationList></EventTrigger>")
        return None

    def do_GET(self):  # noqa: N802
        if self.comun():
            return
        if not self.autorizado():
            return self.pedir_clave()
        ruta = urlsplit(self.path).path
        with candado:
            xml = self.xml(ruta)
        if xml is None:
            return self.responder(404, "<ResponseStatus><statusCode>4</statusCode><subStatusCode>notSupport</subStatusCode></ResponseStatus>")
        self.responder(200, xml)

    def do_PUT(self):  # noqa: N802
        if not self.autorizado():
            return self.pedir_clave()
        ruta = urlsplit(self.path).path
        x = self.cuerpo()
        with candado:
            h = estado["hik"]
            if ruta == "/ISAPI/System/reboot":
                anotar("hik", "reinicio")
            elif ruta == "/ISAPI/System/Network/interfaces/1/ipAddress":
                for clave, bloque in (("gateway", "DefaultGateway"), ("dns1", "PrimaryDNS"), ("dns2", "SecondaryDNS")):
                    v = valor(x, "ipAddress", bloque)
                    if v is not None and v != h[clave]:
                        anotar("hik", f"{clave}: {h[clave]} -> {v}")
                        h[clave] = v
                # Como muchos Hikvision: acepta, pero pide reiniciar para aplicar la red.
                return self.responder(200, '<?xml version="1.0" encoding="UTF-8"?><ResponseStatus version="2.0">'
                                      "<statusCode>7</statusCode><statusString>Reboot Required</statusString>"
                                      "<subStatusCode>rebootRequired</subStatusCode></ResponseStatus>")
            elif ruta == "/ISAPI/System/time":
                t = valor(x, "localTime") or ""
                m = re.match(r"(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})", t)
                if m:
                    nueva = datetime.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
                    h["hora_corrida_s"] = round(nueva - time.time())
                    anotar("hik", f"hora corrida -> {h['hora_corrida_s']} s")
            elif ruta == "/ISAPI/System/Network/EZVIZ":
                activo = (valor(x, "enabled") or "").lower() == "true"
                codigo = valor(x, "verificationCode")
                if activo and not h["codigo"] and not codigo:
                    return self.responder(400, "<ResponseStatus><statusCode>6</statusCode><subStatusCode>badVerificationCode</subStatusCode></ResponseStatus>")
                if codigo and not codigo.startswith("*"):
                    h["codigo"] = codigo
                if activo and not h["ezviz"]:
                    h["ezviz_desde"] = time.time()
                h["ezviz"] = activo
                anotar("hik", f"hik-connect {'activado' if activo else 'apagado'}")
            elif ruta in ("/ISAPI/Streaming/channels/101", "/ISAPI/Streaming/channels/102"):
                cabeza = x.split("<Transport")[0]
                activo = (valor(cabeza, "enabled") or "true").lower() == "true"
                if ruta.endswith("101"):
                    gop = valor(x, "GovLength", "Video")
                    smart = valor(x, "enabled", "SmartCodec")
                    if gop:
                        h["gop"] = int(gop)
                    if smart is not None:
                        h["smart"] = smart.lower() == "true"
                    anotar("hik", f"principal: gop {h['gop']} smart {h['smart']}")
                else:
                    h["sub"] = activo
                    anotar("hik", f"secundario {'activado' if activo else 'apagado'}")
            elif ruta == "/ISAPI/System/Video/inputs/channels/1/motionDetection":
                h["movimiento"] = (valor(x, "enabled") or "").lower() == "true"
                anotar("hik", f"movimiento {h['movimiento']}")
            elif ruta == "/ISAPI/Event/triggers/VMD-1":
                h["centro"] = bool(re.search(r"<notificationMethod>\s*center\s*</notificationMethod>", x))
                anotar("hik", f"aviso a la nube {h['centro']}")
            else:
                return self.responder(404, "<ResponseStatus><statusCode>4</statusCode></ResponseStatus>")
        self.responder(200, ok_xml())


class Dahua(Base):
    realm = "Login to 7J0B2B1PAZ12345"

    def do_GET(self):  # noqa: N802
        if self.comun():
            return
        partes = urlsplit(self.path)
        ruta = partes.path
        if ruta.startswith("/ISAPI"):
            return self.responder(404, "Not Found", "text/plain")
        if not self.autorizado():
            return self.pedir_clave()
        q = dict(parse_qsl(partes.query, keep_blank_values=True))
        accion = q.get("action", "")
        d = estado["dahua"]
        if ruta == "/cgi-bin/magicBox.cgi":
            r = {
                "getDeviceType": "type=IPC-HFW2431S-S-S2",
                "getSerialNo": "sn=7J0B2B1PAZ12345",
                "getSoftwareVersion": "version=2.800.0000000.25.R,build:2022-05-10",
                "getMachineName": "name=FRENTE",
                "getSystemInfo": "deviceType=IPC-HFW2431S-S-S2\r\nserialNumber=7J0B2B1PAZ12345",
            }.get(accion)
            return self.responder(200, r + "\r\n", "text/plain") if r else self.responder(400, "Error", "text/plain")
        if ruta == "/cgi-bin/global.cgi":
            with candado:
                if accion == "getCurrentTime":
                    t = ahora_local(estado["dahua_hora_corrida_s"]).strftime("%Y-%m-%d %H:%M:%S")
                    return self.responder(200, f"result={t}\r\n", "text/plain")
                if accion == "setCurrentTime":
                    nueva = datetime.strptime(unquote(q.get("time", "")), "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
                    estado["dahua_hora_corrida_s"] = round(nueva - time.time())
                    anotar("dahua", "hora puesta")
                    return self.responder(200, "OK\r\n", "text/plain")
        if ruta == "/cgi-bin/configManager.cgi":
            with candado:
                if accion == "getConfig":
                    nombre = q.get("name", "")
                    lineas = [f"table.{k}={v}" for k, v in d.items() if k.split(".")[0].split("[")[0] == nombre]
                    if not lineas:
                        return self.responder(400, "Error\r\n", "text/plain")
                    return self.responder(200, "\r\n".join(lineas) + "\r\n", "text/plain")
                if accion == "setConfig":
                    for k, v in q.items():
                        if k == "action":
                            continue
                        if k not in d:
                            return self.responder(400, f"Error\r\nunknown {k}\r\n", "text/plain")
                        if d[k] != v:
                            anotar("dahua", f"{k}: {d[k]} -> {v}")
                            d[k] = v
                    return self.responder(200, "OK\r\n", "text/plain")
        self.responder(404, "Not Found", "text/plain")


def servir(clase, puerto):
    ThreadingHTTPServer(("0.0.0.0", puerto), clase).serve_forever()


if __name__ == "__main__":
    p_hik = int(sys.argv[1]) if len(sys.argv) > 1 else 8081
    p_dahua = int(sys.argv[2]) if len(sys.argv) > 2 else 8082
    threading.Thread(target=servir, args=(Hik, p_hik), daemon=True).start()
    print(f"Hikvision simulado en {p_hik}, Dahua simulado en {p_dahua}", flush=True)
    servir(Dahua, p_dahua)
