import 'package:flutter_test/flutter_test.dart';
import 'package:mis_camaras/features/latency.dart';

/// Reproductor simulado: avanza a la velocidad que pide [CatchUp], pero nunca
/// más allá de lo que ya llegó al teléfono ([edge]). Puede trabarse el
/// teléfono (decode 0), ir lento (decode < 1) o cortarse la red (net false).
class _SimPlayer {
  _SimPlayer(this.policy);
  final CatchUp policy;
  int now = 1000000;
  double pos = 0; // lo que se muestra
  double live = 0; // lo que está pasando
  double edge = 0; // lo que ya llegó al teléfono
  final actions = <CatchUpAction>[];

  void run(int ms, {double decode = 2.0, bool net = true, int step = 500}) {
    for (var t = 0; t < ms; t += step) {
      now += step;
      live += step / 1000;
      if (net) edge = live;
      final rate = decode < policy.speed ? decode : policy.speed;
      pos = (pos + step / 1000 * rate).clamp(0, edge).toDouble();
      final a = policy.update(nowMs: now, posS: pos, cacheS: edge - pos);
      if (a == CatchUpAction.reconnect) {
        pos = edge = live; // reconectar deja el video al día
      } else if (a == CatchUpAction.jump) {
        pos = (pos + policy.jumpBy).clamp(0, edge).toDouble();
      }
      actions.add(a);
    }
  }

  int count(CatchUpAction a) => actions.where((x) => x == a).length;
}

void main() {
  test('video al día: sin atraso, velocidad normal y nada que hacer', () {
    final sim = _SimPlayer(CatchUp());
    sim.run(60000);
    expect(sim.policy.lag, lessThan(0.35));
    expect(sim.policy.speed, 1.0);
    expect(sim.actions.where((a) => a != CatchUpAction.none), isEmpty);
  });

  test('el teléfono se traba 2 s: vuelve al vivo en pocos segundos, sin reconectar', () {
    final sim = _SimPlayer(CatchUp());
    sim.run(10000);
    sim.run(2000, decode: 0);
    expect(sim.policy.lag, greaterThan(1.5));
    sim.run(4000);
    expect(sim.policy.lag, lessThan(0.4));
    expect(sim.count(CatchUpAction.reconnect), 0);
  });

  test('la red se corta 3 s y llega todo de golpe: salta a lo último', () {
    final sim = _SimPlayer(CatchUp());
    sim.run(10000);
    sim.run(3000, net: false);
    expect(sim.policy.lag, greaterThan(2.5));
    sim.run(5000);
    expect(sim.policy.lag, lessThan(0.4));
    expect(sim.count(CatchUpAction.jump), greaterThanOrEqualTo(1));
    expect(sim.count(CatchUpAction.reconnect), 0);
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

  test('si el teléfono no da (decodifica al 80 %), el atraso no pasa de ~2 s y avisa que conviene SD', () {
    final sim = _SimPlayer(CatchUp());
    sim.run(5000, decode: 1.0);
    sim.run(150000, decode: 0.8);
    expect(sim.policy.strugglingAt(sim.now), isTrue);
    expect(sim.policy.worst, lessThan(2.5));
  });

  test('mucho video esperando en el teléfono: salta a lo último y no repite enseguida', () {
    final policy = CatchUp();
    var now = 0;
    CatchUpAction? last;
    for (var i = 0; i < 6; i++) {
      now += 500;
      last = policy.update(nowMs: now, posS: i * 0.5, cacheS: i < 4 ? 0 : 3.2);
      if (last == CatchUpAction.jump) break;
    }
    expect(last, CatchUpAction.jump);
    expect(policy.jumpBy, closeTo(2.95, 0.01));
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
    expect(policy.speed, 1.0);
  });
}
