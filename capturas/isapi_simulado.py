"""
NVR Hikvision simulado (ISAPI) para las capturas de la interfaz.

Responde lo mínimo para que las pantallas de información, grabación, red y
chequeo general se vean con datos realistas. Sin contraseña (la app manda
Digest solo si el equipo responde 401). Solo para pruebas.

    python3 capturas/isapi_simulado.py 8080
"""

import sys
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

XMLNS = 'xmlns="http://www.hikvision.com/ver20/XMLSchema" version="2.0"'
CAMARAS = {1: ("Entrada", "192.168.1.64"), 2: ("Caja", "192.168.1.65"),
           3: ("Bodega", "192.168.1.66"), 4: ("Estacionamiento", "192.168.1.67")}


def ahora_iso() -> str:
    return datetime.now(timezone(timedelta(hours=-3))).strftime("%Y-%m-%dT%H:%M:%S-03:00")


def device_info() -> str:
    return (f'<?xml version="1.0" encoding="UTF-8"?><DeviceInfo {XMLNS}>'
            "<deviceName>NVR Meson</deviceName><deviceID>demo</deviceID>"
            "<model>DS-7604NI-K1/4P</model><serialNumber>DS-7604NI-K1/4P0420231215CCRRJ12345678WCVU</serialNumber>"
            "<macAddress>a4:14:37:12:34:56</macAddress><firmwareVersion>V4.62.205</firmwareVersion>"
            "<firmwareReleasedDate>build 230712</firmwareReleasedDate><deviceType>NVR</deviceType>"
            "</DeviceInfo>")


def hora() -> str:
    return (f'<?xml version="1.0" encoding="UTF-8"?><Time {XMLNS}><timeMode>NTP</timeMode>'
            f"<localTime>{ahora_iso()}</localTime><timeZone>CST+3:00:00</timeZone></Time>")


def discos() -> str:
    hdd = ("<hdd><id>1</id><hddName>hdd1</hddName><hddPath></hddPath><hddType>SATA</hddType>"
           "<status>ok</status><capacity>1907729</capacity><freeSpace>412160</freeSpace>"
           "<property>RW</property></hdd>")
    return (f'<?xml version="1.0" encoding="UTF-8"?><storage {XMLNS}><hddList>{hdd}</hddList>'
            f"<nasList></nasList><workMode>group</workMode></storage>")


def solo_hdd() -> str:
    return (f'<?xml version="1.0" encoding="UTF-8"?><hddList {XMLNS}>'
            "<hdd><id>1</id><hddName>hdd1</hddName><hddType>SATA</hddType><status>ok</status>"
            "<capacity>1907729</capacity><freeSpace>412160</freeSpace><property>RW</property></hdd></hddList>")


