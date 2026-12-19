import 'dart:async';

import 'package:battery_guard/models/battery_snapshot.dart';
import 'package:battery_guard/models/charge_protection.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('com.riccardopinato.batteryguard/control');
  const verified = <String, Object>{
    'enabled': true,
    'verification': 'verified_stopped',
    'verificationMode': 'system_setting',
    'verificationValidForMs': 1000,
    'verifiedAt': 12345,
  };

  testWidgets('a mounted controller stops displaying expired proof', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'verifyChargeProtection') return verified;
      return const <String, Object>{};
    });
    final controller = AppController();
    addTearDown(() {
      controller.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
    await controller.verifyChargeProtection();
    expect(controller.chargeProtectionState.isVerifiedStopped, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(
      controller.chargeProtectionState.verification,
      ChargeProtectionVerification.pending,
    );
    expect(controller.chargeProtectionState.verifiedAt, isNull);
  });

  testWidgets('an older response cannot reapply an invalidated badge', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final older = Completer<Map<String, Object>>();
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'verifyChargeProtection') {
        return const <String, Object>{};
      }
      if (++requests == 1) return older.future;
      return const <String, Object>{
        'enabled': true,
        'verification': 'unplugged',
      };
    });
    final controller = AppController();
    addTearDown(() {
      controller.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
    final first = controller.verifyChargeProtection();
    await controller.verifyChargeProtection();
    expect(
      controller.chargeProtectionState.verification,
      ChargeProtectionVerification.unplugged,
    );
    older.complete(verified);
    await first;
    expect(
      controller.chargeProtectionState.verification,
      ChargeProtectionVerification.unplugged,
    );
  });
  testWidgets('a newly contradictory snapshot blocks an in-flight badge', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final result = Completer<Map<String, Object>>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'verifyChargeProtection') return result.future;
      return const <String, Object>{};
    });
    final controller = AppController();
    addTearDown(() {
      controller.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
    final read = controller.verifyChargeProtection();
    controller.snapshot = BatterySnapshot.fromMap({
      'level': 80,
      'isPlugged': false,
      'protectionStatus': 'DISCHARGING',
    });
    result.complete(verified);
    await read;
    expect(controller.chargeProtectionState.isVerifiedStopped, isFalse);
  });
}
