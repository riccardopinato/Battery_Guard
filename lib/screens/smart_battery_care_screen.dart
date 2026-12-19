import 'package:flutter/material.dart';

import '../l10n/generated/app_localizations.dart';
import '../models/smart_battery_care_observation.dart';
import '../services/app_controller.dart';
import '../widgets/battery_care_recommendations.dart';
import '../widgets/smart_battery_care_cycle_panel.dart';

/// Presents observed Android battery state; this screen never controls charging.
class SmartBatteryCareScreen extends StatefulWidget {
  const SmartBatteryCareScreen({
    required this.controller,
    this.onOpenProfiles,
    this.onOpenReport,
    this.onOpenChargerLab,
    super.key,
  });

  final AppController controller;
  final VoidCallback? onOpenProfiles;
  final VoidCallback? onOpenReport;
  final VoidCallback? onOpenChargerLab;

  @override
  State<SmartBatteryCareScreen> createState() => _SmartBatteryCareScreenState();
}

class _SmartBatteryCareScreenState extends State<SmartBatteryCareScreen> {
  final _refresh = GlobalKey<RefreshIndicatorState>();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final material = MaterialLocalizations.of(context);
    final controller = widget.controller;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.careTitle),
        actions: [
          IconButton(
            tooltip: material.refreshIndicatorSemanticLabel,
            onPressed: () => _refresh.currentState?.show(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final snapshot = controller.snapshot;
          final state = SmartBatteryCareObservation.evaluate(
            snapshot: snapshot,
            protectionState: controller.chargeProtectionState,
            isWebPreview: controller.isWebPreview,
          );
          final (label, icon) = _presentation(l10n, state);
          final theme = Theme.of(context);

          return RefreshIndicator(
            key: _refresh,
            onRefresh: controller.refreshSnapshot,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                Text(l10n.careObservationNote),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Only the state is live, not the timestamp. Repeated
                        // snapshots within the same state should not announce
                        // an updated time as if charging status had changed.
                        Semantics(
                          container: true,
                          liveRegion: true,
                          label: label,
                          child: ExcludeSemantics(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(icon),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    label,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (state != SmartBatteryCareState.unavailable) ...[
                          const SizedBox(height: 10),
                          Text(
                            l10n.careObservedAt(
                              _formatObservationTime(
                                context,
                                snapshot.timestamp,
                              ),
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (widget.onOpenProfiles != null)
                  ListTile(
                    leading: const Icon(Icons.tune_rounded),
                    title: Text(l10n.careProfilesTitle),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: widget.onOpenProfiles,
                  ),
                if (widget.onOpenReport != null)
                  ListTile(
                    leading: const Icon(Icons.summarize_outlined),
                    title: Text(l10n.careReportTitle),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: widget.onOpenReport,
                  ),
                if (widget.onOpenChargerLab != null)
                  ListTile(
                    leading: const Icon(Icons.science_outlined),
                    title: Text(l10n.chargerLabTitle),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: widget.onOpenChargerLab,
                  ),
                BatteryCareRecommendations(controller: controller),
                SmartBatteryCareCyclePanel(
                  controller: controller,
                  observation: state,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  String _formatObservationTime(BuildContext context, DateTime timestamp) {
    final material = MaterialLocalizations.of(context);
    final local = timestamp.toLocal();
    final date = material.formatCompactDate(local);
    final time = material.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return '$date • $time';
  }

  (String, IconData) _presentation(
    AppLocalizations l10n,
    SmartBatteryCareState state,
  ) {
    return switch (state) {
      SmartBatteryCareState.unavailable => (
        l10n.careStateUnavailable,
        Icons.info_outline_rounded,
      ),
      SmartBatteryCareState.disconnected => (
        l10n.careStateDisconnected,
        Icons.power_off_rounded,
      ),
      SmartBatteryCareState.charging => (
        l10n.careStateCharging,
        Icons.battery_charging_full_rounded,
      ),
      SmartBatteryCareState.full => (
        l10n.careStateFull,
        Icons.battery_full_rounded,
      ),
      SmartBatteryCareState.pausedVerified => (
        l10n.careStatePausedVerified,
        Icons.pause_circle_outline_rounded,
      ),
      SmartBatteryCareState.connectedNotCharging => (
        l10n.careStateConnectedNotCharging,
        Icons.power_rounded,
      ),
      SmartBatteryCareState.dischargingWhileConnected => (
        l10n.careStateDischargingWhileConnected,
        Icons.battery_alert_rounded,
      ),
      SmartBatteryCareState.statusUnknown => (
        l10n.careStateStatusUnknown,
        Icons.help_outline_rounded,
      ),
    };
  }
}
