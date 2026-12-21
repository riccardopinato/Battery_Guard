import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/models/battery_health_report.dart';
import 'package:battery_guard/models/charging_session.dart';
import 'package:battery_guard/screens/battery_care_report_screen.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object> health({int sampleCount = 4, int trendPoints = 0}) => {
  'nominalCapacityMah': 5000,
  'estimatedFullCapacityMah': 4550,
  'estimatedHealthPercent': 91.0,
  'confidence': sampleCount < 4 ? 'low' : 'medium',
  'sampleCount': sampleCount,
  'reportedHealthAvailable': true,
  'reportedHealthStatus': 'Good',
  'trendDirection': 'down',
  'trendPercent': -2.5,
  'trendPoints': [
    for (var i = 0; i < trendPoints; i++)
      {'at': DateTime(2026, 12, 1 + i).millisecondsSinceEpoch},
  ],
};

Map<String, Object> session(
  int day, {
  String validity = 'valid',
  bool withCurve = true,
  bool? completed,
}) {
  final start = DateTime(2026, 12, day, 9);
  return {
    'id': 'test-$day',
    'startedAt': start.millisecondsSinceEpoch,
    if (validity != 'active')
      'endedAt': start.add(const Duration(minutes: 5)).millisecondsSinceEpoch,
    'validity': validity,
    'completed': ?completed,
    'quality': validity == 'active' ? 'active' : 'completed',
    if (withCurve)
      'curvePoints': [
        for (var minute = 0; minute <= 5; minute += 5)
          {
            'timestamp': start
                .add(Duration(minutes: minute))
                .millisecondsSinceEpoch,
            'level': 45 + minute,
            'temperatureC': 31.0,
            'temperatureAvailable': true,
            'voltageV': 3.8,
            'voltageAvailable': true,
            'powerW': 3.5,
            'powerAvailable': true,
            'isCharging': true,
            'isPlugged': true,
          },
      ],
  };
}

Future<void> openReport(
  WidgetTester tester,
  AppController controller, {
  Locale locale = const Locale('en'),
  Size viewport = const Size(540, 1200),
  double textScale = 1,
  DateTime? now,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BatteryCareReportScreen(
                  controller: controller,
                  clock: () => now ?? DateTime(2026, 12, 31, 12),
                ),
              ),
            ),
            child: const Text('Open report'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open report'));
  await tester.pumpAndSettle();
  expect(find.byType(BatteryCareReportScreen), findsOneWidget);
}

