import 'package:flutter/material.dart';

import '../l10n/generated/app_localizations.dart';
import '../models/monitoring_config.dart';
import '../models/reliability_status.dart';
import '../models/smart_battery_care_observation.dart';
import '../models/battery_intelligence.dart';
import '../services/app_controller.dart';
import '../services/battery_care_profile_store.dart';

/// The proposal is read-only until confirmed. Its fields are deliberately
/// separate from monitoring enablement, charging protection and thresholds.
Future<void> editBatteryCareNotifications(
  BuildContext context,
  AppController controller,
  BatteryCareProfile profile,
) async {
  if (controller.isWebPreview) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _NotificationProposal(controller: controller, profile: profile),
  );
}

class _NotificationProposal extends StatefulWidget {
  const _NotificationProposal({
    required this.controller,
    required this.profile,
  });

  final AppController controller;
  final BatteryCareProfile profile;

  @override
  State<_NotificationProposal> createState() => _NotificationProposalState();
}

class _NotificationProposalState extends State<_NotificationProposal> {
  late MonitoringConfig _preview;
  late MonitoringConfig _baseline;
  bool _conflict = false;

  (bool, bool, bool, bool, int, int) _notificationFields(
    MonitoringConfig config,
  ) => (
    config.notifyLow,
    config.notifyFull,
    config.notifyUnplugged,
    config.nightMode,
    config.nightStartMinutes,
    config.nightEndMinutes,
  );
  bool _saving = false;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    final live = _baseline = widget.controller.config;
    _preview = switch (widget.profile) {
      BatteryCareProfile.daily => live.copyWith(
        notifyLow: true,
        notifyFull: true,
        notifyUnplugged: true,
      ),
      BatteryCareProfile.longevity => live.copyWith(
        notifyLow: true,
        notifyFull: true,
      ),
      BatteryCareProfile.night => live.copyWith(nightMode: true),
    };
  }

  Future<void> _apply() async {
    if (_saving) return;
    final current = widget.controller.config;
    if (_notificationFields(current) != _notificationFields(_baseline)) {
      setState(() {
        _baseline = current;
        _preview = current;
        _error = false;
        _conflict = true;
      });
      return;
    }
    setState(() {
      _error = false;
      _conflict = false;
      _saving = true;
    });
    try {
      // Read the latest base on confirmation so unrelated settings changed
      // while this dialog was open are not overwritten by an old snapshot.
      await widget.controller.updateConfig(
        current.copyWith(
          notifyLow: _preview.notifyLow,
          notifyFull: _preview.notifyFull,
          notifyUnplugged: _preview.notifyUnplugged,
          nightMode: _preview.nightMode,
          nightStartMinutes: _preview.nightStartMinutes,
          nightEndMinutes: _preview.nightEndMinutes,
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _saving = false;
      });
    }
  }

  TimeOfDay _time(int minutes) {
    final valid = minutes.clamp(0, 1439);
    return TimeOfDay(hour: valid ~/ 60, minute: valid % 60);
  }

  Future<void> _pick({required bool start}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time(
        start ? _preview.nightStartMinutes : _preview.nightEndMinutes,
      ),
    );
    if (!mounted || picked == null || _saving) return;
    final value = picked.hour * 60 + picked.minute;
    setState(() {
      _preview = start
          ? _preview.copyWith(nightStartMinutes: value)
          : _preview.copyWith(nightEndMinutes: value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ctrl = widget.controller;
    final showNight = widget.profile == BatteryCareProfile.night;
    final observed = SmartBatteryCareObservation.evaluate(
      snapshot: ctrl.snapshot,
      protectionState: ctrl.chargeProtectionState,
      isWebPreview: ctrl.isWebPreview,
    );
    final eta = showNight && observed == SmartBatteryCareState.charging
        ? ctrl.effectiveEta
        : null;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(l10n.careAlertsPreview),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.careAlertsPreviewNote),
            if (!widget.controller.config.enabled)
              Text(l10n.careAlertsMonitorOff),
            if (showNight) ...[
              Text(l10n.careNightAdvisor),
              if (identical(ctrl.reliability, ReliabilityStatus.unknown))
                Text(l10n.dataUnavailable)
              else if (!ctrl.notificationsGranted)
                Text(l10n.permissionMissing)
              else if (!ctrl.reliability.notificationsGloballyEnabled)
                Text(l10n.notificationsDisabled),
              if (eta != null && eta.available)
                Text(
                  '${eta.kind == EtaKind.smart ? l10n.smartEta : l10n.standardEta} · '
                  '${l10n.atTarget(ctrl.config.targetLevel)}: ≈ ${l10n.minutesShort(eta.minutes)}',
                ),
            ],
            if (_conflict)
              Semantics(liveRegion: true, child: Text(l10n.careAlertsConflict)),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.notifyLowBattery),
              value: _preview.notifyLow,
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _preview = _preview.copyWith(notifyLow: value);
                    }),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.notifyAt100),
              value: _preview.notifyFull,
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _preview = _preview.copyWith(notifyFull: value);
                    }),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.notifyCableUnplugged),
              value: _preview.notifyUnplugged,
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _preview = _preview.copyWith(notifyUnplugged: value);
                    }),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.silenceNightAlerts),
              subtitle: Text(l10n.nightAlertsVisible),
              value: _preview.nightMode,
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _preview = _preview.copyWith(nightMode: value);
                    }),
            ),
            if (_preview.nightMode) ...[
              if (_preview.nightStartMinutes == _preview.nightEndMinutes)
                Text(l10n.careAlertsAllDay),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.begin),
                trailing: Text(
                  _time(_preview.nightStartMinutes).format(context),
                ),
                onTap: _saving ? null : () => _pick(start: true),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.end),
                trailing: Text(_time(_preview.nightEndMinutes).format(context)),
                onTap: _saving ? null : () => _pick(start: false),
              ),
            ],
            if (_saving) const LinearProgressIndicator(),
            if (_error)
              Semantics(
                liveRegion: true,
                child: Text(l10n.careAlertsApplyError),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: _saving ? null : _apply,
            child: Text(l10n.careAlertsApply),
          ),
        ],
      ),
    );
  }
}
