import 'charging_curve_point.dart';
import 'charging_session.dart';

enum BatteryStressLevel { low, moderate, high, veryHigh }

class BatteryStressSample {
  const BatteryStressSample({
    required this.timestamp,
    required this.level,
    this.temperatureC,
    this.voltageV,
    this.powerW,
    this.isPlugged,
    this.isCharging,
    this.continuesPrevious = true,
  });

  final DateTime timestamp;
  final int level;
  final double? temperatureC;
  final double? voltageV;
  final double? powerW;

  // Direct samples may already be restricted to active charging by the caller.
  // Curve points always pass the recorded states explicitly.
  final bool? isPlugged;
  final bool? isCharging;
  // Certain consumers know a sampling or telemetry break occurred.
  final bool continuesPrevious;
}

class BatteryStressAnalysis {
  const BatteryStressAnalysis({
    required this.score,
    required this.level,
    required this.highSocMinutes,
    required this.hotMinutes,
    required this.veryHotMinutes,
    required this.highVoltageMinutes,
    required this.highPowerHeatMinutes,
    required this.maxTemperatureC,
    required this.reasons,
    required this.dataSufficient,
  });

  factory BatteryStressAnalysis.unavailable() => const BatteryStressAnalysis(
    score: 0,
    level: BatteryStressLevel.low,
    highSocMinutes: 0,
    hotMinutes: 0,
    veryHotMinutes: 0,
    highVoltageMinutes: 0,
    highPowerHeatMinutes: 0,
    maxTemperatureC: null,
    reasons: [],
    dataSufficient: false,
  );

  factory BatteryStressAnalysis.fromSession(ChargingSession session) {
    if (session.curvePoints.length < 2) {
      return BatteryStressAnalysis.unavailable();
    }
    return BatteryStressAnalysis.fromCurve(session.curvePoints);
  }

  factory BatteryStressAnalysis.fromCurve(List<ChargingCurvePoint> points) {
    return BatteryStressAnalysis.fromSamples([
      for (final point in points)
        BatteryStressSample(
          timestamp: point.timestamp,
          level: point.level,
          temperatureC: point.temperatureC,
          voltageV: point.voltageV,
          powerW: point.powerW,
          isPlugged: point.isPlugged,
          isCharging: point.isCharging,
        ),
    ]);
  }

