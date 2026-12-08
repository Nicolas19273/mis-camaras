import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/features/latency.dart';

/// Reproductor simulado: avanza a la velocidad que pide [CatchUp], pero nunca
/// más allá de lo que ya llegó (el vivo), y puede trabarse o ir lento.
class _SimPlayer {
  _SimPlayer(this.policy);
  final CatchUp policy;
  int now = 1000000;
  double pos = 0;
  double live = 0;
  final actions = <CatchUpAction>[];

  /// Avanza [ms] de reloj. [decode] = cuánto puede reproducir el teléfono
  /// por segundo de reloj (1 = normal, 0 = trabado). [cache] = video esperando.
  void run(int ms, {double decode = 2.0, double cache = 0, int step = 500}) {
    for (var t = 0; t < ms; t += step) {
      now += step;
      live += step / 1000;
      final canPlay = step / 1000 * (decode < policy.speed ? decode : policy.speed);
      pos = (pos + canPlay).clamp(0, live).toDouble();
      final a = policy.update(nowMs: now, posS: pos, cacheS: cache);
      if (a == CatchUpAction.reconnect) {
        // Reconectar deja el video otra vez al día.
        pos = live;
      } else if (a == CatchUpAction.jump) {
        pos = (pos + policy.jumpBy).clamp(0, live).toDouble();
      }
      actions.add(a);
    }
  }
}

void main() {
  test('video al día: sin atraso, velocidad normal y nada que hacer', () {
    final sim = _SimPlayer(CatchUp());
    sim.run(60000, decode: 1.0);
    expect(sim.policy.lag, lessThan(0.1));
    expect(sim.policy.speed, 1.0);
    expect(sim.actions.where((a) => a != CatchUpAction.none), isEmpty);
  });

  test('una trabada de 2 s se recupera acelerando, sin reconectar', () {
    final sim = _SimPlayer(CatchUp(reconnectAt: 5, hardLimit: 9));
    sim.run(10000);
    sim.run(2000, decode: 0); // el teléfono se ocupa 2 s
    expect(sim.policy.lag, greaterThan(1.5));
    expect(sim.policy.speed, greaterThan(1.0));
    sim.run(8000); // acelera y alcanza el vivo
    expect(sim.policy.lag, lessThan(0.3));
    expect(sim.policy.speed, 1.0);
    expect(sim.actions, isNot(contains(CatchUpAction.reconnect)));
  });

  test('sin el vigilante, una trabada de 2 s queda para siempre', () {
    // Lo que pasaba antes: el reproductor siempre a velocidad 1.
    final policy = CatchUp();
    var pos = 0.0, now = 0;
    for (var t = 0; t < 30000; t += 500) {
      now += 500;
      final stalled = t >= 10000 && t < 12000;
      if (!stalled) pos += 0.5;
      policy.update(nowMs: now, posS: pos);
    }
    expect(policy.drift, closeTo(2.0, 0.1));
  });

  test('si el teléfono no da (va al 80 %), reconecta y avisa que conviene SD', () {
    final sim = _SimPlayer(CatchUp());
    sim.run(5000, decode: 1.0);
    sim.run(150000, decode: 0.8);
    final reconnects = sim.actions.where((a) => a == CatchUpAction.reconnect).length;
    expect(reconnects, greaterThanOrEqualTo(2));
    expect(sim.policy.strugglingAt(sim.now), isTrue);
    // Nunca deja que el atraso pase de unos pocos segundos.
    expect(sim.policy.worst, lessThan(4));
  });

  test('mucho video esperando en el teléfono: salta a lo último', () {
    final policy = CatchUp();
    var now = 0;
    CatchUpAction? last;
    for (var i = 0; i < 6; i++) {
      now += 500;
      last = policy.update(nowMs: now, posS: i * 0.5, cacheS: i < 4 ? 0 : 3.2);
      if (last == CatchUpAction.jump) break;
    }
    expect(last, CatchUpAction.jump);
    expect(policy.jumpBy, closeTo(2.9, 0.01));
    // No salta de nuevo enseguida.
    now += 500;
    expect(policy.update(nowMs: now, posS: 6, cacheS: 3.2), isNot(CatchUpAction.jump));
  });

  test('si el reloj de la cámara salta, empieza a medir de nuevo (sin atraso falso)', () {
    final policy = CatchUp();
    var now = 0;
    for (var i = 0; i < 20; i++) {
      now += 500;
      policy.update(nowMs: now, posS: 100 + i * 0.5);
    }
    // La cámara reinicia su reloj: la posición vuelve a 0.
    for (var i = 0; i < 20; i++) {
      now += 500;
      policy.update(nowMs: now, posS: i * 0.5);
    }
    expect(policy.lag, lessThan(0.1));
    expect(policy.reconnects, 0);
  });

  test('una diferencia mínima entre relojes no se vuelve atraso con las horas', () {
    final policy = CatchUp();
    var now = 0;
    var pos = 0.0;
    // El reloj de la cámara va 0,05 % más lento (180 ms por hora).
    for (var i = 0; i < 7200 * 2; i++) {
      now += 500;
      pos += 0.5 * 0.9995;
      policy.update(nowMs: now, posS: pos);
    }
    expect(policy.lag, lessThan(0.45));
    expect(policy.reconnects, 0);
  });
}
