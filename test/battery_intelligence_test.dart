import 'package:battery_guard/models/battery_snapshot.dart';
import 'package:battery_guard/models/charging_session.dart';
import 'package:battery_guard/services/battery_intelligence_engine.dart';
import 'package:flutter_test/flutter_test.dart';

BatterySnapshot snapshot({
  int level = 50,
  bool charging = true,
  bool plugged = true,
  bool screenInteractive = false,
  String? observation,
}) {
  return BatterySnapshot.fromMap({
    'level': level,
    'isCharging': charging,
    'protectionStatus': ?observation,
    'isPlugged': plugged,
    'plugType': 'AC charger',
    'screenInteractive': screenInteractive,
    'screenStateAvailable': true,
    'timestamp': DateTime(2026, 10, 8, 12).millisecondsSinceEpoch,
  });
}

ChargingSession session({
  required String id,
  int startLevel = 40,
  int endLevel = 80,
  int minutes = 60,
  bool valid = true,
}) {
  final start = DateTime(2026, 10, 7, 12);
  return ChargingSession.fromMap({
    'id': id,
    'startedAt': start.millisecondsSinceEpoch,
    'endedAt': start.add(Duration(minutes: minutes)).millisecondsSinceEpoch,
    'lastObservedAt': start
        .add(Duration(minutes: minutes))
        .millisecondsSinceEpoch,
    'startLevel': startLevel,
    'currentLevel': endLevel,
    'endLevel': endLevel,
    'percentPerHour': (endLevel - startLevel) / (minutes / 60),
    'estimatedMinutesToTarget': -1,
    'plugType': 'AC charger',
    'targetLevel': 80,
    'completed': true,
    'quality': 'completed',
    'validity': valid ? 'valid' : 'partial',
    'reasonCodes': const [],
    'curvePoints': [
      for (var i = 0; i <= 8; i++)
        {
          'timestamp': start
              .add(Duration(minutes: (minutes * i / 8).round()))
              .millisecondsSinceEpoch,
          'level': startLevel + ((endLevel - startLevel) * i / 8).round(),
          'isCharging': true,
          'isPlugged': true,
          'screenStateAvailable': true,
          'screenInteractive': false,
        },
    ],
  });
}

ChargingSession observedSession({
  required String id,
  required List<(int, int, bool)> samples,
  int targetLevel = 80,
  int? nativeMinutes,
  double? rate,
  int? currentLevel,
  String plugType = 'AC charger',
}) {
  final start = DateTime.utc(2026, 10, 7, 12);
  return ChargingSession.fromMap({
    'id': id,
    'startedAt': start.millisecondsSinceEpoch,
    'endedAt': start
        .add(Duration(minutes: samples.last.$1))
        .millisecondsSinceEpoch,
    'startLevel': samples.first.$2,
    'currentLevel': currentLevel ?? samples.last.$2,
    'endLevel': samples.last.$2,
    'percentPerHour': rate ?? 30,
    'estimatedMinutesToTarget': nativeMinutes ?? -1,
    'plugType': plugType,
    'targetLevel': targetLevel,
    'completed': true,
    'quality': 'completed',
    'validity': 'valid',
    'curvePoints': [
      for (final (minute, level, charging) in samples)
        {
          'timestamp': start
              .add(Duration(minutes: minute))
              .millisecondsSinceEpoch,
          'level': level,
          'isCharging': charging,
          'isPlugged': true,
          'screenStateAvailable': true,
          'screenInteractive': false,
        },
    ],
  });
}

