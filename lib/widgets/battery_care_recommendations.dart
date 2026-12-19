import 'package:flutter/material.dart';

import '../l10n/generated/app_localizations.dart';
import '../models/battery_stress.dart';
import '../models/charge_test.dart';
import '../models/charging_session.dart';
import '../models/smart_battery_care_observation.dart';
import '../services/app_controller.dart';
import '../services/charging_intelligence_engine.dart';
import '../services/feature_access.dart';

/// Presents existing determinations, never applies settings or controls power.
class BatteryCareRecommendations extends StatelessWidget {
  const BatteryCareRecommendations({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Card(
      child: ExpansionTile(
        key: const PageStorageKey('battery-care-recommendations'),
        title: Text(l10n.careAdviceTitle),
        leading: const Icon(Icons.tips_and_updates_outlined),
        children: [
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l10n.careAdviceOnly),
                  if (controller.isWebPreview)
                    Text(l10n.careAdviceUnavailable)
                  else
                    for (final (source, evidence, suggestion) in _advice(l10n))
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                source,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                            Text(evidence),
                            Text(suggestion),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Iterable<(String, String, String)> _advice(AppLocalizations l10n) sync* {
    final health = controller.batteryHealthReport;
    final advanced = controller.canUseFeature(
      BatteryGuardFeature.healthLabAdvanced,
    );
    yield (
      l10n.estimatedHealth,
      health.hasEstimate
          ? advanced && health.hasTrend && health.trendDirection == 'down'
                ? l10n.careAdviceHealthDown
                : l10n.healthEstimateExplainer
          : l10n.healthDataUnavailable,
      health.hasEstimate
          ? l10n.careAdviceHealthReview
          : l10n.careAdviceUnavailable,
    );

    final observation = SmartBatteryCareObservation.evaluate(
      snapshot: controller.snapshot,
      protectionState: controller.chargeProtectionState,
      isWebPreview: controller.isWebPreview,
    );
    if (observation == SmartBatteryCareState.charging) {
      final eta = controller.effectiveEta;
      yield (
        l10n.careCycleApproach,
        eta.available &&
                (eta.confidence == 'medium' || eta.confidence == 'high')
            ? '≈ ${l10n.minutesShort(eta.minutes)} • ${l10n.atTarget(controller.config.targetLevel)}'
            : l10n.careAdviceUnavailable,
        l10n.careAdviceEta,
      );
    }

    ChargingSession? latestSession;
    for (final session in controller.chargingSessions) {
      final end = session.endedAt;
      if (end != null &&
          end.isAfter(session.startedAt) &&
          (latestSession == null || end.isAfter(latestSession.endedAt!))) {
        latestSession = session;
      }
    }
    final session = latestSession;
    final stress = session != null && session.trustedForInsights
        ? BatteryStressAnalysis.fromSession(session)
        : null;
    final elevatedStress =
        stress != null &&
        stress.dataSufficient &&
        (stress.level == BatteryStressLevel.high ||
            stress.level == BatteryStressLevel.veryHigh);
    if (elevatedStress) {
      yield (
        l10n.batteryStress,
        l10n.anomalyElevatedStress,
        l10n.careAdviceHeat,
      );
    } else if (stress == null || !stress.dataSufficient) {
      yield (
        l10n.batteryStress,
        l10n.stressNotEnoughData,
        l10n.stressHeuristicNotice,
      );
    }

    if (controller.canUseFeature(BatteryGuardFeature.idleDrain)) {
      final idle = controller.idleDrainReport;
      if (!idle.hasBaseline || !idle.recentRatePercentPerHour.isFinite) {
        yield (l10n.idleDrain, l10n.idleDrainLearning, l10n.idleDrainSubtitle);
      } else if (idle.status == 'high' || idle.status == 'elevated') {
        yield (
          l10n.idleDrain,
          idle.status == 'high' ? l10n.idleDrainHigh : l10n.idleDrainElevated,
          l10n.careAdviceIdle,
        );
      }
    }

    final setupIds = controller.accessibleChargingSetups
        .map((s) => s.id)
        .toSet();
    final multiple = controller.canUseFeature(
      BatteryGuardFeature.multipleChargingSetups,
    );
    final tests = controller.chargeTests
        .where((test) => multiple || setupIds.contains(test.profileId))
        .toList(growable: false);
    ChargeTest? latest;
    for (final test in tests) {
      if (test.endedAt.isAfter(test.startedAt) &&
          (latest == null || test.endedAt.isAfter(latest.endedAt))) {
        latest = test;
      }
    }
    if (latest != null && latest.reliable) {
      final flags = ChargingIntelligenceEngine.analyze(latest, tests).anomalies;
      final evidence = [
        if (flags.contains(ChargingAnomaly.highTemperature))
          l10n.anomalyHighTemperature
        else if (flags.contains(ChargingAnomaly.highTemperatureRise))
          l10n.anomalyTemperatureRise,
        if (flags.contains(ChargingAnomaly.unstablePower))
          l10n.anomalyUnstablePower,
        if (flags.contains(ChargingAnomaly.repeatedPowerDrops))
          l10n.anomalyPowerDrops,
        if (controller.canUseFeature(
              BatteryGuardFeature.detailedChargeScores,
            ) &&
            flags.contains(ChargingAnomaly.slowerThanBaseline))
          l10n.anomalySlowBaseline,
      ];
      if (evidence.isNotEmpty) {
        final heat =
            flags.contains(ChargingAnomaly.highTemperature) ||
            flags.contains(ChargingAnomaly.highTemperatureRise);
        yield (
          l10n.navDoctor,
          evidence.join(' '),
          heat ? l10n.careAdviceHeat : l10n.careAdviceRetest,
        );
      }
    } else {
      yield (l10n.navDoctor, l10n.careAdviceUnavailable, l10n.careAdviceRetest);
    }
  }
}