  factory BatteryStressAnalysis.fromSamples(List<BatteryStressSample> samples) {
    if (samples.length < 2) return BatteryStressAnalysis.unavailable();

    final points = [...samples]
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    var highSocSeconds = 0.0;
    var hotSeconds = 0.0;
    var veryHotSeconds = 0.0;
    var highVoltageSeconds = 0.0;
    var highPowerHeatSeconds = 0.0;
    double? maxTemperature;

    double? finite(double? value) =>
        value != null && value.isFinite ? value : null;

    final timestampCounts = <int, int>{};
    for (final point in points) {
      final time = point.timestamp.microsecondsSinceEpoch;
      timestampCounts.update(time, (count) => count + 1, ifAbsent: () => 1);
    }
    const maxGap = Duration(minutes: 10);
    final span = points.last.timestamp.difference(points.first.timestamp);
    if (span <= Duration.zero) return BatteryStressAnalysis.unavailable();

    var coveredSeconds = 0.0;
    var peakPower = 0.0;
    final heatedPowerIntervals = <({double seconds, double sustainedPower})>[];

    for (var index = 1; index < points.length; index++) {
      final previous = points[index - 1];
      final current = points[index];
      final gap = current.timestamp.difference(previous.timestamp);
      // A long gap is missing observation, not an interval to clamp and count.
      // Neither side of an ambiguous timestamp is allowed to support exposure.
      if (gap <= Duration.zero ||
          gap > maxGap ||
          !current.continuesPrevious ||
          timestampCounts[previous.timestamp.microsecondsSinceEpoch] != 1 ||
          timestampCounts[current.timestamp.microsecondsSinceEpoch] != 1 ||
          previous.isPlugged == false ||
          current.isPlugged == false ||
          previous.level < 0 ||
          previous.level > 100 ||
          current.level < 0 ||
          current.level > 100) {
        continue;
      }

      final previousTemperature = finite(previous.temperatureC);
      final currentTemperature = finite(current.temperatureC);
      if (previousTemperature == null || currentTemperature == null) continue;
      final seconds = gap.inMicroseconds / Duration.microsecondsPerSecond;
      coveredSeconds += seconds;

      // Count sustained exposure only when both endpoint observations support
      // the same condition; do not combine unrelated peaks into an overlap.
      if (previous.level >= 80 && current.level >= 80) {
        highSocSeconds += seconds;
      }
      final intervalPeak = previousTemperature > currentTemperature
          ? previousTemperature
          : currentTemperature;
      final existingPeak = maxTemperature;
      if (existingPeak == null || intervalPeak > existingPeak) {
        maxTemperature = intervalPeak;
      }
      final hot = previousTemperature >= 38 && currentTemperature >= 38;
      if (hot) hotSeconds += seconds;
      if (previousTemperature >= 42 && currentTemperature >= 42) {
        veryHotSeconds += seconds;
      }

      final previousVoltage = finite(previous.voltageV);
      final currentVoltage = finite(current.voltageV);
      if (previousVoltage != null &&
          currentVoltage != null &&
          previousVoltage >= 4.20 &&
          currentVoltage >= 4.20) {
        highVoltageSeconds += seconds;
      }

      final previousPower = finite(previous.powerW);
      final currentPower = finite(current.powerW);
      if (previous.isCharging != false &&
          current.isCharging != false &&
          previousPower != null &&
          currentPower != null &&
          previousPower > 0 &&
          currentPower > 0) {
        final intervalPeakPower = previousPower > currentPower
            ? previousPower
            : currentPower;
        if (intervalPeakPower > peakPower) peakPower = intervalPeakPower;
        if (hot) {
          heatedPowerIntervals.add((
            seconds: seconds,
            sustainedPower: previousPower < currentPower
                ? previousPower
                : currentPower,
          ));
        }
      }
    }

    // Hide the score rather than presenting a tiny observed fragment as
    // "low stress". This is an evidence policy, not hardware calibration.
    final spanSeconds = span.inMicroseconds / Duration.microsecondsPerSecond;
    if (coveredSeconds <= 0 || coveredSeconds < spanSeconds * 0.5) {
      return BatteryStressAnalysis.unavailable();
    }
    for (final interval in heatedPowerIntervals) {
      if (interval.sustainedPower >= peakPower * 0.80) {
        highPowerHeatSeconds += interval.seconds;
      }
    }

    final highSocMinutes = highSocSeconds / 60.0;
    final hotMinutes = hotSeconds / 60.0;
    final veryHotMinutes = veryHotSeconds / 60.0;
    final highVoltageMinutes = highVoltageSeconds / 60.0;
    final highPowerHeatMinutes = highPowerHeatSeconds / 60.0;

    var score = 0.0;
    score += (highSocMinutes * 0.8).clamp(0, 28).toDouble();
    score += (hotMinutes * 1.8).clamp(0, 32).toDouble();
    score += (veryHotMinutes * 3.0).clamp(0, 24).toDouble();
    score += (highVoltageMinutes * 0.7).clamp(0, 14).toDouble();
    score += (highPowerHeatMinutes * 1.0).clamp(0, 12).toDouble();

    if (maxTemperature != null) {
      if (maxTemperature >= 45) {
        score += 18;
      } else if (maxTemperature >= 42) {
        score += 10;
      } else if (maxTemperature >= 40) {
        score += 5;
      }
    }

    final bounded = score.clamp(0, 100).toDouble();
    final reasons = <String>[];
    if (highSocMinutes >= 20) reasons.add('HIGH_SOC_EXPOSURE');
    if (hotMinutes >= 10) reasons.add('HEAT_EXPOSURE');
    if (veryHotMinutes >= 3) reasons.add('VERY_HIGH_TEMPERATURE');
    if (highVoltageMinutes >= 20) reasons.add('HIGH_VOLTAGE_EXPOSURE');
    if (highPowerHeatMinutes >= 5) {
      reasons.add('HIGH_POWER_HEAT_OVERLAP');
    }

    final level = switch (bounded) {
      < 25 => BatteryStressLevel.low,
      < 50 => BatteryStressLevel.moderate,
      < 75 => BatteryStressLevel.high,
      _ => BatteryStressLevel.veryHigh,
    };

    return BatteryStressAnalysis(
      score: bounded,
      level: level,
      highSocMinutes: highSocMinutes,
      hotMinutes: hotMinutes,
      veryHotMinutes: veryHotMinutes,
      highVoltageMinutes: highVoltageMinutes,
      highPowerHeatMinutes: highPowerHeatMinutes,
      maxTemperatureC: maxTemperature,
      reasons: List.unmodifiable(reasons),
      dataSufficient: true,
    );
  }

  final double score;
  final BatteryStressLevel level;
  final double highSocMinutes;
  final double hotMinutes;
  final double veryHotMinutes;
  final double highVoltageMinutes;
  final double highPowerHeatMinutes;
  final double? maxTemperatureC;
  final List<String> reasons;
  final bool dataSufficient;
}
