"""
Intermediario RTSP que imita un WiFi que se traba: cada CADA segundos deja de
entregar video durante DURA segundos (lo guarda) y después lo entrega todo de
golpe, como pasa en un teléfono cuando la señal se corta un momento.

    python3 capturas/proxy_trabas.py 8555 8554 20 3
(escucha en 8555, reenvía a 8554, se traba 3 s cada 20 s; con 0 0 no se traba)
"""
import asyncio
import sys
import time

ESCUCHA, DESTINO = int(sys.argv[1]), int(sys.argv[2])
CADA, DURA = float(sys.argv[3]), float(sys.argv[4])
T0 = time.time()


def trabado() -> bool:
    return CADA > 0 and DURA > 0 and ((time.time() - T0) % CADA) >= CADA - DURA


async def atender(cliente_r, cliente_w):
    try:
        servidor_r, servidor_w = await asyncio.open_connection("127.0.0.1", DESTINO)
    except OSError:
        cliente_w.close()
        return
    cola: asyncio.Queue = asyncio.Queue()

    async def subir():  # pedidos del teléfono -> cámara (nunca se traban)
        try:
            while data := await cliente_r.read(65536):
                servidor_w.write(data)
                await servidor_w.drain()
        finally:
            servidor_w.close()

    async def leer():  # la cámara siempre manda; se guarda aunque esté trabado
        while data := await servidor_r.read(65536):
            cola.put_nowait(data)
        cola.put_nowait(None)

    async def bajar():  # entrega al teléfono, salvo cuando está trabado
        try:
            while (data := await cola.get()) is not None:
                while trabado():
                    await asyncio.sleep(0.02)
                cliente_w.write(data)
                await cliente_w.drain()
        finally:
            cliente_w.close()

    await asyncio.gather(subir(), leer(), bajar(), return_exceptions=True)


async def main():
    servidor = await asyncio.start_server(atender, "0.0.0.0", ESCUCHA)
    async with servidor:
        await servidor.serve_forever()


asyncio.run(main())
