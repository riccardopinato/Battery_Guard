import 'dart:math' as math;

import '../models/battery_intelligence.dart';
import '../models/battery_snapshot.dart';
import '../models/charging_curve_point.dart';
import '../models/charging_session.dart';

class BatteryIntelligenceEngine {
  const BatteryIntelligenceEngine._();

  static BatteryEtaEstimate standardEta({
    required BatterySnapshot snapshot,
    required ChargingSession? currentSession,
    required int targetLevel,
  }) {
    if (!snapshot.isActivelyCharging) {
      return const BatteryEtaEstimate.unavailable();
    }
    final remaining = targetLevel - snapshot.level;
    if (remaining <= 0) {
      return const BatteryEtaEstimate(
        kind: EtaKind.standard,
        minutes: 0,
        confidence: 'high',
        historySamples: 0,
        screenContextUsed: false,
      );
    }

    if (currentSession == null ||
        currentSession.plugType != snapshot.plugType) {
      return const BatteryEtaEstimate.unavailable();
    }
    final nativeMinutes = currentSession.estimatedMinutesToTarget;
    // The native value was computed for that sample's SoC and stored target.
    // Recompute using the same-source rate if either input has since changed.
    if (nativeMinutes != null &&
        nativeMinutes > 0 &&
        currentSession.targetLevel == targetLevel &&
        currentSession.currentLevel == snapshot.level) {
      final gained = currentSession.gainedPercent;
      return BatteryEtaEstimate(
        kind: EtaKind.standard,
        minutes: nativeMinutes.clamp(1, 24 * 60),
        confidence: gained >= 5 ? 'medium' : 'low',
        historySamples: 0,
        screenContextUsed: false,
      );
    }

    final rate = currentSession.percentPerHour;
    if (!rate.isFinite || rate <= 0 || rate > 300) {
      return const BatteryEtaEstimate.unavailable();
    }
    final minutes = (remaining / rate) * 60;
    if (!minutes.isFinite) return const BatteryEtaEstimate.unavailable();
    return BatteryEtaEstimate(
      kind: EtaKind.standard,
      minutes: minutes.round().clamp(1, 24 * 60),
      confidence: currentSession.gainedPercent >= 3 ? 'medium' : 'low',
      historySamples: 0,
      screenContextUsed: false,
    );
  }

  static BatteryEtaEstimate smartEta({
    required BatterySnapshot snapshot,
    required ChargingSession? currentSession,
    required List<ChargingSession> history,
    required int targetLevel,
  }) {
    final standard = standardEta(
      snapshot: snapshot,
      currentSession: currentSession,
      targetLevel: targetLevel,
    );
    if (!snapshot.isActivelyCharging || targetLevel <= snapshot.level) {
      return standard.available
          ? BatteryEtaEstimate(
              kind: EtaKind.smart,
              minutes: standard.minutes,
              confidence: standard.confidence,
              historySamples: 0,
              screenContextUsed: false,
            )
          : const BatteryEtaEstimate.unavailable();
    }

    final estimates = <double>[];
    var historicalSamples = 0;
    final sameSource = history.where(
      (session) =>
          session.trustedForInsights &&
          session.hasCurve &&
          session.plugType == snapshot.plugType,
    );

    for (final session in sameSource.take(20)) {
      final minutes = _historicalMinutes(
        session.curvePoints,
        fromLevel: snapshot.level,
        targetLevel: targetLevel,
      );
      if (minutes != null) {
        estimates.add(minutes.toDouble());
        historicalSamples++;
      }
    }

    var usedScreenContext = false;
    if (snapshot.screenStateAvailable) {
      final screenRate = _screenContextRate(
        sameSource,
        screenInteractive: snapshot.screenInteractive,
      );
      if (screenRate != null && screenRate > 0) {
        final minutes = ((targetLevel - snapshot.level) / screenRate) * 60;
        if (_isSaneMinutes(minutes)) {
          estimates.add(minutes);
          usedScreenContext = true;
        }
      }
    }

    if (standard.available) {
      // Current-session behavior is useful but intentionally counts as a
      // single observation so history/taper cannot be overwhelmed by it.
      estimates.add(standard.minutes.toDouble());
    }

    final sane = estimates.where(_isSaneMinutes).toList(growable: false)
      ..sort();
    if (sane.isEmpty) return standard;

    final median = _median(sane);
    final evidenceCount = historicalSamples + (usedScreenContext ? 1 : 0);
    final confidence = evidenceCount >= 4
        ? 'high'
        : evidenceCount >= 2
        ? 'medium'
        : 'low';

    return BatteryEtaEstimate(
      kind: EtaKind.smart,
      minutes: median.round().clamp(1, 24 * 60),
      confidence: confidence,
      historySamples: historicalSamples,
      screenContextUsed: usedScreenContext,
    );
  }

  static int? _historicalMinutes(
    List<ChargingCurvePoint> points, {
    required int fromLevel,
    required int targetLevel,
  }) {
    if (points.length < 2) return null;

    ChargingCurvePoint? start;
    ChargingCurvePoint? end;
    for (final point in points) {
      // Filtering first would silently include the entire paused interval.
      if (!point.isPlugged || !point.isCharging) {
        if (start != null) return null;
        continue;
      }
      if (start == null && point.level >= fromLevel) {
        start = point;
      }
      if (start != null && point.level >= targetLevel) {
        end = point;
        break;
      }
    }
    if (start == null ||
        end == null ||
        !end.timestamp.isAfter(start.timestamp)) {
      return null;
    }
    final minutes = end.timestamp.difference(start.timestamp).inMinutes;
    return minutes >= 1 && minutes <= 24 * 60 ? minutes : null;
  }

  static double? _screenContextRate(
    Iterable<ChargingSession> sessions, {
    required bool screenInteractive,
  }) {
    var elapsedHours = 0.0;
    var gained = 0.0;

    // Join adjacent samples only inside a single session. A screen state at
    // either end of two different sessions says nothing about the gap.
    for (final session in sessions) {
      final points = session.curvePoints;
      for (var i = 1; i < points.length; i++) {
        final previous = points[i - 1];
        final current = points[i];
        if (previous.screenInteractive != screenInteractive ||
            current.screenInteractive != screenInteractive ||
            !previous.isCharging ||
            !current.isCharging ||
            !previous.isPlugged ||
            !current.isPlugged) {
          continue;
        }
        final seconds = current.timestamp
            .difference(previous.timestamp)
            .inSeconds;
        if (seconds < 30 || seconds > 10 * 60) continue;
        final delta = current.level - previous.level;
        if (delta < 0 || delta > 3) continue;
        elapsedHours += seconds / 3600.0;
        gained += delta;
      }
    }

    if (elapsedHours < 0.15 || gained < 1) return null;
    final rate = gained / elapsedHours;
    return rate > 0 && rate <= 300 ? rate : null;
  }

  static bool _isSaneMinutes(double value) =>
      value.isFinite && value >= 1 && value <= 24 * 60;

  static double _median(List<double> sortedValues) {
    if (sortedValues.isEmpty) return 0;
    final middle = sortedValues.length ~/ 2;
    if (sortedValues.length.isOdd) return sortedValues[middle];
    return (sortedValues[middle - 1] + sortedValues[middle]) / 2;
  }

  static double robustMedian(Iterable<double> values) {
    final sorted = values.where((value) => value.isFinite).toList()..sort();
    return _median(sorted);
  }

  static double clampFinite(double value, double min, double max) {
    if (!value.isFinite) return min;
    return math.max(min, math.min(max, value));
  }
}
