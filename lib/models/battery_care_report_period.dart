import 'charging_session.dart';

/// Local calendar days, with half-open boundaries and no assumption that
/// a recorded day represents continuous monitoring.
class BatteryCareReportPeriod {
  BatteryCareReportPeriod._({
    required this.start,
    required this.lastDay,
    required this.days,
    required this.total,
    required this.trusted,
    required this.recordedDays,
  });

  final DateTime start;
  final DateTime lastDay;
  final int days;
  final int total;
  final int trusted;
  final int recordedDays;

  static ({BatteryCareReportPeriod current, BatteryCareReportPeriod prior})
  compare(
    List<ChargingSession> sessions, {
    required DateTime now,
    required int days,
  }) {
    final local = now.toLocal();
    final end = DateTime(local.year, local.month, local.day + 1);
    final start = DateTime(end.year, end.month, end.day - days);
    final preceding = DateTime(start.year, start.month, start.day - days);
    BatteryCareReportPeriod summarize(DateTime from, DateTime until) {
      final calendarDays = <(int, int, int)>{};
      var total = 0;
      var trusted = 0;
      for (final session in sessions) {
        final timestamp = session.endedAt;
        if (timestamp == null ||
            !timestamp.isAfter(session.startedAt) ||
            session.validity == ChargingSessionValidity.active ||
            timestamp.isAfter(now) ||
            timestamp.isBefore(from) ||
            !timestamp.isBefore(until)) {
          continue;
        }
        final date = timestamp.toLocal();
        calendarDays.add((date.year, date.month, date.day));
        total++;
        if (session.trustedForInsights) trusted++;
      }
      return BatteryCareReportPeriod._(
        start: from,
        lastDay: DateTime(until.year, until.month, until.day - 1),
        days: days,
        total: total,
        trusted: trusted,
        recordedDays: calendarDays.length,
      );
    }

    return (current: summarize(start, end), prior: summarize(preceding, start));
  }
}
