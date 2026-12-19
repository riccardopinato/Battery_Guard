import 'package:battery_guard/models/battery_snapshot.dart';
import 'package:battery_guard/models/charge_protection.dart';
import 'package:battery_guard/models/smart_battery_care_observation.dart';
import 'package:flutter_test/flutter_test.dart';

BatterySnapshot observedSnapshot({
  bool plugged = true,
  bool charging = false,
  int level = 80,
  String? status,
  bool plugAvailable = true,
  bool statusAvailable = true,
  String plugType = 'Caricatore AC',
  String plugSource = 'system_reported',
}) {
  final at = DateTime.utc(2026, 12, 19, 10).millisecondsSinceEpoch;
  return BatterySnapshot.fromMap({
    'timestamp': at,
    'level': level,
    'isPlugged': plugged,
    'isCharging': charging,
    'plugType': plugType,
    'protectionStatus': ?status,
    'signals': {
      'plugType': {
        'available': plugAvailable,
        'source': plugSource,
        'observedAt': at,
      },
      'status': {
        'available': statusAvailable,
        'source': 'system_reported',
        'observedAt': at,
      },
    },
  });
}

ChargeProtectionState pauseProof({
  bool enabled = true,
  int level = 80,
  int target = 80,
  int lease = 15000,
  bool plugged = true,
  bool charging = false,
  String mode = 'system_setting',
  String? plugType = 'Caricatore AC',
}) => ChargeProtectionState.fromMap({
  'enabled': enabled,
  'targetLevel': target,
  'observedLevel': level,
  'observedIsPlugged': plugged,
  'observedIsCharging': charging,
  'verification': 'verified_stopped',
  'verifiedAt': DateTime.utc(2026, 12, 19, 10).millisecondsSinceEpoch,
  'verificationValidForMs': lease,
  'verificationMode': mode,
  'observedPlugType': ?plugType,
});

SmartBatteryCareState evaluate(
  BatterySnapshot snapshot, {
  ChargeProtectionState protection = ChargeProtectionState.disabled,
  bool preview = false,
}) => SmartBatteryCareObservation.evaluate(
  snapshot: snapshot,
  protectionState: protection,
  isWebPreview: preview,
);

void main() {
  test('empty, unavailable or estimated connection is not an unplug event', () {
    for (final snapshot in [
      BatterySnapshot.empty(),
      observedSnapshot(plugAvailable: false),
      observedSnapshot(plugSource: 'estimated'),
    ]) {
      expect(evaluate(snapshot), SmartBatteryCareState.unavailable);
    }
    expect(
      evaluate(observedSnapshot(plugged: false, statusAvailable: false)),
      SmartBatteryCareState.disconnected,
    );
  });

  test(
    'explicit live charging, full and connected discharging are distinct',
    () {
      expect(
        evaluate(observedSnapshot(status: 'CHARGING', charging: true)),
        SmartBatteryCareState.charging,
      );
      expect(
        evaluate(observedSnapshot(status: 'FULL', charging: true, level: 100)),
        SmartBatteryCareState.full,
      );
      expect(
        evaluate(observedSnapshot(status: 'DISCHARGING')),
        SmartBatteryCareState.dischargingWhileConnected,
      );
    },
  );

  test(
    'connected unknown, unavailable and contradictory states are not pauses',
    () {
      for (final snapshot in [
        observedSnapshot(status: 'UNKNOWN'),
        observedSnapshot(),
        observedSnapshot(status: 'NOT_CHARGING', statusAvailable: false),
        observedSnapshot(status: 'NOT_CHARGING', charging: true),
        observedSnapshot(status: 'CHARGING'),
      ]) {
        expect(
          evaluate(snapshot, protection: pauseProof()),
          SmartBatteryCareState.statusUnknown,
        );
      }
    },
  );

  test(
    'verification needs an already-admitted native lease and same observation',
    () {
      final snapshot = observedSnapshot(status: 'NOT_CHARGING');
      expect(evaluate(snapshot), SmartBatteryCareState.connectedNotCharging);
      expect(
        evaluate(snapshot, protection: pauseProof()),
        SmartBatteryCareState.pausedVerified,
      );
      for (final proof in [
        pauseProof(lease: 0),
        pauseProof(lease: 181000),
        pauseProof(level: 79),
        pauseProof(target: 85),
        pauseProof(enabled: false),
        pauseProof(plugged: false),
        pauseProof(charging: true),
        pauseProof(mode: 'alert_only'),
        pauseProof(mode: 'direct_control'),
        pauseProof().withoutVerifiedStop(),
      ]) {
        expect(
          evaluate(snapshot, protection: proof),
          SmartBatteryCareState.connectedNotCharging,
        );
      }
    },
  );

  test(
    'verified pause cannot survive a different or missing connection source',
    () {
      final usbSnapshot = observedSnapshot(
        status: 'NOT_CHARGING',
        plugType: 'USB',
      );
      expect(
        evaluate(usbSnapshot, protection: pauseProof()),
        SmartBatteryCareState.connectedNotCharging,
      );
      expect(
        evaluate(usbSnapshot, protection: pauseProof(plugType: null)),
        SmartBatteryCareState.connectedNotCharging,
      );
      expect(
        evaluate(usbSnapshot, protection: pauseProof(plugType: 'USB')),
        SmartBatteryCareState.pausedVerified,
      );
    },
  );

  test(
    'preview and changed state cannot promote even a verified-shaped proof',
    () {
      expect(
        evaluate(
          observedSnapshot(status: 'NOT_CHARGING'),
          protection: pauseProof(),
          preview: true,
        ),
        SmartBatteryCareState.unavailable,
      );
      expect(
        evaluate(
          observedSnapshot(status: 'DISCHARGING'),
          protection: pauseProof(),
        ),
        SmartBatteryCareState.dischargingWhileConnected,
      );
      expect(
        evaluate(
          observedSnapshot(status: 'CHARGING', charging: true),
          protection: pauseProof(),
        ),
        SmartBatteryCareState.charging,
      );
      expect(
        evaluate(
          observedSnapshot(plugged: false, status: 'NOT_CHARGING'),
          protection: pauseProof(),
        ),
        SmartBatteryCareState.disconnected,
      );
    },
  );
}
