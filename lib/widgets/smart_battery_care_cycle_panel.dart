import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/generated/app_localizations.dart';
import '../models/battery_signal.dart';
import '../models/charging_session.dart';
import '../models/smart_battery_care_observation.dart';
import '../services/app_controller.dart';
import '../services/feature_access.dart';

/// Eight advisory phases. A row is evidence for one phase, not an instruction
/// to the charger, an inferred transition, or a new estimate.
class SmartBatteryCareCyclePanel extends StatelessWidget {
  const SmartBatteryCareCyclePanel({
    required this.controller,
    required this.observation,
    super.key,
  });

  final AppController controller;
  final SmartBatteryCareState observation;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const PageStorageKey('battery-care-cycle'),
        leading: const Icon(Icons.checklist_rounded),
        title: Text(l10n.careCycleTitle),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [Builder(builder: _buildPhases)],
      ),
    );
  }

  Widget _buildPhases(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final material = MaterialLocalizations.of(context);
    final snapshot = controller.snapshot;
    final charging = observation == SmartBatteryCareState.charging;
    final data =
        observation != SmartBatteryCareState.unavailable &&
        observation != SmartBatteryCareState.statusUnknown;
    final plugged = data && observation != SmartBatteryCareState.disconnected;
    final levelMeta = snapshot.signal('level');
    final usableLevel =
        plugged &&
        levelMeta.available &&
        (levelMeta.source == BatteryDataSource.systemReported ||
            levelMeta.source == BatteryDataSource.oemReported) &&
        snapshot.level >= 0 &&
        snapshot.level <= 100;
    final percent = NumberFormat.percentPattern(l10n.localeName);
    final config = controller.config;
    final reachedAlert =
        config.enabled && usableLevel && snapshot.level >= config.targetLevel;
    final towardsTarget =
        config.enabled &&
        charging &&
        usableLevel &&
        snapshot.level < config.targetLevel;
    final eta = towardsTarget ? controller.effectiveEta : null;
    final current = controller.currentSession;
    final startingLabel = charging
        ? current != null &&
                  current.endedAt == null &&
                  current.validity == ChargingSessionValidity.active &&
                  current.plugType == snapshot.plugType
              ? l10n.careCycleStartTime(
                  material.formatTimeOfDay(
                    TimeOfDay.fromDateTime(current.startedAt.toLocal()),
                    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(
                      context,
                    ),
                  ),
                )
              : l10n.careStateCharging
        : l10n.dataUnavailable;

    ChargingSession? latest;
    if (!controller.isWebPreview) {
      for (final session in controller.chargingSessions) {
        final end = session.endedAt;
        if (end != null &&
            end.isAfter(session.startedAt) &&
            session.validity != ChargingSessionValidity.active &&
            (latest == null || end.isAfter(latest.endedAt!))) {
          latest = session;
        }
      }
    }

    final idle = controller.idleDrainReport;
    final rest = observation == SmartBatteryCareState.disconnected
        ? controller.canUseFeature(BatteryGuardFeature.idleDrain) &&
                  idle.hasBaseline
              ? switch (idle.status) {
                  'normal' => l10n.idleDrainNormal,
                  'elevated' => l10n.idleDrainElevated,
                  'high' => l10n.idleDrainHigh,
                  _ => l10n.careStateDisconnected,
                }
              : l10n.careStateDisconnected
        : l10n.dataUnavailable;

    final phases = [
      (
        l10n.careCycleQuality,
        data ? l10n.careCycleDeviceData : l10n.dataUnavailable,
      ),
      (l10n.careCycleStart, startingLabel),
      (
        l10n.careCycleMonitor,
        charging && usableLevel
            ? '${l10n.capabilityLevel}: ${percent.format(snapshot.level / 100)}'
            : l10n.dataUnavailable,
      ),
      (
        l10n.careCycleApproach,
        towardsTarget
            ? [
                l10n.atTarget(config.targetLevel),
                if (eta != null && eta.available)
                  '≈ ${l10n.minutesShort(eta.minutes)}',
              ].join(' • ')
            : l10n.dataUnavailable,
      ),
      (
        l10n.careCycleThreshold,
        observation == SmartBatteryCareState.pausedVerified
            ? l10n.careStatePausedVerified
            : reachedAlert
            ? l10n.careCycleThresholdOnly
            : l10n.dataUnavailable,
      ),
      (
        l10n.careCycleAfter,
        latest == null
            ? l10n.dataUnavailable
            : material.formatFullDate(latest.endedAt!.toLocal()),
      ),
      (l10n.careCycleRest, rest),
      (l10n.careCycleReview, l10n.careCycleReviewHint),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (label, value) in phases)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                Text(value),
              ],
            ),
          ),
      ],
    );
  }
}
