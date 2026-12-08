"""
Resume la prueba de atraso: lee las líneas «[atraso] {...}» del registro y
arma una tabla (atraso.txt), los datos (atraso.csv) y un gráfico (atraso.png).

    python3 capturas/resumen_atraso.py drive.log resultado/
"""
import json
import os
import statistics
import sys

registro, salida = sys.argv[1], sys.argv[2]
os.makedirs(salida, exist_ok=True)

filas = []
for linea in open(registro, encoding="utf-8", errors="ignore"):
    i = linea.find("[atraso] ")
    if i < 0:
        continue
    try:
        filas.append(json.loads(linea[i + 9:].strip()))
    except ValueError:
        pass

medidas = [f for f in filas if f.get("tipo") == "medida"]
texto = []
csv = ["fase,s,hd_real_s,hd_app_s,hd_velocidad,hd_saltos,hd_reconexiones,hd_cps,hd_perdidos,sd_real_s,sd_app_s,decodificador"]


def num(v):
    return "" if v is None else f"{v:.2f}" if isinstance(v, float) else str(v)


for fase in ("antes", "ahora"):
    datos = [m for m in medidas if m.get("fase") == fase]
    texto.append(f"=== {fase.upper()} ({'versión 1.1.49' if fase == 'antes' else 'con el vigilante del atraso'})")
    if not datos:
        texto.append("  sin datos")
        continue
    reales = [m["hd_real_s"] for m in datos if isinstance(m.get("hd_real_s"), (int, float))]
    sd_reales = [m["sd_real_s"] for m in datos if isinstance(m.get("sd_real_s"), (int, float))]
    ultimo = datos[-1].get("hd", {})
    texto.append(f"  decodificador: {ultimo.get('decodificador')} · codec {ultimo.get('codec')} · {ultimo.get('ancho')}x{ultimo.get('alto')}")
    if reales:
        texto.append(
            f"  HD atraso real: mediana {statistics.median(reales):.2f} s · máximo {max(reales):.2f} s · "
            f"al final {reales[-1]:.2f} s ({len(reales)} lecturas)"
        )
    else:
        texto.append("  HD atraso real: no se pudo leer el número del cuadro")
    if sd_reales:
        texto.append(f"  SD (detección) atraso real: mediana {statistics.median(sd_reales):.2f} s · máximo {max(sd_reales):.2f} s")
    cambio = next((m.get("s") for m in datos if m.get("cambio_a_sd")), None)
    if cambio:
        texto.append(f"  la app pasó sola a SD en el segundo {cambio} (la HD se atrasaba seguido)")
    texto.append(
        f"  saltos {ultimo.get('saltos')} · reconexiones {ultimo.get('reconexiones')} · "
        f"perdidos {ultimo.get('perdidos')} · audio {ultimo.get('audio')}"
    )
    texto.append("    s  real   app   vel  cps  perd | sd real  sd app")
    for m in datos:
        hd, sd = m.get("hd", {}), m.get("sd", {})
        csv.append(",".join(num(x) for x in [
            fase, m.get("s"), m.get("hd_real_s"), hd.get("atraso_s"), hd.get("velocidad"), hd.get("saltos"),
            hd.get("reconexiones"), hd.get("cps"), hd.get("perdidos"), m.get("sd_real_s"), sd.get("atraso_s"),
            hd.get("decodificador"),
        ]))
        if m.get("s", 0) % 5 == 0:
            texto.append(
                f"  {m.get('s'):3}  {num(m.get('hd_real_s')):>5} {num(hd.get('atraso_s')):>5} {num(hd.get('velocidad')):>5}"
                f" {str(hd.get('cps') or '')[:4]:>4} {str(hd.get('perdidos') or ''):>5} | {num(m.get('sd_real_s')):>6} {num(sd.get('atraso_s')):>6}"
            )
    texto.append("")

open(os.path.join(salida, "atraso.txt"), "w", encoding="utf-8").write("\n".join(texto) + "\n")
open(os.path.join(salida, "atraso.csv"), "w", encoding="utf-8").write("\n".join(csv) + "\n")
print("\n".join(texto))

try:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    fig, ax = plt.subplots(figsize=(9, 4.5), dpi=120)
    for fase, color in (("antes", "#e4572e"), ("ahora", "#2e86ab")):
        puntos = [(m["s"], m["hd_real_s"]) for m in medidas
                  if m.get("fase") == fase and isinstance(m.get("hd_real_s"), (int, float))]
        if puntos:
            ax.plot(*zip(*puntos), color=color, marker="o", markersize=3, linewidth=1.6,
                    label="Antes (1.1.49)" if fase == "antes" else "Ahora")
    ax.set_xlabel("Segundos mirando la 4.ª cámara (con seguimiento)")
    ax.set_ylabel("Atraso real de la imagen en pantalla (s)")
    ax.set_ylim(bottom=0)
    ax.grid(alpha=0.25)
    ax.legend()
    ax.set_title("Atraso del video en vivo (emulador, cámara simulada 1080p, WiFi con trabas)")
    fig.tight_layout()
    fig.savefig(os.path.join(salida, "atraso.png"))
except Exception as e:  # sin matplotlib: queda la tabla
    print("sin gráfico:", e)