void main() {
  testWidgets(
    'Switch report period and export only on explicit destination action',
    (tester) async {
      final controller = AppController()
        ..chargingSessions = [
          ChargingSession.fromMap(session(18)),
          ChargingSession.fromMap(session(10, validity: 'excluded')),
          ChargingSession.fromMap(session(2)),
        ];
      addTearDown(controller.dispose);

      const channel = MethodChannel('com.riccardopinato.batteryguard/control');
      final messenger = tester.binding.defaultBinaryMessenger;
      var calls = 0;
      var reject = false;
      var saved = false;
      String? contents;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'saveBatteryCareReport');
        calls++;
        contents = call.arguments as String;
        if (reject) throw PlatformException(code: 'export_write_failed');
        return saved;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await openReport(tester, controller, now: DateTime(2026, 12, 19, 12));
      final period = find.text('7 days');
      await tester.scrollUntilVisible(period, 150);
      await tester.tap(period);
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 days').last);
      await tester.pumpAndSettle();

      final export = find.text('Save summary');
      await tester.scrollUntilVisible(export, 150);
      Future<void> start() async {
        await tester.tap(export);
        await tester.pumpAndSettle();
      }

      await start();
      expect(calls, 0);
      final material = MaterialLocalizations.of(
        tester.element(find.byType(AlertDialog)),
      );
      await tester.tap(find.text(material.cancelButtonLabel));
      await tester.pumpAndSettle();
      expect(calls, 0);

      Future<void> confirm() async {
        await start();
        await tester.tap(find.text('Choose location'));
        await tester.pumpAndSettle();
      }

      await confirm();
      expect(calls, 1);
      expect(contents, contains('Days with recorded sessions: 3 / 30'));
      expect(contents, contains('Usable for analysis: 2 / 3'));
      expect(contents, isNot(contains('test-18')));
      expect(find.text('Summary saved'), findsNothing);

      reject = true;
      await confirm();
      expect(find.text('The summary could not be saved.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      reject = false;
      saved = true;
      await confirm();
      expect(calls, 3);
      expect(find.text('Summary saved'), findsOneWidget);
    },
  );

  testWidgets(
    'Full retention buffer explains and suppresses prior comparison',
    (tester) async {
      final controller = AppController()
        ..chargingSessions = [
          for (var i = 0; i < 80; i++)
            ChargingSession.fromMap(session(11 + (i % 9), withCurve: false)),
        ];
      addTearDown(controller.dispose);

      await openReport(tester, controller, now: DateTime(2026, 12, 19, 12));
      final prior = find.text('Previous period');
      await tester.scrollUntilVisible(prior, 150);
      expect(
        find.text(
          'The history may have dropped older sessions. Comparison is unavailable.',
        ),
        findsOneWidget,
      );
      expect(find.text('Days with recorded sessions: 2 / 7'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Web preview never presents its examples as device evidence', (
    tester,
  ) async {
    final controller = _WebPreviewController()
      ..batteryHealthReport = BatteryHealthReport.fromMap(health())
      ..chargingSessions = [ChargingSession.fromMap(session(10))];
    addTearDown(controller.dispose);

    await openReport(tester, controller);
    expect(find.text('91%'), findsNothing);
    expect(find.text('Latest recorded charging session'), findsNothing);
    expect(find.textContaining('data on this device'), findsNothing);
    expect(find.byTooltip('Refresh'), findsNothing);
    expect(find.text('Not available'), findsOneWidget);
  });

  testWidgets('Localized report remains scrollable at 360dp and 200% text', (
    tester,
  ) async {
    final controller = AppController()
      ..batteryHealthReport = BatteryHealthReport.fromMap(health())
      ..chargingSessions = [ChargingSession.fromMap(session(10))];
    addTearDown(controller.dispose);

    await openReport(
      tester,
      controller,
      locale: const Locale('de'),
      viewport: const Size(360, 640),
      textScale: 2,
    );
    expect(find.text('Akkubericht'), findsOneWidget);
    final latest = find.text('Letzter aufgezeichneter Ladevorgang');
    await tester.scrollUntilVisible(latest, 200);
    expect(latest, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'No local evidence does not produce a 0% or low stress false positive',
    (tester) async {
      final controller = AppController();
      addTearDown(controller.dispose);

      await openReport(tester, controller);
      expect(find.text('0%'), findsNothing);
      expect(find.textContaining('0 / 0'), findsNothing);
      expect(find.textContaining('Battery stress:'), findsNothing);
      expect(
        find.textContaining('Set the nominal battery capacity'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'History counts ended trustworthy and untrustworthy records separately',
    (tester) async {
      final controller = AppController()
        ..chargingSessions = [
          ChargingSession.fromMap(session(9)),
          ChargingSession.fromMap(session(10, validity: 'excluded')),
          ChargingSession.fromMap(session(11, completed: false)),
          ChargingSession.fromMap(session(12, validity: 'active')),
          ChargingSession.fromMap({
            ...session(13),
            'endedAt': DateTime(2026, 12, 13, 8).millisecondsSinceEpoch,
          }),
        ];
      addTearDown(controller.dispose);

      await openReport(tester, controller);
      expect(find.text('Usable for analysis: 1 / 3'), findsOneWidget);
      expect(find.text('Not usable for analysis: 2 / 3'), findsOneWidget);
      expect(find.textContaining('December 11'), findsOneWidget);
    },
  );

  testWidgets(
    'Historical capacity trend needs both Pro access and estimator evidence',
    (tester) async {
      final controller = _MutableReportController()
        ..batteryHealthReport = BatteryHealthReport.fromMap(
          health(sampleCount: 8, trendPoints: 8),
        );
      addTearDown(controller.dispose);
      final trend = find.text(
        'Observed capacity trend: Observed estimate is lower (-2.5%)',
      );

      await openReport(tester, controller);
      expect(trend, findsNothing);
      controller.premium.isPro = true;
      controller.batteryHealthReport = BatteryHealthReport.fromMap(
        health(sampleCount: 8, trendPoints: 7),
      );
      controller.publishFixture();
      await tester.pumpAndSettle();
      expect(trend, findsNothing);

      controller.batteryHealthReport = BatteryHealthReport.fromMap(
        health(sampleCount: 8, trendPoints: 8),
      );
      controller.publishFixture();
      await tester.pumpAndSettle();
      expect(trend, findsOneWidget);
    },
  );

  testWidgets('Health evidence and Android-reported status are separate', (
    tester,
  ) async {
    final controller = AppController()
      ..batteryHealthReport = BatteryHealthReport.fromMap(
        health(sampleCount: 1),
      );
    addTearDown(controller.dispose);

    await openReport(tester, controller);
    expect(find.text('91%'), findsNothing);
    expect(find.text('Good'), findsOneWidget);
    expect(find.text('Android-reported battery status'), findsOneWidget);
    expect(
      find.textContaining('collecting compatible samples'),
      findsOneWidget,
    );
  });

  testWidgets('Refresh updates an open route and Free has no numeric score', (
    tester,
  ) async {
    const channel = MethodChannel('com.riccardopinato.batteryguard/control');
    final messenger = tester.binding.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return switch (call.method) {
        'getBatteryHealthReport' => health(),
        'getIdleDrainReport' => <String, Object>{},
        'getHistory' => <Object>[],
        'getChargingSessions' => [
          session(10),
          session(12, validity: 'active'),
          session(11),
        ],
        _ => throw MissingPluginException(call.method),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final controller = AppController();
    addTearDown(controller.dispose);

    await openReport(tester, controller);
    expect(find.text('91%'), findsNothing);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();

    expect(
      methods,
      unorderedEquals([
        'getBatteryHealthReport',
        'getIdleDrainReport',
        'getHistory',
        'getChargingSessions',
      ]),
    );
    expect(find.text('91%'), findsOneWidget);
    expect(find.text('Confidence: Medium'), findsOneWidget);
    expect(find.text('Samples used: 4'), findsOneWidget);
    expect(find.textContaining('December 11'), findsOneWidget);
    expect(find.textContaining('December 10'), findsNothing);
    expect(find.text('Battery stress: Low'), findsOneWidget);
    expect(find.textContaining('Stress score:'), findsNothing);
  });

  testWidgets(
    'Excluded latest session cannot borrow a previous session score',
    (tester) async {
      final controller = AppController()
        ..chargingSessions = [
          ChargingSession.fromMap(session(11, validity: 'excluded')),
          ChargingSession.fromMap(session(10)),
        ];
      controller.premium.isPro = true;
      addTearDown(controller.dispose);

      await openReport(tester, controller);
      expect(find.text('Session evidence: Excluded'), findsOneWidget);
      expect(
        find.textContaining('Not enough session telemetry'),
        findsOneWidget,
      );
      expect(find.textContaining('Stress score:'), findsNothing);
    },
  );

  testWidgets('A valid marker without completion cannot produce a score', (
    tester,
  ) async {
    final controller = AppController()
      ..chargingSessions = [
        ChargingSession.fromMap(session(10, completed: false)),
      ];
    controller.premium.isPro = true;
    addTearDown(controller.dispose);

    await openReport(tester, controller);
    expect(find.text('Session evidence: Uncertain'), findsOneWidget);
    expect(find.textContaining('Stress score:'), findsNothing);
  });

  testWidgets(
    'Pro displays the existing score only when valid evidence is present',
    (tester) async {
      final controller = AppController()
        ..chargingSessions = [ChargingSession.fromMap(session(10))];
      controller.premium.isPro = true;
      addTearDown(controller.dispose);

      await openReport(tester, controller);
      expect(find.text('Battery stress: Low'), findsOneWidget);
      expect(find.text('Stress score: 0/100'), findsOneWidget);
    },
  );
}

class _WebPreviewController extends AppController {
  @override
  bool get isWebPreview => true;
}

class _MutableReportController extends AppController {
  void publishFixture() => notifyListeners();
}
