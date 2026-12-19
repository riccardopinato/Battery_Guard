import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/models/battery_snapshot.dart';
import 'package:battery_guard/screens/smart_battery_care_screen.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Controller extends AppController {
  void sample(int level, {bool levelAvailable = true}) {
    snapshot = BatterySnapshot.fromMap({
      'timestamp': DateTime.utc(2026, 12, 19, 9).millisecondsSinceEpoch,
      'level': level,
      'isPlugged': true,
      'isCharging': true,
      'plugType': 'Caricatore AC',
      'protectionStatus': 'CHARGING',
      'signals': {
        for (final name in ['level', 'status', 'plugType'])
          name: {
            'available': name != 'level' || levelAvailable,
            'source': 'system_reported',
          },
      },
    });
    notifyListeners();
  }
}

void main() {
  testWidgets('cycle exposes all eight advisory phases and the actual target', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1150);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _Controller();
    controller.config = controller.config.copyWith(
      enabled: true,
      targetLevel: 85,
    );
    controller.sample(70);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SmartBatteryCareScreen(controller: controller),
      ),
    );
    final l10n = AppLocalizations.of(
      tester.element(find.byType(SmartBatteryCareScreen)),
    );
    await tester.tap(find.text(l10n.careCycleTitle));
    await tester.pumpAndSettle();
    for (final title in [
      l10n.careCycleQuality,
      l10n.careCycleStart,
      l10n.careCycleMonitor,
      l10n.careCycleApproach,
      l10n.careCycleThreshold,
      l10n.careCycleAfter,
      l10n.careCycleRest,
      l10n.careCycleReview,
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Battery level: 70%'), findsOneWidget);
    expect(find.text(l10n.atTarget(85)), findsOneWidget);
    expect(find.text(l10n.careCycleThresholdOnly), findsNothing);

    controller.sample(85);
    await tester.pumpAndSettle();
    expect(find.text(l10n.careCycleThresholdOnly), findsOneWidget);
    expect(find.text(l10n.careStatePausedVerified), findsNothing);
    expect(find.text(l10n.atTarget(85)), findsNothing);

    // An unavailable value is not proof even if the native fallback is 100.
    controller.sample(100, levelAvailable: false);
    await tester.pumpAndSettle();
    expect(find.text(l10n.careCycleThresholdOnly), findsNothing);
    expect(find.text('Battery level: 100%'), findsNothing);
  });
}
