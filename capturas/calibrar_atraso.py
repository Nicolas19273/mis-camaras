"""
Ajusta la hora de inicio del video simulado: lee unos cuadros directo en el
computador (sin emulador) y corrige «inicio» para que un lector rápido y
local quede con atraso ~0. Así lo que mida la app es solo su propio atraso.
También comprueba que el número dibujado en los cuadros se lee bien.

    python3 capturas/calibrar_atraso.py inicio.json
"""
import json
import subprocess
import sys
import time

ARCHIVO = sys.argv[1] if len(sys.argv) > 1 else "inicio.json"
W, H, FPS = 704, 480, 20
datos = json.load(open(ARCHIVO, encoding="utf-8"))


def numero(cuadro: bytes):
    n = 0
    y = round(H * 0.05 + W * 0.02)
    for k in range(12):
        x = round(W * (0.04 + 0.06 * k + 0.02))
        luz = [cuadro[(y + dy) * W + x + dx] for dy in range(-2, 3) for dx in range(-2, 3)]
        m = sum(luz) / len(luz)
        if 90 < m < 165:
            return None
        if m >= 165:
            n |= 1 << k
    return n


p = subprocess.Popen(
    ["ffmpeg", "-nostdin", "-loglevel", "error", "-rtsp_transport", "tcp", "-fflags", "nobuffer",
     "-i", "rtsp://127.0.0.1:8554/secundaria", "-f", "rawvideo", "-pix_fmt", "gray", "-"],
    stdout=subprocess.PIPE,
)
tam = W * H
diferencias, numeros = [], []
fin = time.time() + 12
while time.time() < fin and len(diferencias) < 120:
    cuadro = p.stdout.read(tam)
    if len(cuadro) < tam:
        break
    llegada = time.time()
    n = numero(cuadro)
    if n is None:
        continue
    numeros.append(n)
    t = n / FPS
    vueltas = (llegada + 0.5 - datos["inicio"] - t) // datos["largo"]
    diferencias.append(llegada - (datos["inicio"] + t + vueltas * datos["largo"]))
p.kill()

if not diferencias:
    print("CALIBRACIÓN: no se pudo leer el número de los cuadros")
    sys.exit(0)
# Los cuadros que llegan antes (sin cola) marcan el vivo.
ajuste = min(diferencias)
print(f"CALIBRACIÓN: {len(diferencias)} cuadros leídos · números {numeros[:5]}… · "
      f"atraso local mín {ajuste:.3f} s, máx {max(diferencias):.3f} s")
datos["inicio"] += ajuste
datos["ajuste"] = ajuste
json.dump(datos, open(ARCHIVO, "w", encoding="utf-8"))
