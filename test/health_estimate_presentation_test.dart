import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/models/battery_health_report.dart';
import 'package:battery_guard/screens/health_lab_screen.dart';
import 'package:battery_guard/screens/home_screen.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

BatteryHealthReport report({
  int count = 8,
  int nominal = 5000,
  int? points,
  String confidence = 'medium',
  String? direction,
  double trend = 0,
  double estimate = 4550,
}) => BatteryHealthReport.fromMap({
  'nominalCapacityMah': nominal,
  'estimatedFullCapacityMah': estimate,
  'estimatedHealthPercent': 91.0,
  'confidence': confidence,
  'confidenceScore': confidence == 'medium' ? 65 : 28,
  'sampleCount': count,
  'totalSampleCount': count + 5,
  'trendDirection': direction ?? (count < 8 ? 'insufficient' : 'stable'),
  'trendPercent': trend,
  'trendPoints': [
    for (var i = 0; i < (points ?? count); i++)
      {
        'at': (i + 1) * 86400000,
        'rawCapacityMah': 4550,
        'smoothedCapacityMah': 4550,
        'smoothedHealthPercent': 91,
      },
  ],
});

Widget host(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: child,
);

void largeView(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  test(
    'filtered evidence, recognized confidence, and nominal are required',
    () {
      expect(report(count: 1, confidence: 'low').hasEstimate, isFalse);
      expect(report(confidence: 'low').hasEstimate, isFalse);
      expect(report(confidence: 'unknown').hasEstimate, isFalse);
      expect(report(nominal: 0).hasEstimate, isFalse);
      expect(report(estimate: double.infinity).hasEstimate, isFalse);
      expect(report(count: 4).hasEstimate, isTrue);
      expect(report().withNominalCapacity(0).hasEstimate, isFalse);
    },
  );

  test(
    'trend requires enough usable samples and an actual native direction',
    () {
      expect(report(count: 7).hasTrend, isFalse);
      expect(report(points: 7).hasTrend, isFalse);
      expect(report(direction: 'insufficient').hasTrend, isFalse);
      expect(report(trend: double.nan).hasTrend, isFalse);
      expect(report().hasTrend, isTrue);
    },
  );

  testWidgets('Free Health Lab does not publish one-sample health', (
    tester,
  ) async {
    largeView(tester);
    final controller = AppController()
      ..batteryHealthReport = report(count: 1, confidence: 'low');
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(HealthLabScreen(controller: controller)));
    expect(find.text('91%'), findsNothing);
    expect(
      find.textContaining('collecting compatible samples'),
      findsOneWidget,
    );
    controller.batteryHealthReport = report(count: 4);
    await tester.pumpWidget(host(HealthLabScreen(controller: controller)));
    expect(find.text('91%'), findsOneWidget);
    expect(find.text('Confidence: Medium'), findsOneWidget);
  });

  testWidgets('Health Lab refresh updates the open route', (tester) async {
    largeView(tester);
    final controller = AppController()
      ..batteryHealthReport = report(count: 1, confidence: 'low');
    controller.premium.loading = false;
    addTearDown(controller.dispose);

    const channel = MethodChannel('com.riccardopinato.batteryguard/control');
    final messenger = tester.binding.defaultBinaryMessenger;
    var fetches = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getBatteryHealthReport':
          fetches++;
          return <String, Object>{
            'nominalCapacityMah': 5000,
            'estimatedFullCapacityMah': 4550,
            'estimatedHealthPercent': 91.0,
            'confidence': 'medium',
            'sampleCount': 4,
          };
        case 'getIdleDrainReport':
          return <String, Object>{};
        default:
          throw MissingPluginException(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      host(Scaffold(body: HomeScreen(controller: controller))),
    );
    final entry = find.text('Battery Health Lab');
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('91%'), findsNothing);

    await tester.tap(find.byIcon(Icons.refresh_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(fetches, 1);
    expect(controller.batteryHealthReport.hasEstimate, isTrue);
    expect(find.byType(HealthLabScreen), findsOneWidget);
    expect(find.text('91%'), findsOneWidget);
  });

  testWidgets('Pro Health Lab waiting for evidence is not loading', (
    tester,
  ) async {
    largeView(tester);
    final controller = AppController()
      ..batteryHealthReport = report(count: 1, confidence: 'low');
    controller.premium.isPro = true;
    addTearDown(controller.dispose);

    await tester.pumpWidget(host(HealthLabScreen(controller: controller)));
    final ring = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(ring.value, 0);
    expect(
      find.textContaining('collecting compatible samples'),
      findsOneWidget,
    );
    expect(find.text('91%'), findsNothing);
  });

  testWidgets('Home estimates are gated and include confidence', (
    tester,
  ) async {
    largeView(tester);
    final controller = AppController()
      ..batteryHealthReport = report(count: 1, confidence: 'low');
    addTearDown(controller.dispose);

    Widget home() => host(Scaffold(body: HomeScreen(controller: controller)));
    await tester.pumpWidget(home());
    expect(find.textContaining('91%'), findsNothing);

    controller.batteryHealthReport = report(count: 4);
    await tester.pumpWidget(home());
    expect(find.textContaining('91%'), findsOneWidget);
    expect(find.textContaining('Medium'), findsOneWidget);
  });

  testWidgets('Pro does not show a six/seven-sample fake +0.0 trend', (
    tester,
  ) async {
    largeView(tester);
    final controller = AppController();
    addTearDown(controller.dispose);
    controller.premium.isPro = true;
    for (final count in [6, 7]) {
      controller.batteryHealthReport = report(count: count);
      await tester.pumpWidget(host(HealthLabScreen(controller: controller)));
      expect(find.text('+0.0%'), findsNothing);
      expect(find.text('91%'), findsOneWidget);
    }
    controller.batteryHealthReport = report(count: 8);
    await tester.pumpWidget(host(HealthLabScreen(controller: controller)));
    expect(find.text('0.0%'), findsOneWidget);
  });
}
