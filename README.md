# CamPro Installer

App para **instaladores y configuradores de cámaras**: cada **cliente** tiene su propio
perfil con sus cámaras, NVR, grupos y notas, para que las instalaciones no se mezclen.
(Antes se llamaba *Mis Cámaras*; se actualiza encima sin perder nada.)

Sirve para ver y configurar cámaras **Hikvision**, **Dahua**, **Vivotek**, **Axis**,
**Hanwha Wisenet**, **Uniview** y casi cualquier otra marca compatible con **ONVIF**,
todas con la misma interfaz.

| Marca | Video | PTZ | Cambiar IP / nombres de cámaras |
|---|---|---|---|
| Hikvision, Dahua | ✓ | ✓ (API propia) | ✓ |
| Vivotek, Axis, Hanwha, Uniview | ✓ | ✓ (ONVIF, cámaras sueltas) | Desde la web del equipo |
| Otra (ONVIF) | ✓ (la cámara informa la ruta) | ✓ (ONVIF) | Desde la web del equipo |

En las marcas por ONVIF hay que tener **ONVIF activado** en la cámara (en algunas
viene apagado o pide crear un usuario ONVIF aparte).
Está hecha en Flutter (Android y iPhone con el mismo código).

## Instalar en Android (sin computador)

GitHub compila la app solo cada vez que se actualiza el código.

**La primera vez:**
1. En el teléfono, abre este repositorio en Chrome y entra a **Releases**.
2. Abre la versión más reciente y toca el archivo **CamPro-v1.X.X.apk**.
3. Ábrelo cuando termine la descarga. Android pedirá permiso para instalar apps
   desde Chrome: acéptalo.

**Después:** la app avisa sola cuando hay una versión nueva (aviso en *En vivo*
y en *Ajustes*). Toca **Actualizar ahora**:
- La descarga **sigue en segundo plano** aunque apagues la pantalla o salgas de la
  app, con una notificación que muestra el avance.
- Al terminar, toca la notificación **"Actualización descargada"** o vuelve a la app:
  se abre el instalador solo. Confirma y listo, sin borrar tus equipos.
- Si ya estaba descargada, el botón dice **Instalar ahora** y no vuelve a descargar.
- La primera vez Android pedirá permiso para mostrar notificaciones y para que
  *CamPro Installer* instale actualizaciones.
- Si cierras la app a la fuerza desde "Recientes", Android puede detener la descarga:
  al abrir la app, toca **Continuar descarga**.

> Para que la app pueda revisar las actualizaciones, este repositorio tiene que ser
> **público**. El código no contiene contraseñas ni datos de tus cámaras: esos se
> guardan solo en tu teléfono.

---

### Firma de la app (para que siempre se pueda actualizar)

La clave con que se firma la app tiene un **respaldo cifrado** en `firma/`, que se
abre con el secreto `FIRMA_CLAVE` del repositorio (Settings → Secrets and variables →
Actions). Antes de publicar, GitHub comprueba que la firma sea la misma de la versión
anterior: si cambiara, no publica. Detalles en `firma/LEEME.md`.

---

## Clientes (versión 1.0)

- Al abrir la app eliges un **cliente** o creas uno nuevo (nombre, dirección, teléfono,
  contacto, notas y color). Opcional: **PIN** por cliente (se guarda solo su huella cifrada;
  5 intentos fallidos = 30 s de espera).
- Dentro del cliente: **En vivo**, **Equipos** y **Cliente** (ficha, estado de la instalación,
  herramientas a un toque: buscar cámaras, agregar equipo, chequeo general, grabación,
  reparar canal del NVR, llamar y abrir la dirección en el mapa).
- Los equipos que ya tenías quedan en un primer cliente llamado **Mis cámaras**.

## Funciones nuevas (1.1)

- **Foto HD con lupa**: en pantalla completa, botón *HD*: foto en la máxima resolución de la
  cámara, zoom de hasta 12× y lupa (mantener presionado). Guardar con fecha/hora, compartir y leer
  patentes.
- **Patentes registradas** (pestaña Inicio → *Patentes*): elige las cámaras que miran la entrada y
  activa el lector. Mientras el cliente está abierto y el teléfono en su red, lee las patentes (ML Kit,
  sin internet) y las guarda **por cliente**, con foto, horas y nombre si es conocida.
- **Resumen del día**: cada movimiento que grabó el NVR (Hikvision/Dahua) con su foto, un gráfico de
  las 24 horas y reproducción de lo grabado (±10/30 s, foto). Si el grabador no marca movimientos,
  muestra el día hora por hora.
- **Comandos de voz**: botón del micrófono: "muéstrame la entrada", "foto del patio", "resumen de la
  bodega", "patentes", "grupo exterior", "mosaico".

