import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/models/battery_snapshot.dart';
import 'package:battery_guard/models/charge_protection.dart';
import 'package:battery_guard/screens/smart_battery_care_screen.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _timestamp = DateTime.utc(2026, 12, 19, 10, 30);

class _Controller extends AppController {
  bool preview = false;
  int refreshes = 0;

  @override
  bool get isWebPreview => preview;

  void read({
    required String observedStatus,
    bool plugged = true,
    bool charging = false,
    bool verifiedPause = false,
  }) {
    snapshot = BatterySnapshot.fromMap({
      'level': 80,
      'isPlugged': plugged,
      'isCharging': charging,
      'plugType': plugged ? 'Caricatore AC' : 'None',
      'status': observedStatus,
      'protectionStatus': observedStatus,
      'timestamp': _timestamp.millisecondsSinceEpoch,
      'signals': {
        for (final signal in ['status', 'plugType'])
          signal: {'available': true, 'source': 'system_reported'},
      },
    });
    chargeProtectionState = verifiedPause
        ? ChargeProtectionState(
            enabled: true,
            targetLevel: 80,
            verification: ChargeProtectionVerification.verifiedStopped,
            observedLevel: 80,
            observedIsCharging: false,
            observedIsPlugged: true,
            observedPlugType: 'Caricatore AC',
            verificationMode: 'system_setting',
            verificationValidForMs: 2000,
            verifiedAt: _timestamp,
          )
        : ChargeProtectionState.disabled;
    notifyListeners();
  }

  void expirePauseEvidence() {
    chargeProtectionState = chargeProtectionState.withoutVerifiedStop();
    notifyListeners();
  }

  void enablePreview() {
    preview = true;
    notifyListeners();
  }

  @override
  Future<void> refreshSnapshot() async {
    refreshes++;
    read(observedStatus: 'CHARGING', charging: true);
  }
}

Widget _host(
  _Controller controller, {
  VoidCallback? onOpenProfiles,
  VoidCallback? onOpenReport,
  double textScale = 1,
  Locale locale = const Locale('en'),
}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: SmartBatteryCareScreen(
      controller: controller,
      onOpenProfiles: onOpenProfiles,
      onOpenReport: onOpenReport,
    ),
  );
}

void main() {
  testWidgets(
    'renders eight live observations and never verifies an expired pause',
    (tester) async {
      final controller = _Controller();
      addTearDown(controller.dispose);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(_host(controller));
        await tester.pumpAndSettle();
        final l10n = AppLocalizations.of(
          tester.element(find.byType(SmartBatteryCareScreen)),
        );

        void expectState(String label) {
          expect(find.text(label), findsOneWidget);
          expect(
            tester.semantics.simulatedAccessibilityTraversal(),
            contains(isSemantics(label: label, isLiveRegion: true)),
          );
        }

        expectState(l10n.careStateUnavailable);
        expect(find.textContaining('Last reading:'), findsNothing);

        controller.read(observedStatus: 'DISCHARGING', plugged: false);
        await tester.pump();
        expectState(l10n.careStateDisconnected);
        expect(find.textContaining('Last reading:'), findsOneWidget);

        controller.read(observedStatus: 'CHARGING', charging: true);
        await tester.pump();
        expectState(l10n.careStateCharging);

        controller.read(observedStatus: 'FULL', charging: true);
        await tester.pump();
        expectState(l10n.careStateFull);
        expect(find.text(l10n.careStateCharging), findsNothing);

        controller.read(observedStatus: 'NOT_CHARGING', verifiedPause: true);
        await tester.pump();
        expectState(l10n.careStatePausedVerified);

        controller.expirePauseEvidence();
        await tester.pump();
        expectState(l10n.careStateConnectedNotCharging);
        expect(find.text(l10n.careStatePausedVerified), findsNothing);

        controller.read(observedStatus: 'DISCHARGING');
        await tester.pump();
        expectState(l10n.careStateDischargingWhileConnected);

        controller.read(observedStatus: 'UNKNOWN');
        await tester.pump();
        expectState(l10n.careStateStatusUnknown);

        controller.enablePreview();
        await tester.pump();
        expectState(l10n.careStateUnavailable);
        expect(find.textContaining('Last reading:'), findsNothing);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'refreshes observations and exposes both routes at 360dp and 150% text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 690);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = _Controller();
      addTearDown(controller.dispose);
      var profiles = 0;
      var reports = 0;
      await tester.pumpWidget(
        _host(
          controller,
          textScale: 1.5,
          locale: const Locale('de'),
          onOpenProfiles: () => profiles++,
          onOpenReport: () => reports++,
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(SmartBatteryCareScreen));
      final l10n = AppLocalizations.of(context);

      await tester.tap(
        find.byTooltip(
          MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.refreshes, 1);
      expect(find.text(l10n.careStateCharging), findsOneWidget);

      for (final label in [l10n.careProfilesTitle, l10n.careReportTitle]) {
        final tile = find.widgetWithText(ListTile, label);
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pump();
      }
      expect(profiles, 1);
      expect(reports, 1);
      expect(controller.refreshes, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
