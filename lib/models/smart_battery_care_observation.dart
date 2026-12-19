import 'battery_signal.dart';
import 'battery_snapshot.dart';
import 'charge_protection.dart';

enum SmartBatteryCareState {
  unavailable,
  disconnected,
  charging,
  full,
  pausedVerified,
  connectedNotCharging,
  dischargingWhileConnected,
  statusUnknown,
}

/// A presentation-only interpretation of the current native snapshot.
///
/// Supply the controller's current, timer-managed protection state. This
/// classifier neither extends its lease nor tries to recreate it from a
/// saved session, a target, a rate, a wall clock or a screenshot.
class SmartBatteryCareObservation {
  const SmartBatteryCareObservation._();

  static SmartBatteryCareState evaluate({
    required BatterySnapshot snapshot,
    required ChargeProtectionState protectionState,
    required bool isWebPreview,
  }) {
    if (isWebPreview || !_isObserved(snapshot.signal('plugType'))) {
      return SmartBatteryCareState.unavailable;
    }
    if (!snapshot.isPlugged) return SmartBatteryCareState.disconnected;

    if (!_isObserved(snapshot.signal('status'))) {
      return SmartBatteryCareState.statusUnknown;
    }
    return switch (snapshot.chargingObservationStatus) {
      'CHARGING' when snapshot.isActivelyCharging =>
        SmartBatteryCareState.charging,
      // FULL can legitimately retain the native legacy isCharging flag.
      'FULL' => SmartBatteryCareState.full,
      'DISCHARGING' when !snapshot.isCharging =>
        SmartBatteryCareState.dischargingWhileConnected,
      'NOT_CHARGING' when !snapshot.isCharging =>
        _supportsLivePause(snapshot, protectionState)
            ? SmartBatteryCareState.pausedVerified
            : SmartBatteryCareState.connectedNotCharging,
      _ => SmartBatteryCareState.statusUnknown,
    };
  }

  static bool _isObserved(BatterySignalMeta signal) =>
      signal.available &&
      (signal.source == BatteryDataSource.systemReported ||
          signal.source == BatteryDataSource.oemReported);

  static bool _supportsLivePause(
    BatterySnapshot snapshot,
    ChargeProtectionState state,
  ) =>
      state.enabled &&
      state.isVerifiedStopped &&
      state.verificationMode == 'system_setting' &&
      state.verifiedAt != null &&
      state.verificationValidForMs > 0 &&
      state.observedIsPlugged &&
      state.observedPlugType?.isNotEmpty == true &&
      state.observedPlugType == snapshot.plugType &&
      !state.observedIsCharging &&
      state.observedLevel == snapshot.level &&
      snapshot.level >= state.targetLevel;
}
