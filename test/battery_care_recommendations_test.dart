import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/models/battery_health_report.dart';
import 'package:battery_guard/models/battery_intelligence.dart';
import 'package:battery_guard/models/battery_snapshot.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:battery_guard/services/feature_access.dart';
import 'package:battery_guard/widgets/battery_care_recommendations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Controller extends AppController {
  bool preview = false;
  bool pro = false;
  BatteryEtaEstimate eta = const BatteryEtaEstimate.unavailable();

  @override
  bool get isWebPreview => preview;
  @override
  BatteryEtaEstimate get effectiveEta => eta;
  @override
  bool canUseFeature(BatteryGuardFeature feature) =>
      FeatureCatalog.isEnabled(feature, isPro: pro);

  void update() => notifyListeners();
}

Future<AppLocalizations> _open(
  WidgetTester tester,
  _Controller controller,
) async {
  addTearDown(controller.dispose);
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ListView(
          children: [BatteryCareRecommendations(controller: controller)],
        ),
      ),
    ),
  );
  final l10n = AppLocalizations.of(
    tester.element(find.byType(BatteryCareRecommendations)),
  );
  await tester.tap(find.text(l10n.careAdviceTitle));
  await tester.pumpAndSettle();
  return l10n;
}

BatteryEtaEstimate _eta(String confidence) => BatteryEtaEstimate(
  kind: EtaKind.standard,
  minutes: 25,
  confidence: confidence,
  historySamples: 0,
  screenContextUsed: false,
);

IdleDrainReport _idle() => IdleDrainReport.fromMap({
  'segmentCount': 4,
  'baselineRatePercentPerHour': 1,
  'recentRatePercentPerHour': 2,
  'status': 'high',
});

BatterySnapshot _charging({bool plugAvailable = true}) =>
    BatterySnapshot.fromMap({
      'isCharging': true,
      'isPlugged': true,
      'protectionStatus': 'CHARGING',
      'signals': {
        'status': {'available': true, 'source': 'system_reported'},
        'plugType': {'available': plugAvailable, 'source': 'system_reported'},
      },
    });

void main() {
  testWidgets('browser fixtures do not produce any device recommendations', (
    tester,
  ) async {
    final controller = _Controller()
      ..preview = true
      ..pro = true
      ..idleDrainReport = _idle()
      ..batteryHealthReport = BatteryHealthReport.empty;
    final l10n = await _open(tester, controller);
    expect(find.text(l10n.careAdviceUnavailable), findsOneWidget);
    expect(find.text(l10n.estimatedHealth), findsNothing);
    expect(find.text(l10n.idleDrainHigh), findsNothing);
  });

  testWidgets('advice updates live without exposing Pro idle data to Free', (
    tester,
  ) async {
    final controller = _Controller()..idleDrainReport = _idle();
    final l10n = await _open(tester, controller);
    expect(find.text(l10n.healthDataUnavailable), findsOneWidget);
    expect(find.text(l10n.idleDrainHigh), findsNothing);
    controller.pro = true;
    controller.update();
    await tester.pumpAndSettle();
    expect(find.text(l10n.idleDrainHigh), findsOneWidget);
    expect(find.text(l10n.careAdviceIdle), findsOneWidget);
  });

  testWidgets('an ETA needs active charging and qualified confidence', (
    tester,
  ) async {
    final controller = _Controller()
      ..snapshot = _charging()
      ..eta = _eta('low');
    final l10n = await _open(tester, controller);
    Finder estimate() => find.textContaining(l10n.minutesShort(25));
    expect(estimate(), findsNothing);
    controller.eta = _eta('medium');
    controller.update();
    await tester.pumpAndSettle();
    expect(estimate(), findsOneWidget);
    controller.snapshot = _charging(plugAvailable: false);
    controller.update();
    await tester.pumpAndSettle();
    expect(estimate(), findsNothing);
  });
}