## Guía de configuración

Botón **Guía paso a paso** en la pestaña *Inicio* de cada cliente (y el libro arriba en la
lista de clientes). Elige la marca (**Hikvision → Hik-Connect**, **Dahua → DMSS**, o *Otra
marca*: Uniview, Hanwha, Vivotek, Axis, ONVIF) y sigue los pasos desde cero hasta verlas en la
app de la marca. Donde se puede, CamPro lo hace solo: elige/busca el equipo, revisa IP y puerta
de enlace, corrige la hora, deja grabando, **activa Hik-Connect o P2P** (y espera a que quede en
línea) y muestra el **QR con el número de serie** para escanearlo con Hik-Connect o DMSS.
Recuerda en qué paso ibas.

## Qué más hace

- **En vivo:** mosaico estilo NVR con vistas de **1, 4, 9 o 16** cámaras, estado
  de cada cámara (en vivo, conectando, sin conexión) y botón para **reconectar todas**.
- **Mosaico a pantalla completa** en horizontal, con páginas si tienes muchas cámaras.
- **Pantalla completa** por cámara: desliza para pasar a la siguiente, zoom con los
  dedos, HD/SD, sonido, reloj y etiqueta *EN VIVO*.
- **Equipos:** agregar, editar, eliminar y **ordenar** (mantén presionado y arrastra).
- **Buscar en mi red:** encuentra solos los equipos del WiFi (todas las marcas)
  (SADP, búsqueda Dahua, ONVIF y rastreo HTTP). Eliges cuáles, escribes la contraseña
  una vez y la app detecta modelo y cantidad de cámaras de cada NVR.
- **Herramientas del equipo** (Equipos → editar → *Herramientas*):
  - Información: modelo, firmware, serie, IP y MAC.
  - Nombres de cada cámara (se traen solos del NVR), ocultar canales y desactivar el joystick.
  - **Cambiar IP con protecciones:** modo seguro (solo IPs de tu red), revisa que la IP esté
    libre y que el router responda, sugiere una IP libre, guarda un respaldo para volver
    atrás y, si el equipo no responde, lo busca por su MAC (rescate).
  - **Buscar equipo perdido:** si cambió de IP, lo encuentra por su MAC y actualiza la app.
  - Reiniciar el equipo.
- **Foto:** en pantalla completa, el botón de cámara guarda una foto en la galería.
- **Mosaico:** mantén presionada una cámara para renombrarla u ocultarla.
- **Por marca:** en En vivo elige *Todas · Hikvision · Dahua* y, con el botón de secciones,
  míralas separadas por marca o todas juntas (también en Ajustes). Equipos sigue el mismo orden.
- **Grupos:** en Equipos → Grupos crea grupos propios (ej. *Patio*, *Local*) marcando
  varias cámaras a la vez, de cualquier equipo o marca. Toca un grupo para verlo en vivo.
  También desde En vivo: mantén presionada una cámara → *Agregar a un grupo*.
- **Grabación** (Hikvision y Dahua): en Equipos toca el punto ● de un equipo (o Herramientas →
  Grabación). Muestra el disco o la tarjeta SD, permite grabar *Siempre (24/7)*, *Con movimiento*
  o apagarla (todas las cámaras de un toque o una por una), formatea discos nuevos y comprueba
  que haya video guardado de verdad. Sobre cada cámara aparece **● REC** si está grabando.
- **Por red WiFi:** solo se ven los equipos de la red en la que estás; los de otras redes
  (otra casa, el trabajo) quedan *en espera* y no se conectan. Cada equipo se asigna solo a la red
  donde responde (o se elige en el formulario). Los de acceso remoto se ven desde cualquier red.
- **Sin repetidas:** si una cámara se agregó sola y también se ve dentro del NVR, se oculta en
  En vivo (se puede quitar de la app o "mostrar igual"). La búsqueda ya no las agrega dos veces.
- **Chequeo general:** en Equipos (ícono de escudo) revisa de un toque conexión, contraseña, hora,
  grabación y disco de cada equipo, y corrige la hora si está mal.
- **Ajustes:** actualizaciones, color principal a elección, nombres sobre las cámaras
  y calidad del mosaico.
- **Cámaras PTZ:** si una cámara se puede mover, en pantalla completa aparece un
  **joystick** (y botones de zoom si tiene zoom óptico). Al soltarlo, la cámara se detiene.
  Usa el *puerto HTTP* del equipo (normalmente 80).
- Contraseñas en el almacenamiento seguro del teléfono.
- Reconexión automática si se corta el video. Si la contraseña está mal, **no**
  reintenta solo, para que la cámara no bloquee tu usuario.
