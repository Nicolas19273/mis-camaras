/// Atraso del video en vivo: cómo medirlo y cómo ponerse al día.
///
/// Un reproductor de video muestra los cuadros a velocidad normal. Si en algún
/// momento se queda atrás (el teléfono se ocupó, la red se trabó un segundo, o
/// al conectar llegó video de golpe), sigue mostrando a velocidad normal y
/// ese atraso queda para siempre: se va sumando hasta ver lo de hace 10 o 15 s.
///
/// Aquí se mide de dos formas:
/// - [CatchUp.cache]: video que ya llegó al teléfono y todavía no se muestra.
/// - [CatchUp.drift]: cuánto se ha retrasado la reproducción respecto del
///   reloj desde el momento más al día que se ha visto (cubre las pausas por
///   red, cuando el video ni siquiera alcanzó a llegar).
/// Y se corrige así:
/// - Atraso chico: se reproduce un poco más rápido hasta alcanzar el vivo.
/// - Mucho video ya recibido esperando: se salta hasta lo último ([jumpBy]).
/// - Atraso grande o que no baja: se reconecta (vuelve al vivo al tiro).
/// - Si hay que reconectar seguido, [struggling] avisa que esa calidad es muy
///   pesada para este teléfono o esta red (conviene pasar a SD).
library;

enum CatchUpAction { none, jump, reconnect }

class CatchUp {
  CatchUp({
    this.speedUpAt = 0.45,
    this.calmAt = 0.15,
    this.reconnectAt = 2.5,
    this.reconnectAfterMs = 2500,
    this.hardLimit = 6.0,
    this.minGapMs = 12000,
    this.warmupMs = 1200,
    this.jumpAt = 1.5,
    this.minJumpGapMs = 8000,
  });

  /// Con tanto video ya recibido y sin mostrar (s), se salta hasta lo último.
  final double jumpAt;
  final int minJumpGapMs;

  /// Cuánto saltar adelante (s) cuando la respuesta es [CatchUpAction.jump].
  double jumpBy = 0;
  int jumps = 0;
  int? _lastJump;

  /// Desde cuántos segundos de atraso se acelera.
  final double speedUpAt;

  /// Bajo cuántos segundos se vuelve a velocidad normal.
  final double calmAt;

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

  /// Atraso total estimado (s).
  double get lag => cache + drift;

  /// Atraso más alto visto desde el último [reset].
  double worst = 0;

  int reconnects = 0;
  final _reconnectTimes = <int>[];

  double? _best;
  double? _lastPos;
  int? _lastNow;
  int? _startMs;
  int? _overSince;

  /// Hubo que reconectar 2 veces o más en los últimos 2 minutos.
  bool strugglingAt(int nowMs) => _reconnectTimes.where((t) => nowMs - t < 120000).length >= 2;

  /// Empieza a medir de nuevo (al conectar o reconectar).
  void reset() {
    _best = null;
    _lastPos = null;
    _lastNow = null;
    _startMs = null;
    _overSince = null;
    speed = 1.0;
    cache = 0;
    drift = 0;
    worst = 0;
  }

  /// Nueva medición: [nowMs] reloj del teléfono, [posS] posición del video,
  /// [cacheS] video ya recibido y sin mostrar (0 si no se sabe).
  CatchUpAction update({required int nowMs, required double posS, double cacheS = 0}) {
    cache = cacheS.isFinite && cacheS > 0 ? cacheS : 0;

    // Salto en la posición (la cámara reinició su reloj, o se reconectó): de nuevo.
    final lastPos = _lastPos, lastNow = _lastNow;
    if (lastPos != null && lastNow != null) {
      final wall = (nowMs - lastNow) / 1000;
      final step = posS - lastPos;
      if (step < -0.5 || step > wall * 2 + 2) {
        _best = null;
        _startMs = nowMs;
      }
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

    // Velocidad: un poco más rápido si va atrasado, normal cuando alcanza.
    if (total > speedUpAt) {
      speed = total > 1.2 ? 1.5 : 1.25;
    } else if (total < calmAt) {
      speed = 1.0;
    }

    // Mucho video esperando en el teléfono: saltar a lo último (sin reconectar).
    if (cache > jumpAt && (_lastJump == null || nowMs - _lastJump! >= minJumpGapMs)) {
      _lastJump = nowMs;
      jumps++;
      jumpBy = cache - 0.3;
      _overSince = null;
      return CatchUpAction.jump;
    }

    // Reconectar si el atraso es grande y no baja.
    if (total > reconnectAt) {
      _overSince ??= nowMs;
    } else {
      _overSince = null;
    }
    final last = _reconnectTimes.isEmpty ? null : _reconnectTimes.last;
    final canReconnect = last == null || nowMs - last >= minGapMs;
    final tooLong = _overSince != null && nowMs - _overSince! >= reconnectAfterMs;
    if (canReconnect && (total > hardLimit || tooLong)) {
      reconnects++;
      _reconnectTimes.add(nowMs);
      _reconnectTimes.removeWhere((t) => nowMs - t > 600000);
      reset();
      return CatchUpAction.reconnect;
    }
    return CatchUpAction.none;
  }
}
