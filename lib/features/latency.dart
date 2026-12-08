/// Atraso del video en vivo: cómo medirlo y cómo ponerse al día.
///
/// Un reproductor de video muestra los cuadros a velocidad normal. Si en algún
/// momento se queda atrás (el teléfono se ocupó, la red se trabó un segundo, o
/// al conectar llegó video de golpe), sigue mostrando a velocidad normal y
/// ese atraso queda para siempre: se va sumando hasta ver lo de hace 10 o 15 s.
///
/// Aquí se mide de dos formas, y vale la mayor:
/// - [CatchUp.cache]: video que ya llegó al teléfono y todavía no se muestra.
/// - [CatchUp.drift]: cuánto se ha retrasado la reproducción respecto del
///   reloj desde el momento más al día que se ha visto (cubre las pausas por
///   red, cuando el video ni siquiera alcanzó a llegar).
/// Y se corrige así:
/// - Atraso chico: se reproduce un poco más rápido hasta alcanzar el vivo.
/// - Mucho video ya recibido esperando: se salta hasta lo último ([jumpBy]).
/// - Atraso grande que no baja: se reconecta (vuelve al vivo al tiro).
/// - Se deja un colchón chico (~0,2 s) para que la imagen vaya fluida aunque
///   la red entregue los cuadros a tirones.
/// - Si hay que corregir muy seguido, [strugglingAt] avisa que esa calidad es
///   muy pesada para este teléfono o esta red (conviene pasar a SD).
library;

enum CatchUpAction { none, jump, reconnect }

class CatchUp {
  CatchUp({
    this.speedUpAt = 0.6,
    this.calmAt = 0.35,
    this.cushionLow = 0.1,
    this.cushionHigh = 0.22,
    this.jumpAt = 1.5,
    this.minJumpGapMs = 6000,
    this.reconnectAt = 2.5,
    this.reconnectAfterMs = 3000,
    this.hardLimit = 8.0,
    this.minGapMs = 12000,
    this.warmupMs = 1200,
  });

  /// Desde cuántos segundos de atraso se acelera.
  final double speedUpAt;

  /// Bajo cuántos segundos se deja de acelerar.
  final double calmAt;

  /// Colchón: con menos de [cushionLow] s esperando se va apenas más lento
  /// (3 %, no se nota) hasta juntar [cushionHigh] s.
  final double cushionLow;
  final double cushionHigh;

  /// Con tanto video ya recibido y sin mostrar (s), se salta hasta lo último.
  final double jumpAt;
  final int minJumpGapMs;

  /// Atraso que, si dura más de [reconnectAfterMs], lleva a reconectar.
  final double reconnectAt;
  final int reconnectAfterMs;

  /// Atraso que lleva a reconectar de inmediato.
  final double hardLimit;

  /// Tiempo mínimo entre reconexiones.
  final int minGapMs;

  /// Al empezar, los primeros cuadros no cuentan para la referencia.
  final int warmupMs;

  /// Velocidad a la que debe ir el reproductor.
  double speed = 1.0;

  /// Video que ya llegó y espera (s).
  double cache = 0;

  /// Retraso acumulado respecto del momento más al día (s).
  double drift = 0;

  /// Atraso estimado (s).
  double get lag => cache > drift ? cache : drift;

  /// Atraso más alto visto desde el último [reset].
  double worst = 0;

  /// Cuánto saltar adelante (s) cuando la respuesta es [CatchUpAction.jump].
  double jumpBy = 0;

  int jumps = 0;
  int reconnects = 0;
  int? _lastJump;
  int? _lastReconnect;

  /// Correcciones recientes (saltos y reconexiones), para [strugglingAt].
  final _fixes = <int>[];
  final _reconnectTimes = <int>[];

  double? _best;
  double? _lastPos;
  int? _lastNow;
  int? _startMs;
  int? _overSince;
  double _pendingJump = 0;
  bool _cacheSeen = false;