- El video se pausa cuando sales de la app.

Por ahora funciona **dentro de la red de tu casa** (mismo WiFi que las cámaras).

## Primer uso

1. Toca **Agregar equipo**.
2. Elige la marca y escribe el nombre, la IP (ej. `192.168.1.64`), el usuario y la contraseña.
3. En **Canales** pon `1` si es una cámara sola, o la cantidad de cámaras si es un NVR.
4. Toca **Probar**. Si ves imagen, toca **Guardar**.

## Si una cámara no se ve

- El teléfono tiene que estar **en el mismo WiFi** que las cámaras.
- Prueba en **VLC** la dirección RTSP que muestra el formulario. Si VLC tampoco
  la abre, el problema está en la cámara o en los datos.
- Algunos equipos traen **RTSP desactivado**: actívalo en la página web de la cámara.
- Si usas un usuario que no es `admin`, revisa que tenga permiso de **vista en vivo**.
- Tras varias contraseñas erradas, la cámara **bloquea el usuario** unos 30 minutos.
- Imagen negra o trabada en teléfonos antiguos: cambia el flujo secundario a **H.264**.
- **No aparece el joystick en una PTZ:** revisa el *puerto HTTP* del equipo en la app
  y que el usuario tenga permiso de control PTZ. En NVR Dahua, si se mueve la cámara
  equivocada, avísame: algunos modelos numeran los canales distinto.

---

## Cómo está organizado el código

```
lib/
├── main.dart                 Arranque de la app
├── app.dart                  Configuración general
├── config.dart               Versión y repositorio (los pone GitHub al compilar)
├── theme.dart                ← COLORES Y ESTILO (cámbialos a tu gusto aquí)
├── models/device.dart        Qué datos tiene un equipo
├── models/profile.dart       Cliente (ficha y PIN)
├── brands/
│   ├── brand_adapter.dart    Lo común a todas las marcas
│   ├── hikvision.dart        Todo lo propio de Hikvision
│   ├── dahua.dart            Todo lo propio de Dahua
│   ├── vivotek.dart, axis.dart, hanwha.dart, uniview.dart
│   ├── generic.dart          Otra marca: usa las rutas que informa ONVIF
│   └── brands.dart           Elige el adaptador según la marca
├── onvif/onvif_client.dart   ONVIF: video, PTZ, información y reinicio
├── services/
│   ├── app_store.dart        Guarda equipos y preferencias en el teléfono
│   ├── discovery.dart        Busca equipos en el WiFi (SADP, Dahua, ONVIF, HTTP)
│   ├── auto_setup.dart       Registra equipos encontrados (modelo y canales)
│   ├── camera_http.dart      Conexión con la API de cada equipo (Digest)
│   ├── update_service.dart   Busca, descarga e instala actualizaciones
│   └── camera_status.dart    Cuenta cámaras en vivo / sin conexión
├── screens/                  En vivo, mosaico, pantalla completa, equipos, ajustes
└── widgets/                  Reproductor RTSP, cuadros del mosaico, reloj, etc.

test/                         Pruebas (direcciones RTSP y actualizaciones)
branding/                     Ícono y actividad Android (permiso de búsqueda)
.github/workflows/            Compilación automática del APK
```

La interfaz nunca habla directo con una marca: siempre pasa por `lib/brands/`.
Ahí se va a sumar la configuración (imagen, detección, etc.) para cada marca.

## Compilar en un computador (opcional)

Si algún día quieres compilarla tú mismo, con Flutter instalado:

```
flutter create --org cl.miscamaras --project-name mis_camaras --platforms android,ios app
rm -rf app/lib app/test && cp -r lib test app/
cd app
flutter pub add media_kit media_kit_video media_kit_libs_video shared_preferences flutter_secure_storage http open_filex crypto background_downloader gal path_provider qr_flutter google_mlkit_text_recognition speech_to_text share_plus
flutter run
```

En Android hay que agregar `<uses-permission android:name="android.permission.INTERNET"/>`
en `android/app/src/main/AndroidManifest.xml` para la versión final. En iPhone hay que
agregar `NSLocalNetworkUsageDescription` en `ios/Runner/Info.plist`.

## Próximas versiones

1. Ver las cámaras **desde fuera de casa** con Tailscale o WireGuard, sin abrir puertos.
2. **Información del equipo** (modelo, firmware, estado) vía ISAPI y la API de Dahua.
3. **Configuración**: imagen, video, detección de movimiento, nombre y hora.
4. **Grabaciones** del NVR y **alertas**.
5. Ajustes a tu gusto: ordenar cámaras, grupos, nombres por canal, favoritas.
