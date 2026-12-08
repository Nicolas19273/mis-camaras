import 'package:flutter/material.dart';

import '../models/device.dart';
import '../theme.dart';

/// Dibujo animado que acompaña a un paso.
enum GuideArt { icon, connect, cloud, phone, finish }

/// Lo que CamPro puede hacer o revisar solo en un paso.
enum GuideAction {
  none,

  /// Elegir (o buscar) el equipo que se está configurando.
  pickDevice,

  /// Abrir la página web del equipo (para activarlo y crear la clave).
  openWeb,

  /// Revisar IP y puerta de enlace; cambiarlas.
  network,

  /// Revisar la hora y corregirla.
  clock,

  /// Disco y grabación.
  recording,

  /// Activar la nube (Hik-Connect / P2P) y ver si queda en línea.
  cloud,

  /// Número de serie y QR para agregarlo en la app de la marca.
  addToApp,

  /// Guardar un resumen en las notas del cliente.
  saveNotes,
}

class GuideStep {
  const GuideStep({
    required this.title,
    required this.subtitle,
    required this.icon,
    this.art = GuideArt.icon,
    this.action = GuideAction.none,
    this.instructions = const [],
    this.checks = const [],
    this.tips = const [],
    this.warning,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final GuideArt art;
  final GuideAction action;

  /// Pasos numerados. **texto** se ve en negrita.
  final List<String> instructions;

  /// Lista para marcar ("ya lo hice").
  final List<String> checks;
  final List<String> tips;
  final String? warning;
}

class GuideInfo {
  const GuideInfo({
    required this.id,
    required this.name,
    required this.appName,
    required this.tagline,
    required this.color,
    required this.steps,
    this.brand,
    this.icon = Icons.videocam_rounded,
    this.cloudName = 'la nube',
  });

  final String id;
  final String name;

  /// App oficial de la marca para el celular.
  final String appName;
  final String tagline;
  final Color color;
  final List<GuideStep> steps;

  /// Marca de los equipos que sirven para los pasos automáticos.
  final Brand? brand;
  final IconData icon;

  /// Cómo llama la marca a su acceso por la nube (Hik-Connect, P2P...).
  final String cloudName;
}

// --- Pasos que se repiten entre marcas ------------------------------------------

GuideStep _before({required String app, required String account, List<String> extra = const []}) => GuideStep(
      title: 'Antes de empezar',
      subtitle: 'Ten esto a mano y la instalación sale de una vez.',
      icon: Icons.inventory_2_outlined,
      instructions: [
        'El **equipo** (grabador o cámara), su fuente de poder y, si es grabador, el **disco duro**.',
        'Un **cable de red** hasta el router del cliente, con **internet funcionando**.',
        'Para un grabador: un **monitor** (HDMI o VGA) y un **mouse USB**. Es lo más cómodo la primera vez.',
        'El celular del cliente con la app **$app** instalada. $account',
        'Tu celular conectado al **WiFi del cliente** (el mismo router donde va el equipo).',
        ...extra,
      ],
      checks: [
        'Tengo el equipo, la fuente y el disco',
        'El router tiene internet',
        'La app $app está instalada',
        'Mi celular está en el WiFi del cliente',
      ],
      tips: ['Si vas a varios clientes, crea uno por cliente en CamPro: así sus equipos no se mezclan.'],
    );

GuideStep _connect({required String poeNet}) => GuideStep(
      title: 'Conecta los equipos',
      subtitle: 'Todo cableado y encendido antes de configurar.',
      icon: Icons.cable_rounded,
      art: GuideArt.connect,
      instructions: [
        'Con el equipo **apagado**, instala el disco duro (si es grabador).',
        'Cable de red desde el puerto **LAN** del grabador hasta el **router**.',
        'Cámaras: a los **puertos PoE** del grabador, o a un **switch PoE** conectado al mismo router.',
        'Conecta el **monitor** y el **mouse** al grabador.',
        'Enciende y espera **1 a 2 minutos** a que termine de arrancar.',
      ],
      checks: ['Disco instalado', 'Grabador conectado al router', 'Cámaras conectadas y con luz', 'Encendido y arrancado'],
      tips: [
        'Las cámaras en los puertos PoE del grabador quedan en una red interna ($poeNet). No aparecen en el WiFi y está bien: se ven a través del grabador.',
      ],
    );

GuideStep _pick(String brandName) => GuideStep(
      title: 'Elige el equipo en CamPro',
      subtitle: 'Así CamPro puede revisar y hacer varios pasos por ti.',
      icon: Icons.touch_app_outlined,
      action: GuideAction.pickDevice,
      instructions: [
        'Si ya está en este cliente, **tócalo** en la lista.',
        'Si no, toca **Buscar en la red**: CamPro encuentra los equipos $brandName conectados a este WiFi.',
        'O agrégalo **a mano** con su IP, usuario y la contraseña que creaste.',
      ],
      tips: ['Este paso es opcional: si lo saltas, la guía sigue igual, pero esos pasos los haces tú en el monitor.'],
    );

GuideStep _network({required String menu}) => GuideStep(
      title: 'Red: IP fija, puerta de enlace y DNS',
      subtitle: 'Sin esto el equipo no sale a internet y la app no lo encuentra.',
      icon: Icons.lan_outlined,
      action: GuideAction.network,
      instructions: [
        'Entra a **$menu**.',
        'Pon una **IP fija** de la red del router, fuera del rango que reparte (por ejemplo **192.168.1.200** si el router es 192.168.1.1).',
        'Máscara **255.255.255.0** (la típica).',
        '**Puerta de enlace** = la IP del router (casi siempre termina en **.1**).',
        'DNS preferido **8.8.8.8** y alternativo **1.1.1.1**.',
        'Guarda. Si cambiaste la IP, el equipo puede tardar unos segundos en responder.',
      ],
      checks: ['IP fija puesta', 'Puerta de enlace = router', 'DNS 8.8.8.8 / 1.1.1.1'],
      warning: 'El error más común: puerta de enlace vacía o equivocada. El video local funciona, pero la app del celular dice "fuera de línea".',
    );

GuideStep _clock({required String menu}) => GuideStep(
      title: 'Fecha y hora',
      subtitle: 'Grabaciones con la hora correcta y búsquedas que sí encuentran.',
      icon: Icons.schedule_rounded,
      action: GuideAction.clock,
      instructions: [
        'Entra a **$menu**.',
        'Zona horaria **GMT-04:00 Santiago** (en Chile continental) y el **horario de verano** según la época del año.',
        'Activa **NTP** (sincronizar por internet) con **pool.ntp.org** o **time.windows.com**, cada 60 minutos.',
        'Revisa que la hora del monitor coincida con la del celular.',
      ],
      checks: ['Zona horaria correcta', 'NTP activado', 'La hora coincide'],
    );

GuideStep _recording({required String disk, required String schedule, required String overwrite}) => GuideStep(
      title: 'Disco duro y grabación',
      subtitle: 'Que grabe todo el día y sobrescriba lo más antiguo.',
      icon: Icons.storage_rounded,
      action: GuideAction.recording,
      instructions: [
        '**$disk**: el disco debe decir **Normal**. Si es nuevo, **inicialízalo/formatéalo** (borra todo lo que tenga).',
        '**$schedule**: grabación **continua 24 horas, todos los días**, para todas las cámaras (o por movimiento si el cliente lo prefiere).',
        '**$overwrite**: activado, para que cuando se llene grabe encima de lo más antiguo.',
        'Vuelve a la vista en vivo: cada cámara debe mostrar el ícono de **grabando**.',
      ],
      checks: ['Disco en estado Normal', 'Grabación 24/7 en todas las cámaras', 'Sobrescribir activado'],
      tips: ['Con CamPro puedes dejarlo grabando con un toque y revisarlo después en "Chequeo general".'],
    );

GuideStep _test(String app) => GuideStep(
      title: 'Prueba desde fuera',
      subtitle: 'La prueba de verdad: sin el WiFi del cliente.',
      icon: Icons.signal_cellular_alt_rounded,
      art: GuideArt.phone,
      instructions: [
        'En el celular del cliente **apaga el WiFi** y usa **datos móviles**.',
        'Abre **$app**: todas las cámaras deben verse **en vivo**.',
        'Abre la **reproducción** y busca algo grabado hace unos minutos.',
        'Prueba cambiar entre calidad **alta y baja** (en datos móviles conviene la baja).',
      ],
      checks: ['Se ve en vivo con datos móviles', 'La reproducción funciona', 'Todas las cámaras aparecen'],
    );

GuideStep _finish(String app) => GuideStep(
      title: '¡Listo para entregar!',
      subtitle: 'El cliente ya puede ver sus cámaras en $app.',
      icon: Icons.celebration_rounded,
      art: GuideArt.finish,
      action: GuideAction.saveNotes,
      instructions: [
        'Enséñale al cliente a abrir **$app**, ver en vivo y buscar grabaciones.',
        'Déjale anotados el usuario y dónde quedó el grabador (la clave, en un lugar seguro).',
        'Guarda el resumen en la ficha del cliente con el botón de arriba.',
      ],
    );

// --- Hikvision ---------------------------------------------------------------------

final hikvisionGuide = GuideInfo(
  id: 'hikvision',
  name: 'Hikvision',
  appName: 'Hik-Connect',
  tagline: 'De cero a verlo en Hik-Connect',
  color: AppColors.hikvision,
  brand: Brand.hikvision,
  cloudName: 'Hik-Connect',
  steps: [
    _before(
      app: 'Hik-Connect',
      account: 'Crea la cuenta con el **correo o teléfono del cliente** y la región **Chile**: el dueño debe ser el cliente.',
    ),
    _connect(poeNet: '192.168.254.x'),
    const GuideStep(
      title: 'Activa el equipo y crea la clave',
      subtitle: 'Los Hikvision nuevos vienen "inactivos": sin contraseña.',
      icon: Icons.lock_outline_rounded,
      action: GuideAction.openWeb,
      instructions: [
        'En el **monitor**: al encender aparece el asistente que pide **crear la contraseña** del usuario **admin**.',
        'Sin monitor: abre la **página web** del equipo (botón de arriba). Las cámaras Hikvision nuevas suelen estar en **192.168.1.64**.',
        'Clave fuerte: **8 a 16 caracteres** mezclando mayúsculas, minúsculas, números y símbolos.',
        'Configura el **correo** o las **preguntas de seguridad** para poder recuperar la clave (y el patrón de desbloqueo si lo pide).',
        'Si el asistente lo ofrece, usa **la misma clave para activar las cámaras** conectadas al grabador.',
      ],
      checks: ['Clave de admin creada', 'Correo o preguntas de recuperación listos', 'Cámaras activadas'],
      warning: 'Anota la clave en un lugar seguro. Sin ella, recuperar el equipo es lento.',
    ),
    _pick('Hikvision'),
    _network(menu: 'Sistema → Red → TCP/IP (en equipos antiguos: Configuración → Red → General)'),
    _clock(menu: 'Sistema → General → Hora (o Configuración → General)'),
    _recording(
      disk: 'Almacenamiento → Dispositivo de almacenamiento',
      schedule: 'Almacenamiento → Programación de grabación',
      overwrite: 'Almacenamiento → Avanzado → Sobrescribir',
    ),
    const GuideStep(
      title: 'Activa Hik-Connect en el equipo',
      subtitle: 'Es lo que permite verlo desde cualquier lugar, sin abrir puertos.',
      icon: Icons.cloud_outlined,
      art: GuideArt.cloud,
      action: GuideAction.cloud,
      instructions: [
        'Entra a **Sistema → Red → Avanzado → Acceso a plataforma** (en equipos antiguos: Configuración → Red → Acceso a plataforma).',
        'Modo de acceso: **Hik-Connect**. Marca **Habilitar** y acepta los términos del servicio.',
        'Crea el **código de verificación**: letras y números (CamPro te propone uno de 8). Distingue mayúsculas. **Anótalo**: la app lo pide al agregar el equipo.',
        'Espera 1 a 2 minutos: el estado debe decir **En línea**.',
      ],
      checks: ['Hik-Connect habilitado', 'Código de verificación anotado', 'Estado: En línea'],
      tips: [
        'Si queda "Fuera de línea": revisa la puerta de enlace y el DNS (paso de Red) y que el router tenga internet.',
        'En una instalación con grabador, basta con activarlo en el grabador: las cámaras se ven a través de él.',
      ],
    ),
    const GuideStep(
      title: 'Agrégalo en Hik-Connect',
      subtitle: 'En el celular del cliente, con su cuenta.',
      icon: Icons.qr_code_scanner_rounded,
      art: GuideArt.phone,
      action: GuideAction.addToApp,
      instructions: [
        'Abre **Hik-Connect** e inicia sesión con la cuenta del cliente.',
        'Toca **+** (arriba a la derecha) → **Escanear código QR**.',
        'Escanea el QR de la **etiqueta** del equipo, el del menú **Acceso a plataforma**, o el que muestra **CamPro** aquí arriba.',
        'Si no lee el QR: **Agregar manualmente** y escribe el **número de serie de 9 caracteres** (en mayúsculas).',
        'Escribe el **código de verificación** y toca **Agregar**.',
        'Ponle un nombre claro, por ejemplo "Casa Pérez – Grabador".',
      ],
      checks: ['Equipo agregado en Hik-Connect', 'Se ven las cámaras en la app'],
      tips: ['El QR de CamPro lleva solo el número de serie: Hik-Connect abre el agregado manual con el número ya puesto.'],
    ),
    _test('Hik-Connect'),
    const GuideStep(
      title: 'Entrega al cliente',
      subtitle: 'Que el dueño de la cuenta sea él, no tú.',
      icon: Icons.handshake_outlined,
      instructions: [
        'Si agregaste el equipo con **tu** cuenta: en Hik-Connect toca el equipo → **Compartir** → escribe la cuenta del cliente y elige los permisos.',
        'Mejor aún: agrégalo directamente con la **cuenta del cliente** y que él te comparta acceso si necesitas mantención.',
        'Activa las **notificaciones** solo después de probar el video, y explícale cómo apagarlas.',
      ],
      checks: ['La cuenta dueña es la del cliente', 'Compartido con quien corresponda'],
      tips: ['Para mantención a distancia de varios clientes, Hikvision tiene la app para instaladores Hik-Partner Pro.'],
    ),
    _finish('Hik-Connect'),
  ],
);

// --- Dahua -------------------------------------------------------------------------

final dahuaGuide = GuideInfo(
  id: 'dahua',
  name: 'Dahua',
  appName: 'DMSS',
  tagline: 'De cero a verlo en DMSS',
  color: AppColors.dahua,
  brand: Brand.dahua,
  cloudName: 'P2P',
  steps: [
    _before(
      app: 'DMSS',
      account: 'Con una **cuenta** (del cliente) puedes compartir el equipo y recibir notificaciones; sin cuenta también funciona.',
    ),
    _connect(poeNet: '10.1.1.x'),
    const GuideStep(
      title: 'Inicializa el equipo y crea la clave',
      subtitle: 'Los Dahua nuevos vienen "sin inicializar": sin contraseña.',
      icon: Icons.lock_outline_rounded,
      action: GuideAction.openWeb,
      instructions: [
        'En el **monitor**: al encender aparece el asistente de **inicialización** para crear la clave del usuario **admin**.',
        'Sin monitor: abre la **página web** del equipo (botón de arriba). Los Dahua nuevos suelen estar en **192.168.1.108**.',
        'Clave de **8 a 32 caracteres** con al menos dos tipos: letras, números y símbolos.',
        'Pon un **correo** de recuperación (y el patrón de desbloqueo si lo pide).',
        'Si lo ofrece, **inicializa las cámaras** con la misma clave.',
      ],
      checks: ['Clave de admin creada', 'Correo de recuperación puesto', 'Cámaras inicializadas'],
      warning: 'Anota la clave en un lugar seguro. Sin ella, recuperar el equipo es lento.',
    ),
    _pick('Dahua'),
    _network(menu: 'Menú principal → Red → TCP/IP'),
    _clock(menu: 'Menú principal → Sistema → General → Fecha y hora'),
    _recording(
      disk: 'Menú principal → Almacenamiento → Disco (Administrador de discos)',
      schedule: 'Almacenamiento → Programación → Grabación (tipo Regular / General)',
      overwrite: 'Almacenamiento → Básico → Disco lleno: Sobrescribir',
    ),
    const GuideStep(
      title: 'Activa P2P en el equipo',
      subtitle: 'Es lo que permite verlo desde cualquier lugar, sin abrir puertos.',
      icon: Icons.cloud_outlined,
      art: GuideArt.cloud,
      action: GuideAction.cloud,
      instructions: [
        'Entra a **Menú principal → Red → P2P** (en algunos modelos: Red → Acceso a plataforma).',
        'Marca **Habilitar** y guarda.',
        'Espera 1 a 2 minutos: el **estado** debe decir **En línea**. Ahí mismo está el **QR con el número de serie (SN)**.',
      ],
      checks: ['P2P habilitado', 'Estado: En línea'],
      tips: [
        'Si queda "Fuera de línea": revisa la puerta de enlace y el DNS (paso de Red), que el router tenga internet y reinicia el equipo.',
        'En una instalación con grabador, basta con activarlo en el grabador.',
      ],
    ),
    const GuideStep(
      title: 'Agrégalo en DMSS',
      subtitle: 'En el celular del cliente.',
      icon: Icons.qr_code_scanner_rounded,
      art: GuideArt.phone,
      action: GuideAction.addToApp,
      instructions: [
        'Abre **DMSS** y toca **+** (arriba a la derecha) → **SN/Escanear**.',
        'Escanea el QR del menú **P2P**, el de la **etiqueta** del equipo, o el que muestra **CamPro** aquí arriba.',
        'Si no lee el QR: **Ingresar SN manualmente** y escribe el número de serie.',
        'Elige el tipo: **NVR** (o **XVR** / **Cámara** según el equipo).',
        'Pon un **nombre**, usuario **admin** y la **contraseña** del equipo → **Guardar**.',
        'El equipo debe aparecer **En línea** y mostrar las cámaras.',
      ],
      checks: ['Equipo agregado en DMSS', 'Se ven las cámaras en la app'],
    ),
    _test('DMSS'),
    const GuideStep(
      title: 'Entrega al cliente',
      subtitle: 'Que el dueño de la cuenta sea él, no tú.',
      icon: Icons.handshake_outlined,
      instructions: [
        'Si usan cuenta: agrégalo con la **cuenta del cliente** y comparte desde ahí con su familia o con quien corresponda (**Compartir dispositivo**).',
        'Sin cuenta: instala DMSS en cada celular y agrégalo con el QR en cada uno.',
        'Activa las **notificaciones** solo después de probar el video.',
      ],
      checks: ['El cliente puede entrar solo', 'Compartido con quien corresponda'],
    ),
    _finish('DMSS'),
  ],
);

// --- Otras marcas -------------------------------------------------------------------

GuideStep _plainPassword(String extra) => GuideStep(
      title: 'Crea la clave del equipo',
      subtitle: 'Los equipos nuevos piden una contraseña la primera vez.',
      icon: Icons.lock_outline_rounded,
      action: GuideAction.openWeb,
      instructions: [
        'En el **monitor** del grabador, o en la **página web** del equipo (botón de arriba), crea la clave del administrador.',
        'Clave fuerte: al menos **8 caracteres** mezclando letras, números y símbolos.',
        'Configura cómo **recuperarla** (correo o preguntas) si el equipo lo permite.',
        extra,
      ],
      checks: ['Clave creada y anotada'],
    );

final univiewGuide = GuideInfo(
  id: 'uniview',
  name: 'Uniview',
  appName: 'EZView',
  tagline: 'Verlo en EZView con EZCloud',
  color: AppColors.uniview,
  brand: Brand.uniview,
  cloudName: 'EZCloud',
  steps: [
    _before(app: 'EZView', account: 'Con una cuenta **EZCloud** del cliente puedes compartir el equipo; también se puede agregar sin cuenta.'),
    _connect(poeNet: 'red interna del grabador'),
    _plainPassword('Si el asistente lo ofrece, usa la misma clave para las cámaras.'),
    _pick('Uniview'),
    _network(menu: 'Menú → Sistema → Red → TCP/IP'),
    _clock(menu: 'Menú → Sistema → Hora'),
    _recording(disk: 'Menú → Almacenamiento → Disco duro', schedule: 'Menú → Almacenamiento → Grabación', overwrite: 'Almacenamiento → Avanzado → Sobrescribir'),
    const GuideStep(
      title: 'Activa EZCloud',
      subtitle: 'También puede llamarse "My Cloud" o "P2P".',
      icon: Icons.cloud_outlined,
      art: GuideArt.cloud,
      instructions: [
        'Entra a **Menú → Sistema → Red → EZCloud**.',
        'Marca **Habilitar EZCloud** y guarda.',
        'Espera a que el estado diga **En línea**. Ahí aparece el **QR** del equipo.',
      ],
      checks: ['EZCloud habilitado', 'Estado: En línea'],
    ),
    const GuideStep(
      title: 'Agrégalo en EZView',
      subtitle: 'En el celular del cliente.',
      icon: Icons.qr_code_scanner_rounded,
      art: GuideArt.phone,
      instructions: [
        'Abre **EZView** → menú **☰** → **Dispositivos** → **Agregar** → **Escanear**.',
        'Escanea el QR del menú **EZCloud** del equipo (o el de su etiqueta).',
        'Escribe usuario y contraseña del equipo y guarda.',
        'Con cuenta EZCloud iniciada, el equipo queda en la nube y se puede **compartir**.',
      ],
      checks: ['Equipo agregado en EZView', 'Se ven las cámaras'],
    ),
    _test('EZView'),
    _finish('EZView'),
  ],
);

final hanwhaGuide = GuideInfo(
  id: 'hanwha',
  name: 'Hanwha (Wisenet)',
  appName: 'Wisenet Mobile',
  tagline: 'Verlo en Wisenet Mobile con P2P',
  color: AppColors.hanwha,
  brand: Brand.hanwha,
  cloudName: 'P2P',
  steps: [
    _before(app: 'Wisenet Mobile', account: ''),
    _connect(poeNet: 'red interna del grabador'),
    _plainPassword('Usa un usuario administrador: la app lo pide al agregar el equipo.'),
    _pick('Hanwha'),
    _network(menu: 'Red → Interfaz (IP)'),
    _clock(menu: 'Sistema → Fecha/Hora/Idioma'),
    _recording(disk: 'Dispositivo → Almacenamiento', schedule: 'Grabación → Programación', overwrite: 'Dispositivo → Almacenamiento → Sobrescribir'),
    const GuideStep(
      title: 'Activa P2P',
      subtitle: 'Para verlo desde cualquier lugar con Wisenet Mobile.',
      icon: Icons.cloud_outlined,
      art: GuideArt.cloud,
      instructions: [
        'En el grabador entra a **Red → DDNS & P2P** (o **Red → P2P**).',
        'Marca **Habilitar P2P** y guarda.',
        'Ahí aparecen el **QR** y el **UID** (20 caracteres) del equipo.',
      ],
      checks: ['P2P habilitado'],
      tips: ['P2P de Hanwha sirve solo para la app Wisenet Mobile (no para ver desde un PC).'],
    ),
    const GuideStep(
      title: 'Agrégalo en Wisenet Mobile',
      subtitle: 'En el celular del cliente.',
      icon: Icons.qr_code_scanner_rounded,
      art: GuideArt.phone,
      instructions: [
        'Abre **Wisenet Mobile** → **Dispositivo** → **+** → **QR**.',
        'Escanea el QR del menú P2P del grabador (o el de su etiqueta).',
        'Escribe un **nombre**, el **ID** y la **contraseña** del grabador → **OK**.',
        'Sin cámara para escanear: **Configuración manual**, tipo **UID** y escribe los 20 caracteres.',
      ],
      checks: ['Equipo agregado', 'Se ven las cámaras'],
      tips: ['Para recibir notificaciones, agrégalo con el QR (el agregado manual no las trae).'],
    ),
    _test('Wisenet Mobile'),
    _finish('Wisenet Mobile'),
  ],
);

final vivotekGuide = GuideInfo(
  id: 'vivotek',
  name: 'Vivotek',
  appName: 'iViewer',
  tagline: 'Verlo en iViewer (y VIVOCloud)',
  color: AppColors.vivotek,
  brand: Brand.vivotek,
  cloudName: 'VIVOCloud',
  steps: [
    _before(app: 'iViewer', account: 'Para verlo desde fuera sin abrir puertos, también la app **VIVOCloud** con una cuenta.'),
    _connect(poeNet: 'red interna del grabador'),
    _plainPassword('Las cámaras Vivotek suelen pedir la clave del usuario root la primera vez.'),
    _pick('Vivotek'),
    _network(menu: 'la página web → Configuración → Red'),
    _clock(menu: 'la página web → Sistema → Fecha y hora'),
    _recording(disk: 'Grabador o tarjeta SD → Almacenamiento', schedule: 'Grabación → Programación', overwrite: 'Almacenamiento → Reciclar/Sobrescribir'),
    const GuideStep(
      title: 'Agrégalo en iViewer',
      subtitle: 'En el celular del cliente, conectado a su WiFi.',
      icon: Icons.qr_code_scanner_rounded,
      art: GuideArt.phone,
      instructions: [
        'Abre **iViewer** → **+** → busca en la **red local (LAN)** o escribe la **IP**, el puerto, usuario y contraseña.',
        'Con grabador Vivotek (ND/NR), agrega el **grabador**: trae todas las cámaras y la reproducción.',
        'Para verlo desde fuera **sin abrir puertos**: registra el equipo en la app **VIVOCloud** con la cuenta del cliente (si el modelo es compatible).',
      ],
      checks: ['Se ve en iViewer en el WiFi del cliente', 'Acceso desde fuera resuelto (VIVOCloud o VPN)'],
    ),
    _test('iViewer o VIVOCloud'),
    _finish('iViewer'),
  ],
);

final axisGuide = GuideInfo(
  id: 'axis',
  name: 'Axis',
  appName: 'AXIS Camera Station Edge',
  tagline: 'Con la app de Axis (antes AXIS Companion)',
  color: AppColors.axis,
  brand: Brand.axis,
  cloudName: 'acceso remoto seguro',
  steps: [
    _before(
      app: 'AXIS Camera Station Edge',
      account: 'Necesitas una cuenta **MyAxis** y, una sola vez, el programa de Axis para **Windows**.',
      extra: ['Las cámaras Axis graban en su **tarjeta SD** (o en un grabador Axis).'],
    ),
    _connect(poeNet: 'la red del switch'),
    _plainPassword('Las cámaras Axis nuevas piden crear el usuario root la primera vez.'),
    _pick('Axis'),
    _network(menu: 'la página web → Sistema → Red'),
    _clock(menu: 'la página web → Sistema → Fecha y hora'),
    const GuideStep(
      title: 'Crea el sitio desde el PC',
      subtitle: 'Se hace una vez, en un PC conectado a la misma red.',
      icon: Icons.computer_rounded,
      art: GuideArt.cloud,
      instructions: [
        'Descarga el programa de **Axis** para Windows desde axis.com (AXIS Camera Station Edge, antes AXIS Companion).',
        'Inicia sesión con la cuenta **MyAxis** y crea un **sitio** para el cliente.',
        'Agrega las cámaras que aparecen en la red y elige dónde graban (tarjeta SD o grabador).',
        'El **acceso remoto seguro** se configura solo: no hay que abrir puertos.',
      ],
      checks: ['Sitio creado', 'Cámaras agregadas y grabando'],
    ),
    const GuideStep(
      title: 'Ábrelo en el celular',
      subtitle: 'Con la misma cuenta, desde cualquier lugar.',
      icon: Icons.phone_iphone_rounded,
      art: GuideArt.phone,
      instructions: [
        'Instala **AXIS Camera Station Edge** en el celular del cliente.',
        'Inicia sesión con la cuenta MyAxis del sitio (o invita al cliente al sitio con su correo).',
        'Abre el sitio: deben verse las cámaras en vivo y las grabaciones.',
      ],
      checks: ['El sitio aparece en la app', 'Se ven las cámaras'],
    ),
    _test('la app de Axis'),
    _finish('la app de Axis'),
  ],
);

final onvifGuide = GuideInfo(
  id: 'onvif',
  name: 'Otra marca (ONVIF)',
  appName: 'la app del grabador',
  tagline: 'Sumarla a un grabador y verla en su app',
  color: AppColors.onvif,
  brand: Brand.onvif,
  cloudName: 'la nube del grabador',
  steps: [
    const GuideStep(
      title: 'Cómo funciona',
      subtitle: 'Cámaras de otras marcas en un grabador Hikvision o Dahua.',
      icon: Icons.hub_outlined,
      art: GuideArt.connect,
      instructions: [
        'Casi todas las cámaras hablan **ONVIF**: un idioma común para agregarlas a cualquier grabador.',
        'La agregas al **grabador** (Hikvision, Dahua u otro) y se ve en la **app del grabador** (Hik-Connect, DMSS…).',
        'Para dejar la app lista, después sigue la **guía de la marca del grabador**.',
      ],
    ),
    _plainPassword('Después busca en la web de la cámara la sección **ONVIF**.'),
    const GuideStep(
      title: 'Activa ONVIF en la cámara',
      subtitle: 'Algunas marcas lo traen apagado o con otro usuario.',
      icon: Icons.settings_input_antenna_rounded,
      action: GuideAction.openWeb,
      instructions: [
        'En la **página web** de la cámara busca **Red → ONVIF** (o Integración / Protocolos).',
        '**Habilita ONVIF** y, si lo pide, crea un **usuario ONVIF** con clave (a veces es distinto del admin).',
        'Anota el **puerto** (normalmente **80**).',
      ],
      checks: ['ONVIF habilitado', 'Usuario ONVIF creado (si lo pide)'],
    ),
    _pick('de esta marca'),
    _network(menu: 'la página web → Red'),
    _clock(menu: 'la página web → Sistema → Hora'),
    const GuideStep(
      title: 'Agrégala al grabador',
      subtitle: 'Desde el monitor del grabador.',
      icon: Icons.add_to_queue_rounded,
      instructions: [
        'En el grabador entra a **Cámara → Cámara IP** (Hikvision) o **Cámara → Lista de cámaras** (Dahua).',
        'Toca **Buscar**: si aparece, selecciónala y **Agregar**.',
        'Si no aparece: **Agregar manual**, protocolo **ONVIF**, la **IP** de la cámara, puerto **80**, usuario y clave ONVIF.',
        'El canal debe quedar **en línea** con imagen.',
      ],
      checks: ['Cámara en línea en el grabador', 'Se ve la imagen'],
      tips: ['Si queda con imagen negra, prueba bajar la resolución o cambiar el códec a H.264 en la cámara.'],
    ),
    const GuideStep(
      title: 'Sigue con la guía del grabador',
      subtitle: 'Hik-Connect o DMSS se configuran en el grabador.',
      icon: Icons.alt_route_rounded,
      art: GuideArt.cloud,
      instructions: [
        'Vuelve al menú de guías y abre la de **Hikvision** o **Dahua** según el grabador.',
        'Haz los pasos de **disco, grabación, nube y app**: la cámara ONVIF aparece junto a las demás.',
      ],
    ),
    _finish('la app del grabador'),
  ],
);

final otherGuides = [univiewGuide, hanwhaGuide, vivotekGuide, axisGuide, onvifGuide];
