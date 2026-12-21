import 'package:battery_guard/models/battery_stress.dart';
import 'package:battery_guard/models/charging_curve_point.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final start = DateTime.utc(2026, 12, 18);
  BatteryStressSample sample(
    int min, {
    int level = 85,
    double? t = 43,
    double? v = 4.25,
    double? w = 12,
  }) => BatteryStressSample(
    timestamp: start.add(Duration(minutes: min)),
    level: level,
    temperatureC: t,
    voltageV: v,
    powerW: w,
  );
  ChargingCurvePoint point(
    int min, {
    bool plugged = true,
    bool charging = true,
  }) => ChargingCurvePoint(
    timestamp: start.add(Duration(minutes: min)),
    level: 85,
    isPlugged: plugged,
    isCharging: charging,
    temperatureC: 43,
    voltageV: 4.25,
    powerW: 12,
  );
  final cross = BatteryStressAnalysis.fromSamples([
    sample(0, t: 40, w: 0),
    sample(5, t: 32, w: 15),
  ]);
  final paused = BatteryStressAnalysis.fromCurve([
    point(0, charging: false),
    point(5, charging: false),
  ]);
  final normal = BatteryStressAnalysis.fromCurve([
    point(0),
    point(5),
    point(10),
  ]);
  final cases = <String, bool>{
    'ten minutes not inferred from a long gap':
        !BatteryStressAnalysis.fromSamples([sample(0), sample(45)])
            .dataSufficient,
    'an isolated covered interval cannot describe a sparse timeline':
        !BatteryStressAnalysis.fromSamples([sample(0), sample(5), sample(45)])
            .dataSufficient,
    'duplicate timestamps do not create ordered duration':
        !BatteryStressAnalysis.fromSamples([
          sample(0),
          sample(0, t: 33),
          sample(5),
        ]).dataSufficient,
    'paired finite temperature is required': !BatteryStressAnalysis.fromSamples(
      [sample(0, t: double.nan), sample(5)],
    ).dataSufficient,
    'a missing endpoint is not heat exposure':
        !BatteryStressAnalysis.fromSamples([sample(0, t: null), sample(5)])
            .dataSufficient,
    'temperature and power are not cross-paired':
        cross.dataSufficient &&
        cross.highPowerHeatMinutes == 0 &&
        cross.hotMinutes == 0,
    'unplugged charge-curve boundary cannot count as charging time':
        !BatteryStressAnalysis.fromCurve([
          point(0),
          point(5, plugged: false, charging: false),
        ]).dataSufficient,
    'plugged pause contributes thermal but not high power exposure':
        paused.dataSufficient &&
        paused.hotMinutes == 5 &&
        paused.highPowerHeatMinutes == 0,
    'coherent positive observations still accumulate exposure':
        normal.dataSufficient &&
        normal.hotMinutes == 10 &&
        normal.highPowerHeatMinutes == 10,
  };
  for (final entry in cases.entries) {
    test(entry.key, () => expect(entry.value, isTrue));
  }
}