def pista(numero: int) -> str:
    accion = ("<ScheduleAction><id>1</id>"
              "<ScheduleActionStartTime><DayOfWeek>{d}</DayOfWeek><TimeOfDay>00:00:00</TimeOfDay></ScheduleActionStartTime>"
              "<ScheduleActionEndTime><DayOfWeek>{d}</DayOfWeek><TimeOfDay>24:00:00</TimeOfDay></ScheduleActionEndTime>"
              "<ScheduleDSTEnable>false</ScheduleDSTEnable><Description>nothing</Description>"
              "<Actions><Record>true</Record><Log>false</Log><SaveImg>false</SaveImg>"
              "<ActionRecordingMode>{m}</ActionRecordingMode></Actions></ScheduleAction>")
    modo = "CMR" if numero != 301 else "MOTION"
    acciones = "".join(accion.format(d=d, m=modo) for d in
                       ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"])
    return (f'<?xml version="1.0" encoding="UTF-8"?><Track {XMLNS}><id>{numero}</id><Channel>{numero}</Channel>'
            "<Enable>true</Enable><Description>trackType=standard</Description><TrackGUID>demo</TrackGUID>"
            "<Size>0</Size><DefaultRecordingMode>CMR</DefaultRecordingMode>"
            "<LoopEnable>true</LoopEnable><SrcDescriptor><SrcGUID>demo</SrcGUID><SrcChannel>1</SrcChannel>"
            "<StreamHint>Video</StreamHint><SrcDriver>RTSP</SrcDriver><SrcType>H.264-BP</SrcType>"
            "<SrcUrlMethods>RTSP</SrcUrlMethods><SrcUrl>rtsp://localhost/PSIA/Streaming/channels/1</SrcUrl></SrcDescriptor>"
            "<TrackSchedule><ScheduleBlockList><ScheduleBlock><ScheduleBlockGUID>demo</ScheduleBlockGUID>"
            f"<ScheduleBlockType>www.std-cgi.com/racm/schedule/ver10</ScheduleBlockType>{acciones}"
            "</ScheduleBlock></ScheduleBlockList></TrackSchedule><CustomExtensionList><CustomExtension>"
            "<CustomExtensionName>www.hikvision.com/RaCM/trackCustomExt/ver10</CustomExtensionName>"
            "<enableSchedule>true</enableSchedule><SaveAudio>false</SaveAudio><PreRecordTimeSeconds>5</PreRecordTimeSeconds>"
            "<PostRecordTimeSeconds>5</PostRecordTimeSeconds></CustomExtension></CustomExtensionList></Track>")


def busqueda(cuerpo: str) -> str:
    """Varios movimientos cortos en la última hora (como un NVR con detección)."""
    # Horas redondeadas a 30 minutos: así la prueba conoce los mismos movimientos.
    fin = datetime.utcnow() - timedelta(minutes=2)
    fin = fin.replace(minute=fin.minute - fin.minute % 30, second=0, microsecond=0)
    pista_id = "101"
    if "<trackID>" in cuerpo:
        pista_id = cuerpo.split("<trackID>")[1].split("</trackID>")[0]
    items = ""
    for k in range(5):
        fin_k = fin - timedelta(minutes=9 * k)
        inicio_k = fin_k - timedelta(seconds=25 + 7 * k)
        items += (f"<searchMatchItem><sourceID>demo</sourceID><trackID>{pista_id}</trackID>"
                  f"<timeSpan><startTime>{inicio_k:%Y-%m-%dT%H:%M:%SZ}</startTime><endTime>{fin_k:%Y-%m-%dT%H:%M:%SZ}</endTime></timeSpan>"
                  "<mediaSegmentDescriptor><contentType>video</contentType><codecType>H.264-BP</codecType>"
                  "<playbackURI>rtsp://demo</playbackURI></mediaSegmentDescriptor></searchMatchItem>")
    return (f'<?xml version="1.0" encoding="UTF-8"?><CMSearchResult {XMLNS}><searchID>demo</searchID>'
            "<responseStatus>true</responseStatus><responseStatusStrg>OK</responseStatusStrg>"
            f"<numOfMatches>5</numOfMatches><matchList>{items}</matchList></CMSearchResult>")


def canales_ip() -> str:
    items = "".join(
        f"<InputProxyChannel><id>{n}</id><name>{nombre}</name><sourceInputPortDescriptor>"
        "<proxyProtocol>HIKVISION</proxyProtocol><addressingFormatType>ipaddress</addressingFormatType>"
        f"<ipAddress>{ip}</ipAddress><managePortNo>8000</managePortNo><srcInputPort>1</srcInputPort>"
        "<userName>admin</userName><streamType>auto</streamType><deviceID></deviceID>"
        "</sourceInputPortDescriptor></InputProxyChannel>"
        for n, (nombre, ip) in CAMARAS.items())
    return f'<?xml version="1.0" encoding="UTF-8"?><InputProxyChannelList {XMLNS}>{items}</InputProxyChannelList>'


def estado_canales() -> str:
    items = "".join(
        f"<InputProxyChannelStatus><id>{n}</id><sourceInputPortDescriptor><ipAddress>{ip}</ipAddress>"
        "<managePortNo>8000</managePortNo></sourceInputPortDescriptor><online>true</online>"
        "<chanDetectResult>connect</chanDetectResult></InputProxyChannelStatus>"
        for n, (_, ip) in CAMARAS.items())
    return f'<?xml version="1.0" encoding="UTF-8"?><InputProxyChannelStatusList {XMLNS}>{items}</InputProxyChannelStatusList>'


def red() -> str:
    return (f'<?xml version="1.0" encoding="UTF-8"?><IPAddress {XMLNS}><ipVersion>v4</ipVersion>'
            "<addressingType>static</addressingType><ipAddress>192.168.1.100</ipAddress>"
            "<subnetMask>255.255.255.0</subnetMask><DefaultGateway><ipAddress>192.168.1.1</ipAddress></DefaultGateway>"
            "<PrimaryDNS><ipAddress>8.8.8.8</ipAddress></PrimaryDNS></IPAddress>")


def interfaz() -> str:
    return (f'<?xml version="1.0" encoding="UTF-8"?><NetworkInterface {XMLNS}><id>1</id>{red()[38:]}'
            "<Link><MACAddress>a4:14:37:12:34:56</MACAddress><autoNegotiation>true</autoNegotiation>"
            "<speed>100</speed><duplex>full</duplex><MTU>1500</MTU></Link></NetworkInterface>")


# Hik-Connect simulado: apagado al inicio; "en línea" unos segundos después de activarlo.
EZVIZ = {"enabled": False, "code": "", "since": 0.0}


def ezviz() -> str:
    import time
    en_linea = EZVIZ["enabled"] and time.time() - EZVIZ["since"] > 7
    codigo = f"<verificationCode>{EZVIZ['code']}</verificationCode>" if EZVIZ["code"] else ""
    return (f'<?xml version="1.0" encoding="UTF-8"?><EZVIZ version="2.0" {XMLNS}>'
            f"<enabled>{'true' if EZVIZ['enabled'] else 'false'}</enabled>"
            f"<registerStatus>{'true' if en_linea else 'false'}</registerStatus><redirect>true</redirect>"
            "<serverAddress><addressingFormatType>hostname</addressingFormatType><hostName>dev.hik-connect.com</hostName></serverAddress>"
            f"{codigo}</EZVIZ>")


class Manejador(BaseHTTPRequestHandler):
    def _responder(self, codigo: int, cuerpo: str) -> None:
        datos = cuerpo.encode()
        self.send_response(codigo)
        self.send_header("Content-Type", "application/xml; charset=UTF-8")
        self.send_header("Content-Length", str(len(datos)))
        self.send_header("Server", "App-webs/")
        self.end_headers()
        self.wfile.write(datos)

    def _ruta(self, metodo: str) -> None:
        largo = int(self.headers.get("Content-Length") or 0)
        cuerpo = self.rfile.read(largo).decode(errors="replace") if largo else ""
        p = self.path.split("?")[0].rstrip("/")
        print(f"[isapi] {metodo} {self.path}", flush=True)
        ok = f'<?xml version="1.0" encoding="UTF-8"?><ResponseStatus {XMLNS}><statusCode>1</statusCode><statusString>OK</statusString></ResponseStatus>'
        if p.endswith("/picture"):
            import os
            ruta = os.path.join(os.path.dirname(os.path.abspath(__file__)), "foto.jpg")
            if os.path.exists(ruta):
                with open(ruta, "rb") as f:
                    datos = f.read()
                self.send_response(200)
                self.send_header("Content-Type", "image/jpeg")
                self.send_header("Content-Length", str(len(datos)))
                self.end_headers()
                self.wfile.write(datos)
                return None
        if p == "/ISAPI/System/Network/EZVIZ":
            if metodo == "PUT":
                import re
                import time
                m = re.search(r"<verificationCode>([^<]*)</verificationCode>", cuerpo)
                EZVIZ["enabled"] = "<enabled>true</enabled>" in cuerpo
                EZVIZ["code"] = m.group(1) if m else EZVIZ["code"]
                EZVIZ["since"] = time.time()
                return self._responder(200, ok)
            return self._responder(200, ezviz())
        if metodo in ("PUT", "POST") and not p.endswith("/search"):
            return self._responder(200, ok)
        if p == "/ISAPI/System/deviceInfo":
            return self._responder(200, device_info())
        if p == "/ISAPI/System/time":
            return self._responder(200, hora())
        if p == "/ISAPI/ContentMgmt/Storage":
            return self._responder(200, discos())
        if p == "/ISAPI/ContentMgmt/Storage/hdd":
            return self._responder(200, solo_hdd())
        if p.startswith("/ISAPI/ContentMgmt/record/tracks/"):
            return self._responder(200, pista(int(p.rsplit("/", 1)[1] or 101)))
        if p.endswith("/ISAPI/ContentMgmt/search"):
            return self._responder(200, busqueda(cuerpo))
        if p == "/ISAPI/ContentMgmt/InputProxy/channels":
            return self._responder(200, canales_ip())
        if p == "/ISAPI/ContentMgmt/InputProxy/channels/status":
            return self._responder(200, estado_canales())
        if p == "/ISAPI/System/Network/interfaces/1/ipAddress":
            return self._responder(200, red())
        if p == "/ISAPI/System/Network/interfaces/1":
            return self._responder(200, interfaz())
        return self._responder(404, f'<?xml version="1.0" encoding="UTF-8"?><ResponseStatus {XMLNS}><statusCode>4</statusCode><statusString>Invalid Operation</statusString></ResponseStatus>')

    def do_GET(self):  # noqa: N802
        self._ruta("GET")

    def do_PUT(self):  # noqa: N802
        self._ruta("PUT")

    def do_POST(self):  # noqa: N802
        self._ruta("POST")

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    puerto = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    ThreadingHTTPServer(("0.0.0.0", puerto), Manejador).serve_forever()
