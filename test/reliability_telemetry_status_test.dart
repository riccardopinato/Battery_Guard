import 'package:battery_guard/models/reliability_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a valid polling sample does not imply a real battery event', () {
    final status = ReliabilityStatus.fromMap({
      'lastBatterySampleAt': 1000,
      'lastBatteryEventAt': 0,
    });
    expect(status.lastBatterySampleAt?.millisecondsSinceEpoch, 1000);
    expect(status.lastBatteryEventAt, isNull);
  });

  test('event and sample timestamps are independently carried', () {
    final status = ReliabilityStatus.fromMap({
      'lastBatterySampleAt': 2000,
      'lastBatteryEventAt': 3000,
    });
    expect(status.lastBatterySampleAt?.millisecondsSinceEpoch, 2000);
    expect(status.lastBatteryEventAt?.millisecondsSinceEpoch, 3000);
  });
}