  /// Hubo que corregir 3 veces en 45 s, o reconectar 2 veces en 2 minutos:
  /// el teléfono o la red no dan para esta calidad.
  bool strugglingAt(int nowMs) =>
      _fixes.where((t) => nowMs - t <= 45000).length >= 3 ||
      _reconnectTimes.where((t) => nowMs - t <= 120000).length >= 2;

  /// Empieza a medir de nuevo (al conectar o reconectar).
  void reset() {
    _best = null;
    _lastPos = null;
    _lastNow = null;
    _startMs = null;
    _overSince = null;
    _pendingJump = 0;
    speed = 1.0;
    cache = 0;
    drift = 0;
    worst = 0;
  }

  void _note(List<int> list, int nowMs) {
    list.add(nowMs);
    list.removeWhere((t) => nowMs - t > 600000);
  }

  /// Nueva medición: [nowMs] reloj del teléfono, [posS] posición del video,
  /// [cacheS] video ya recibido y sin mostrar (0 si no se sabe).
  CatchUpAction update({required int nowMs, required double posS, double cacheS = 0}) {
    cache = cacheS.isFinite && cacheS > 0 ? cacheS : 0;
    if (cache > 0.02) _cacheSeen = true;

    // Salto en la posición (la cámara reinició su reloj, o se reconectó): de nuevo.
    // Los saltos que pidió este mismo vigilante no cuentan.
    final lastPos = _lastPos, lastNow = _lastNow;
    if (lastPos != null && lastNow != null) {
      final wall = (nowMs - lastNow) / 1000;
      final step = posS - lastPos;
      if (step < -0.5 || step > wall * 2 + 2 + _pendingJump) {
        _best = null;
        _startMs = nowMs;
      }
      if (step > wall * 2) _pendingJump = 0;
      // La referencia sube muy de a poco (1 ms por segundo): así una pequeña
      // diferencia entre el reloj de la cámara y el del teléfono no se
      // confunde con atraso con las horas.
      if (_best != null && wall > 0) _best = _best! + wall * 0.001;
    }
    _lastPos = posS;
    _lastNow = nowMs;
    _startMs ??= nowMs;

    final d = nowMs / 1000 - posS;
    if (nowMs - _startMs! >= warmupMs) {
      if (_best == null || d < _best!) _best = d;
      drift = d - _best!;
    } else {
      drift = 0;
    }

    final total = lag;
    if (total > worst) worst = total;

    // Velocidad: más rápido si va atrasado; normal cuando alcanza; y apenas
    // más lento si no queda nada de colchón.
    if (total > speedUpAt) {
      speed = total > 1.2 ? 1.5 : 1.25;
    } else if (speed > 1 && total < calmAt) {
      speed = 1.0;
    } else if (speed <= 1) {
      // Solo si se sabe cuánto video espera (si no, ir más lento solo atrasaría).
      final canCushion = _cacheSeen && drift < cushionHigh + 0.1;
      if (canCushion && cache < cushionLow && total < calmAt) {
        speed = 0.97;
      } else if (cache >= cushionHigh || !canCushion) {
        speed = 1.0;
      }
    }

    // Mucho video esperando en el teléfono: saltar a lo último (sin reconectar).
    if (cache > jumpAt && (_lastJump == null || nowMs - _lastJump! >= minJumpGapMs)) {
      _lastJump = nowMs;
      jumps++;
      jumpBy = cache - 0.25;
      _pendingJump = jumpBy;
      _overSince = null;
      _note(_fixes, nowMs);
      return CatchUpAction.jump;
    }

    // Reconectar si el atraso es grande y no baja.
    if (total > reconnectAt) {
      _overSince ??= nowMs;
    } else {
      _overSince = null;
    }
    final canReconnect = _lastReconnect == null || nowMs - _lastReconnect! >= minGapMs;
    final tooLong = _overSince != null && nowMs - _overSince! >= reconnectAfterMs;
    if (canReconnect && (total > hardLimit || tooLong)) {
      reconnects++;
      _lastReconnect = nowMs;
      _note(_reconnectTimes, nowMs);
      _note(_fixes, nowMs);
      reset();
      return CatchUpAction.reconnect;
    }
    return CatchUpAction.none;
  }
}
