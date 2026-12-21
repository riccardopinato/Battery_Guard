import 'dart:async';

import 'package:battery_guard/models/charge_test.dart';
import 'package:battery_guard/models/charging_setup_profile.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('com.riccardopinato.batteryguard/control');
final _instant = DateTime.utc(2026, 12, 18, 12);
final _setup = ChargingSetupProfile(
  id: 'fixture',
  name: 'Test fixture',
  chargerName: 'Charger',
  cableName: 'Cable',
  source: 'AC charger',
  notes: '',
  createdAt: _instant,
  updatedAt: _instant,
);

Map<String, Object> _sample(
  int seconds, {
  int level = 52,
  bool plugged = true,
  bool charging = true,
  bool powerAvailable = true,
  String source = 'AC charger',
  double power = 12,
  double? current,
  String status = 'In carica',
  String? protectionStatus,
}) => {
  'timestamp': _instant.add(Duration(seconds: seconds)).millisecondsSinceEpoch,
  'level': level,
  'status': status,
  'protectionStatus': ?protectionStatus,
  'isPlugged': plugged,
  'isCharging': charging,
  'plugType': source,
  'powerW': power,
  'currentMa': current ?? (plugged ? 2000.0 : -1000.0),
  'voltageMv': 4000,
  'temperatureC': plugged ? 31.0 : 44.0,
  'powerAvailable': powerAvailable,
  'currentAvailable': true,
  'voltageAvailable': true,
  'temperatureAvailable': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  AppController? activeController;
  int reads = 0;
  int saves = 0;

  AppController startHarness(
    FutureOr<Map<String, Object>> Function(int) read, {
    FutureOr<void> Function(String)? onSave,
    FutureOr<void> Function()? onClear,
  }) {
    reads = 0;
    saves = 0;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'getSnapshot':
          return await read(++reads);
        case 'saveChargeTest':
          saves++;
          await onSave?.call((call.arguments as Map)['id'] as String);
          return null;
        case 'clearChargeTests':
          await onClear?.call();
          return null;
        default:
          throw PlatformException(code: 'unexpected', message: call.method);
      }
    });
    // Do not initialize a physical Play client in this telemetry fixture.
    final previous = debugDefaultTargetPlatformOverride;
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final controller = AppController();
      activeController = controller;
      return controller;
    } finally {
      debugDefaultTargetPlatformOverride = previous;
    }
  }

  tearDown(() {
    activeController?.dispose();
    activeController = null;
    messenger.setMockMethodCallHandler(_channel, null);
  });

  test(
    'failed native save never enters history and retries the same ID',
    () async {
      final ids = <String>[];
      final controller = startHarness(
        (index) => _sample((index - 1) * 20),
        onSave: (id) {
          ids.add(id);
          if (ids.length == 1) {
            throw PlatformException(code: 'disk_write_failed');
          }
        },
      );
      expect(await controller.startChargeDoctorTest(_setup), isNull);
      expect(await controller.stopChargeDoctorTest(), isNull);
      expect(controller.chargeTests, isEmpty);
      expect(controller.chargeDoctorSaveFailed, isTrue);
      final persisted = await controller.stopChargeDoctorTest();
      expect(persisted, isNotNull);
      expect(ids, [persisted!.id, persisted.id]);
      expect(reads, 2, reason: 'Retry uses the original frozen measurement.');
      expect(controller.chargeTests.single.id, persisted.id);
      expect(controller.chargeDoctorSaveFailed, isFalse);
    },
  );

  test('duplicate stop during save does not publish or write twice', () async {
    final commit = Completer<void>();
    final started = Completer<void>();
    final controller = startHarness(
      (index) => _sample((index - 1) * 20),
      onSave: (id) {
        started.complete();
        return commit.future;
      },
    );
    expect(await controller.startChargeDoctorTest(_setup), isNull);
    final saving = controller.stopChargeDoctorTest();
    await started.future;
    expect(controller.chargeDoctorSaving, isTrue);
    expect(controller.chargeTests, isEmpty);
    expect(await controller.stopChargeDoctorTest(), isNull);
    commit.complete();
    final saved = await saving;
    expect(saved, isNotNull);
    expect(controller.chargeTests.single.id, saved!.id);
    expect(saves, 1);
  });

  test(
    'history clear waits for a pending write and does not resurrect it',
    () async {
      final commit = Completer<void>();
      final started = Completer<void>();
      var clears = 0;
      final controller = startHarness(
        (index) => _sample((index - 1) * 20),
        onSave: (id) {
          started.complete();
          return commit.future;
        },
        onClear: () {
          clears++;
        },
      );
      expect(await controller.startChargeDoctorTest(_setup), isNull);
      final saving = controller.stopChargeDoctorTest();
      await started.future;
      final clearing = controller.clearChargeTests();
      expect(clears, 0);
      commit.complete();
      expect(await saving, isNull);
      await clearing;
      expect(clears, 1);
      expect(controller.chargeTests, isEmpty);
    },
  );

  test('manual stop does not include discharge telemetry or level', () async {
    final controller = startHarness(
      (index) => index == 1
          ? _sample(0)
          : _sample(20, level: 49, plugged: false, charging: false, power: 3),
    );
    expect(await controller.startChargeDoctorTest(_setup), isNull);
    final test = (await controller.stopChargeDoctorTest())!;
    expect(test.samples, 1);
    expect(test.endLevel, 52);
    expect(test.averagePowerW, 12);
    expect(test.averageCurrentMa, 2000);
    expect(test.maxTemperatureC, 31);
    expect(test.powerDropCount, 0);
    expect(saves, 1);
  });

  testWidgets('automatic stop at unplug never rereads or joins a new setup', (
    tester,
  ) async {
    final controller = startHarness(
      (index) => switch (index) {
        1 => _sample(0),
        2 => _sample(20, level: 49, plugged: false, charging: false, power: 3),
        _ => _sample(21, level: 50, source: 'USB', power: 2),
      },
    );
    expect(await controller.startChargeDoctorTest(_setup), isNull);
    await tester.pump(const Duration(seconds: 20));
    await tester.pump();
    expect(reads, 2);
    expect(saves, 1);
    expect(controller.activeChargeTest, isNull);
    final test = controller.chargeTests.single;
    expect(test.samples, 1);
    expect(test.endLevel, 52);
    expect(test.averagePowerW, 12);
  });

  test(
    'FULL and explicit UNKNOWN do not count as active-charge observations',
    () async {
      final controller = startHarness(
        (index) => switch (index) {
          1 => _sample(0, status: 'Carica completa'),
          2 => _sample(1, protectionStatus: 'UNKNOWN'),
          3 => _sample(2, protectionStatus: 'CHARGING'),
          _ => _sample(22, level: 100, protectionStatus: 'FULL', power: 0.1),
        },
      );
      expect(await controller.startChargeDoctorTest(_setup), 'not_charging');
      expect(await controller.startChargeDoctorTest(_setup), 'not_charging');
      expect(await controller.startChargeDoctorTest(_setup), isNull);
      final test = (await controller.stopChargeDoctorTest())!;
      expect(test.samples, 1);
      expect(test.endLevel, 52);
      expect(test.averagePowerW, 12);
      expect(saves, 1);
    },
  );

  test('negative net current is not made positive while plugged', () async {
    final controller = startHarness(
      (index) => switch (index) {
        1 => _sample(0, current: -500, power: 2),
        2 => _sample(1),
        _ => _sample(21, level: 49, current: -1000, power: 4),
      },
    );
    expect(await controller.startChargeDoctorTest(_setup), 'power_unavailable');
    expect(await controller.startChargeDoctorTest(_setup), isNull);
    final test = (await controller.stopChargeDoctorTest())!;
    expect(test.samples, 1);
    expect(test.endLevel, 52);
    expect(test.averageCurrentMa, 2000);
    expect(test.averagePowerW, 12);
    expect(test.powerDropCount, 0);
  });

  test(
    'manual stop retains a later sample of the same active source',
    () async {
      final controller = startHarness(
        (index) => index == 1 ? _sample(0) : _sample(20, level: 53),
      );
      expect(await controller.startChargeDoctorTest(_setup), isNull);
      final test = (await controller.stopChargeDoctorTest())!;
      expect(test.samples, 2);
      expect(test.endLevel, 53);
      expect(test.averagePowerW, 12);
      expect(saves, 1);
    },
  );

  for (final (label, timestamps, confidence) in [
    (
      'a dropout and a rejected tail do not inflate confidence duration',
      [0, 20, 40, 60, 80, 260, 280, 300, 320, 340],
      ChargeTestConfidence.medium,
    ),
    (
      'rapid samples are not a substitute for observed duration',
      [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
      ChargeTestConfidence.low,
    ),
  ]) {
    test(label, () async {
      final controller = startHarness(
        (_) => _sample(20, plugged: false, charging: false),
      );
      final past = DateTime.now().subtract(const Duration(minutes: 8));
      final active = ActiveChargeTest(
        profileId: _setup.id,
        label: _setup.name,
        chargerName: _setup.chargerName,
        cableName: _setup.cableName,
        startedAt: past,
        startLevel: 52,
        startTemperatureC: 31,
        source: 'AC charger',
      );
      for (final seconds in timestamps) {
        active.powers.add(12);
        active.currents.add(2000);
        active.observations.add(
          ChargeTestObservation(
            timestamp: past.add(Duration(seconds: seconds)),
            level: 52,
            powerW: 12,
            currentMa: 2000,
          ),
        );
      }
      controller.activeChargeTest = active;
      final result = (await controller.stopChargeDoctorTest())!;
      expect(result.samples, 10);
      expect(result.duration.inMinutes, greaterThanOrEqualTo(8));
      expect(result.confidence, confidence);
    });
  }

  testWidgets(
    'explicit rejected samples break confidence and stress coverage',
    (tester) async {
      final controller = startHarness((index) {
        final seconds = (index - 1) * 20;
        if (index.isOdd) {
          return _sample(seconds, level: 90, power: index % 4 == 1 ? 12 : 6);
        }
        return index % 4 == 2
            ? _sample(seconds, level: 90, current: -500)
            : _sample(seconds, level: 90, powerAvailable: false);
      });
      expect(await controller.startChargeDoctorTest(_setup), isNull);
      for (var tick = 0; tick < 20; tick++) {
        await tester.pump(const Duration(seconds: 20));
        await tester.pump();
      }
      final result = (await controller.stopChargeDoctorTest())!;
      expect(reads, 22);
      expect(saves, 1);
      expect(result.samples, 11);
      expect(result.averagePowerW, closeTo(102 / 11, 0.0001));
      expect(
        (
          result.confidence,
          result.stressAvailable,
          result.highSocMinutes,
          result.powerDropCount,
        ),
        (ChargeTestConfidence.low, false, 0.0, 0),
      );
    },
  );

  testWidgets('valid coverage resumes after a rejected observation', (
    tester,
  ) async {
    final controller = startHarness(
      (index) => _sample(
        (index - 1) * 20,
        level: 90,
        powerAvailable: index != 3,
        power: index == 10 ? 6 : 12,
      ),
    );
    expect(await controller.startChargeDoctorTest(_setup), isNull);
    for (var tick = 0; tick < 8; tick++) {
      await tester.pump(const Duration(seconds: 20));
      await tester.pump();
    }
    final result = (await controller.stopChargeDoctorTest())!;
    expect(result.samples, 9);
    expect(result.confidence, ChargeTestConfidence.medium);
    expect(result.stressAvailable, isTrue);
    expect(result.highSocMinutes, closeTo(140 / 60, 0.0001));
    expect(result.powerDropCount, 1);
  });

  test('initial read failure is reported as unavailable power', () async {
    final controller = startHarness((index) {
      if (index == 1) throw PlatformException(code: 'telemetry_unavailable');
      return _sample(20);
    });
    expect(await controller.startChargeDoctorTest(_setup), 'power_unavailable');
    expect(controller.activeChargeTest, isNull);
    expect(await controller.startChargeDoctorTest(_setup), isNull);
  });

  testWidgets('a failed sample is a gap, not a discharge or live coverage', (
    tester,
  ) async {
    final controller = startHarness((index) {
      if (index == 2) throw PlatformException(code: 'telemetry_unavailable');
      return _sample((index - 1) * 20, level: 90, power: index >= 3 ? 6 : 12);
    });
    expect(await controller.startChargeDoctorTest(_setup), isNull);
    for (var tick = 0; tick < 5; tick++) {
      await tester.pump(const Duration(seconds: 20));
      await tester.pump();
      expect(controller.activeChargeTest, isNotNull);
    }
    final result = (await controller.stopChargeDoctorTest())!;
    expect(reads, 7);
    expect(saves, 1);
    expect(result.samples, 6);
    expect(result.confidence, ChargeTestConfidence.low);
    expect(result.powerDropCount, 0);
    expect(result.highSocMinutes, closeTo(80 / 60, 0.0001));
  });

  test('a failed final read archives the accepted measurements once', () async {
    final controller = startHarness((index) {
      if (index == 1) return _sample(0);
      throw PlatformException(code: 'telemetry_unavailable');
    });
    expect(await controller.startChargeDoctorTest(_setup), isNull);
    final result = (await controller.stopChargeDoctorTest())!;
    expect(result.samples, 1);
    expect(result.endLevel, 52);
    expect(result.averagePowerW, 12);
    expect(controller.activeChargeTest, isNull);
    expect(await controller.stopChargeDoctorTest(), isNull);
    expect(reads, 2);
    expect(saves, 1);
  });

  test('overlapping stop requests save a test only once', () async {
    final readStarted = Completer<void>();
    final lastRead = Completer<Map<String, Object>>();
    final controller = startHarness((index) {
      if (index == 1) return _sample(0);
      if (index == 2) {
        readStarted.complete();
        return lastRead.future;
      }
      return _sample(21, level: 54);
    });
    expect(await controller.startChargeDoctorTest(_setup), isNull);
    final stop = controller.stopChargeDoctorTest();
    await readStarted.future;
    final repeatedStop = controller.stopChargeDoctorTest();
    lastRead.complete(_sample(20, level: 53));
    await Future.wait([stop, repeatedStop]);
    expect(reads, 2);
    expect(saves, 1);
    expect(controller.chargeTests.single.endLevel, 53);
  });
}
