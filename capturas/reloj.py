"""
Reloj del computador para la prueba de atraso (la app en el emulador lo
consulta para comparar con el número de cuadro que está mostrando).

    python3 capturas/reloj.py 8091 inicio.json
GET /ahora  -> hora actual (segundos desde 1970, con decimales)
GET /inicio -> {"inicio": ..., "largo": ...} (cuándo empezó el video simulado)
"""
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PUERTO = int(sys.argv[1]) if len(sys.argv) > 1 else 8091
INICIO = sys.argv[2] if len(sys.argv) > 2 else "inicio.json"


class Reloj(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/ahora"):
            cuerpo = f"{time.time():.6f}"
        elif self.path.startswith("/inicio"):
            with open(INICIO, encoding="utf-8") as f:
                cuerpo = f.read()
        else:
            self.send_response(404)
            self.end_headers()
            return
        datos = cuerpo.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(datos)))
        self.end_headers()
        self.wfile.write(datos)

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("0.0.0.0", PUERTO), Reloj).serve_forever()
