import 'package:flutter_test/flutter_test.dart';

import 'package:scv_water_emu/main.dart';

void main() {
  group('TwinEngine scenarios', () {
    test('morning_garden opens valve 2 at 4 L/min', () {
      final engine = TwinEngine();
      engine.setScenario('morning_garden');
      expect(engine.s.valve2, isTrue);
      expect(engine.s.flow, 4.0);
    });

    test('leak isolates inlet and raises an alert', () {
      final engine = TwinEngine();
      engine.setScenario('overnight_leak');
      expect(engine.s.leak, isTrue);
      expect(engine.s.valveIn, isFalse);
      expect(engine.s.alert, contains('LEAK'));
    });

    test('low tank level starts auto refill', () {
      final engine = TwinEngine();
      engine.setScenario('tank_low_refill');
      expect(engine.s.autoRefill, isTrue);
      expect(engine.s.valveIn, isTrue);
    });

    test('step advances the clock and accumulates usage', () {
      final engine = TwinEngine();
      engine.setScenario('afternoon_cooking');
      final before = engine.s.time;
      engine.step(60);
      expect(engine.s.time, isNot(before));
      expect(engine.s.cumulative, greaterThan(0));
    });
  });
}
