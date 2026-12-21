import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../l10n/battery_labels.dart';
import '../l10n/generated/app_localizations.dart';
import '../models/battery_care_report_period.dart';
import '../models/battery_stress.dart';
import '../models/charging_session.dart';
import '../services/app_controller.dart';
import '../services/feature_access.dart';

class BatteryCareReportScreen extends StatefulWidget {
  const BatteryCareReportScreen({
    required this.controller,
    this.clock = DateTime.now,
    super.key,
  });

  final AppController controller;
  final DateTime Function() clock;

  @override
  State<BatteryCareReportScreen> createState() =>
      _BatteryCareReportScreenState();
}

class _BatteryCareReportScreenState extends State<BatteryCareReportScreen> {
  int _days = 7;
  bool _exporting = false;
  AppController get controller => widget.controller;

  Future<void> _export(AppLocalizations l10n, String contents) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.careReportExport),
          content: Text(l10n.careReportExportExplain),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.careReportChooseLocation),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      const channel = MethodChannel('com.riccardopinato.batteryguard/control');
      final saved = await channel.invokeMethod<bool>(
        'saveBatteryCareReport',
        contents,
      );
      if (mounted && saved == true) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.careReportSaved)));
      }
    } on PlatformException {
      _showExportError(l10n);
    } on MissingPluginException {
      _showExportError(l10n);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _showExportError(AppLocalizations l10n) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.careReportSaveFailed)));
    }
  }

  Future<void> _refresh() async {
    await Future.wait([
      controller.refreshBatteryIntelligence(),
      controller.refreshHistory(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (controller.isWebPreview) {
      // Preview samples are illustrative, not evidence from this device.
      return Scaffold(
        appBar: AppBar(title: Text(l10n.careReportTitle)),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [Text(l10n.dataUnavailable)],
        ),
      );
    }
    final refreshLabel = MaterialLocalizations.of(context)
        .refreshIndicatorSemanticLabel;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.careReportTitle),
        actions: [
          IconButton(
            tooltip: refreshLabel,
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final report = controller.batteryHealthReport;
            final history = _RecordedHistory.fromSessions(
              controller.chargingSessions,
            );
            final latest = history.latest;
            final count = NumberFormat.decimalPattern(l10n.localeName);
            final total = count.format(history.total);
            final percent = NumberFormat.percentPattern(l10n.localeName);

            final periods = BatteryCareReportPeriod.compare(
              controller.chargingSessions,
              now: widget.clock(),
              days: _days,
            );
            final current = _periodLines(context, l10n, periods.current);
            final comparisonLimited =
                periods.current.possiblyTruncated ||
                periods.prior.possiblyTruncated;
            final prior = comparisonLimited
                ? [l10n.careReportHistoryLimited]
                : _periodLines(context, l10n, periods.prior);
            final observation = periods.current.trusted > 0
                ? l10n.careReportReviewEvidence
                : l10n.careReportCollectEvidence;
            final canExport =
                !kIsWeb &&
                defaultTargetPlatform == TargetPlatform.android &&
                (periods.current.total > 0 || periods.prior.total > 0);
            final exportText = [
              l10n.careReportTitle,
              '',
              l10n.careReportCurrentWindow,
              ...current,
              '',
              l10n.careReportPreviousWindow,
              ...prior,
              '',
              l10n.careReportCoverageNote,
              observation,
              '',
            ].join('\n');

            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                Text(l10n.careReportSummary),
                const SizedBox(height: 12),
                _ReportSection(
                  title: l10n.estimatedHealth,
                  lines: [
                    if (report.hasEstimate) ...[
                      percent.format(report.estimatedHealthPercent / 100),
                      '${l10n.confidence}: '
                          '${localizedBatteryConfidence(l10n, report.confidence)}',
                      l10n.samplesUsed(report.sampleCount),
                      l10n.healthDisclaimer,
                      if (controller.canUseFeature(
                            BatteryGuardFeature.healthLabAdvanced,
                          ) &&
                          report.hasTrend)
                        _trendEstimate(
                          l10n,
                          report.trendDirection,
                          report.trendPercent,
                        ),
                    ] else if (report.nominalCapacityMah <= 0)
                      l10n.healthNeedNominal
                    else
                      l10n.healthDataUnavailable,
                  ],
                ),
                _ReportSection(
                  title: l10n.healthReportedStatus,
                  lines: [
                    report.reportedHealthAvailable
                        ? localizedBatteryHealth(
                            l10n,
                            report.reportedHealthStatus,
                          )
                        : l10n.dataUnavailable,
                    if (report.reportedHealthAvailable)
                      l10n.healthReportedExplainer,
                  ],
                ),
                _ReportSection(
                  title: l10n.chargingSessions,
                  lines: [
                    if (history.total > 0) ...[
                      '${l10n.careReportTrustedSessions}: ${count.format(history.trusted)} / $total',
                      '${l10n.careReportOtherSessions}: ${count.format(history.total - history.trusted)} / $total',
                    ] else
                      l10n.dataUnavailable,
                  ],
                ),
                _ReportSection(
                  title: l10n.careReportLatestSession,
                  lines: [
                    if (latest case final session?)
                      ..._sessionEvidence(context, l10n, session)
                    else
                      l10n.dataUnavailable,
                  ],
                ),
                Card(
                  child: ListTile(
                    title: Text(l10n.careReportPeriod),
                    trailing: DropdownButton<int>(
                      value: _days,
                      items: [
                        DropdownMenuItem(
                          value: 7,
                          child: Text(l10n.careReportSevenDays),
                        ),
                        DropdownMenuItem(
                          value: 30,
                          child: Text(l10n.careReportThirtyDays),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _days = value);
                      },
                    ),
                  ),
                ),
                _ReportSection(
                  title: l10n.careReportCurrentWindow,
                  lines: current,
                ),
                _ReportSection(
                  title: l10n.careReportPreviousWindow,
                  lines: prior,
                ),
                _ReportSection(
                  title: l10n.careReportCoverage,
                  lines: [l10n.careReportCoverageNote, observation],
                ),
                if (canExport)
                  OutlinedButton.icon(
                    onPressed: _exporting
                        ? null
                        : () => _export(l10n, exportText),
                    icon: const Icon(Icons.save_alt_outlined),
                    label: Text(l10n.careReportExport),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<String> _periodLines(
    BuildContext context,
    AppLocalizations l10n,
    BatteryCareReportPeriod period,
  ) {
    final material = MaterialLocalizations.of(context);
    final count = NumberFormat.decimalPattern(l10n.localeName);
    return [
      '${material.formatCompactDate(period.start)} – '
          '${material.formatCompactDate(period.lastDay)}',
      '${l10n.careReportRecordedDays}: '
          '${count.format(period.recordedDays)} / ${count.format(period.days)}',
      if (period.possiblyTruncated) l10n.careReportHistoryLimited,
      if (period.total > 0) ...[
        '${l10n.careReportTrustedSessions}: '
            '${count.format(period.trusted)} / ${count.format(period.total)}',
        '${l10n.careReportOtherSessions}: '
            '${count.format(period.total - period.trusted)} / ${count.format(period.total)}',
      ] else
        l10n.dataUnavailable,
    ];
  }

  String _trendEstimate(
    AppLocalizations l10n,
    String trend,
    double trendPercent,
  ) {
    final direction = switch (trend) {
      'up' => l10n.trendUp,
      'down' => l10n.trendDown,
      _ => l10n.trendStable,
    };
    final percent = NumberFormat.decimalPercentPattern(
      locale: l10n.localeName,
      decimalDigits: 1,
    ).format(trendPercent / 100);
    return '${l10n.observedTrend}: $direction ($percent)';
  }

  List<String> _sessionEvidence(
    BuildContext context,
    AppLocalizations l10n,
    ChargingSession session,
  ) {
    final date = MaterialLocalizations.of(context)
        .formatFullDate(session.endedAt!.toLocal());
    final evidenceValidity =
        session.validity == ChargingSessionValidity.valid &&
            !session.trustedForInsights
        ? ChargingSessionValidity.uncertain
        : session.validity;
    final validity = switch (evidenceValidity) {
      ChargingSessionValidity.active => l10n.validityActive,
      ChargingSessionValidity.valid => l10n.validityValid,
      ChargingSessionValidity.partial => l10n.validityPartial,
      ChargingSessionValidity.interrupted => l10n.validityInterrupted,
      ChargingSessionValidity.excluded => l10n.validityExcluded,
      ChargingSessionValidity.uncertain => l10n.validityUncertain,
    };
    final evidenceLabel = '${l10n.sessionEvidence}: $validity';
    final analysis = session.trustedForInsights
        ? BatteryStressAnalysis.fromSession(session)
        : null;
    if (analysis == null || !analysis.dataSufficient) {
      return [date, evidenceLabel, l10n.stressNotEnoughData];
    }

    final stress = switch (analysis.level) {
      BatteryStressLevel.low => l10n.stressLow,
      BatteryStressLevel.moderate => l10n.stressModerate,
      BatteryStressLevel.high => l10n.stressHigh,
      BatteryStressLevel.veryHigh => l10n.stressVeryHigh,
    };
    return [
      date,
      evidenceLabel,
      '${l10n.batteryStress}: $stress',
      if (controller.canUseFeature(BatteryGuardFeature.batteryStressDetails))
        '${l10n.stressScore}: ${analysis.score.toStringAsFixed(0)}/100',
      l10n.stressHeuristicNotice,
    ];
  }
}

class _RecordedHistory {
  const _RecordedHistory({
    required this.total,
    required this.trusted,
    required this.latest,
  });

  factory _RecordedHistory.fromSessions(List<ChargingSession> sessions) {
    var total = 0;
    var trusted = 0;
    ChargingSession? latest;
    for (final session in sessions) {
      final endedAt = session.endedAt;
      if (endedAt == null ||
          !endedAt.isAfter(session.startedAt) ||
          session.validity == ChargingSessionValidity.active) {
        continue;
      }
      total++;
      if (session.trustedForInsights) trusted++;
      if (latest == null || endedAt.isAfter(latest.endedAt!)) latest = session;
    }
    return _RecordedHistory(total: total, trusted: trusted, latest: latest);
  }

  final int total;
  final int trusted;
  final ChargingSession? latest;
}

class _ReportSection extends StatelessWidget {
  const _ReportSection({required this.title, required this.lines});

  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final line in lines) ...[const SizedBox(height: 8), Text(line)],
        ],
      ),
    ),
  );
}
