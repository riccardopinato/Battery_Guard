import 'package:battery_guard/models/battery_care_report_period.dart';
import 'package:battery_guard/models/charging_session.dart';
import 'package:flutter_test/flutter_test.dart';

ChargingSession ended(DateTime at, {bool trusted = true}) =>
    ChargingSession.fromMap({
      'startedAt': at
          .subtract(const Duration(minutes: 5))
          .millisecondsSinceEpoch,
      'endedAt': at.millisecondsSinceEpoch,
      'quality': 'completed',
      'completed': true,
      'validity': trusted ? 'valid' : 'uncertain',
    });

void main() {
  test('weekly periods are disjoint, count by end day, reject future data', () {
    final actual = BatteryCareReportPeriod.compare(
      [
        ended(DateTime(2026, 12, 12, 23, 59)),
        ended(DateTime(2026, 12, 13)),
        ended(DateTime(2026, 12, 13, 9), trusted: false),
        ended(DateTime(2026, 12, 19, 11)),
        ended(DateTime(2026, 12, 19, 13)),
        ended(DateTime(2026, 12, 5, 23, 59)),
      ],
      now: DateTime(2026, 12, 19, 12),
      days: 7,
    );
    expect(actual.current.start, DateTime(2026, 12, 13));
    expect(actual.current.total, 3);
    expect(actual.current.trusted, 2);
    expect(actual.current.recordedDays, 2);
    expect(actual.prior.total, 1);
    expect(actual.prior.lastDay, DateTime(2026, 12, 12));
  });

  test('30 calendar days cross a year without counting missing days', () {
    final actual = BatteryCareReportPeriod.compare(
      [ended(DateTime(2026, 12, 8)), ended(DateTime(2026, 12, 7))],
      now: DateTime(2027, 1, 6, 12),
      days: 30,
    );
    expect(actual.current.start, DateTime(2026, 12, 8));
    expect(actual.current.recordedDays, 1);
    expect(actual.prior.recordedDays, 1);
  });
  test('retention may clip the earlier window once the buffer is full', () {
    final sessions = List.generate(
      81,
      (i) => ended(DateTime(2026, 12, 12, 23, 59).add(Duration(hours: i))),
    ).reversed.toList();
    for (final count in [79, 80, 81]) {
      final result = BatteryCareReportPeriod.compare(
        sessions.take(count).toList(),
        now: DateTime(2026, 12, 19, 12),
        days: 7,
      );
      expect(result.prior.possiblyTruncated, count >= 80);
      expect(result.current.possiblyTruncated, count == 80);
    }
  });

  test('a full buffer that predates both windows does not clip them', () {
    final sessions = List.generate(
      80,
      (i) => ended(DateTime(2026, 11, 6, 23, 59).add(Duration(hours: 8 * i))),
    );
    final result = BatteryCareReportPeriod.compare(
      sessions,
      now: DateTime(2027, 1, 6, 12),
      days: 30,
    );
    expect(result.current.possiblyTruncated, isFalse);
    expect(result.prior.possiblyTruncated, isFalse);
  });
}