void main() {
  test('native ETA must refer to the displayed target and battery level', () {
    final current = observedSession(
      id: 'target changed',
      samples: [(0, 40, true), (15, 60, true)],
      nativeMinutes: 12,
      rate: 30,
    );
    expect(
      BatteryIntelligenceEngine.standardEta(
        snapshot: snapshot(level: 60),
        currentSession: current,
        targetLevel: 90,
      ).minutes,
      60,
    );
    expect(
      BatteryIntelligenceEngine.standardEta(
        snapshot: snapshot(level: 65),
        currentSession: current,
        targetLevel: 80,
      ).minutes,
      30,
    );
    expect(
      BatteryIntelligenceEngine.standardEta(
        snapshot: snapshot(level: 60),
        currentSession: current,
        targetLevel: 80,
      ).minutes,
      12,
    );
  });

  test('ETA rejects legacy true charging flag when Android reports FULL', () {
    final current = observedSession(
      id: 'old flags',
      samples: [(0, 40, true), (15, 60, true)],
      nativeMinutes: 12,
    );
    final full = snapshot(level: 60, observation: 'FULL');
    expect(full.isActivelyCharging, isFalse);
    expect(
      BatteryIntelligenceEngine.standardEta(
        snapshot: full,
        currentSession: current,
        targetLevel: 80,
      ).available,
      isFalse,
    );
    expect(
      BatteryIntelligenceEngine.smartEta(
        snapshot: full,
        currentSession: current,
        history: [current],
        targetLevel: 80,
      ).available,
      isFalse,
    );
  });

  test('standard ETA rejects non-finite rates and another plug source', () {
    for (final current in [
      observedSession(
        id: 'bad rate',
        samples: [(0, 50, true)],
        rate: double.nan,
      ),
      observedSession(
        id: 'USB history',
        samples: [(0, 50, true)],
        plugType: 'USB',
      ),
    ]) {
      expect(
        BatteryIntelligenceEngine.standardEta(
          snapshot: snapshot(),
          currentSession: current,
          targetLevel: 80,
        ).available,
        isFalse,
      );
    }
  });

  test(
    'standard ETA rejects a finite rate that overflows estimated minutes',
    () {
      final current = observedSession(
        id: 'subnormal rate',
        samples: [(0, 50, true)],
        rate: 1e-310,
      );
      final eta = BatteryIntelligenceEngine.standardEta(
        snapshot: snapshot(),
        currentSession: current,
        targetLevel: 80,
      );
      expect(eta.available, isFalse);
    },
  );

  test('screen ETA does not infer a rate between distinct sessions', () {
    final eta = BatteryIntelligenceEngine.smartEta(
      snapshot: snapshot(level: 54),
      currentSession: null,
      history: [
        observedSession(id: 'a', samples: [(0, 50, true), (3, 51, true)]),
        observedSession(id: 'b', samples: [(6, 52, true), (9, 53, true)]),
      ],
      targetLevel: 80,
    );
    expect(eta.available, isFalse);
    expect(eta.screenContextUsed, isFalse);
  });

  test('historic ETA does not bridge an observed charging pause', () {
    final eta = BatteryIntelligenceEngine.smartEta(
      snapshot: snapshot(level: 50),
      currentSession: null,
      history: [
        observedSession(
          id: 'paused',
          samples: [
            (0, 50, true),
            (5, 50, false),
            (15, 55, true),
            (25, 80, true),
          ],
        ),
      ],
      targetLevel: 80,
    );
    expect(eta.available, isFalse);
    expect(eta.historySamples, 0);
  });

  test('ineligible screen estimates do not contribute confidence', () {
    final eta = BatteryIntelligenceEngine.smartEta(
      snapshot: snapshot(level: 10),
      currentSession: observedSession(id: 'current', samples: [(0, 10, true)]),
      history: [
        observedSession(
          id: 'flat',
          samples: [
            for (var index = 0; index <= 12; index++)
              (index * 10, index == 12 ? 41 : 40, true),
          ],
        ),
      ],
      targetLevel: 80,
    );
    expect(eta.available, isTrue);
    expect(eta.screenContextUsed, isFalse);
    expect(eta.minutes, 140);
  });

  test('standard ETA uses current session rate', () {
    final current = session(id: 'current', minutes: 60);
    final eta = BatteryIntelligenceEngine.standardEta(
      snapshot: snapshot(level: 60),
      currentSession: current,
      targetLevel: 80,
    );
    expect(eta.available, isTrue);
    expect(eta.minutes, inInclusiveRange(25, 35));
  });

  test('smart ETA learns only from valid same-source sessions', () {
    final eta = BatteryIntelligenceEngine.smartEta(
      snapshot: snapshot(level: 60),
      currentSession: null,
      history: [
        session(id: 'a', minutes: 60),
        session(id: 'b', minutes: 64),
        session(id: 'ignored', minutes: 20, valid: false),
      ],
      targetLevel: 80,
    );
    expect(eta.available, isTrue);
    expect(eta.historySamples, 2);
    expect(eta.kind.name, 'smart');
    expect(eta.minutes, inInclusiveRange(25, 40));
  });

  test('ETA is unavailable when device is not actively charging', () {
    final eta = BatteryIntelligenceEngine.smartEta(
      snapshot: snapshot(charging: false, plugged: false),
      currentSession: null,
      history: [session(id: 'a')],
      targetLevel: 80,
    );
    expect(eta.available, isFalse);
  });
}
