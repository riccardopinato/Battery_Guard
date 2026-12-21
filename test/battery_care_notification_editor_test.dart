import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/models/monitoring_config.dart';
import 'package:battery_guard/models/battery_snapshot.dart';
import 'package:battery_guard/models/battery_intelligence.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:battery_guard/services/battery_care_profile_store.dart';
import 'package:battery_guard/widgets/battery_care_profiles_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements BatteryCareProfileStore {
  @override
  bool get persistsAcrossRestarts => true;

  @override
  Future<BatteryCareProfile?> load() async => BatteryCareProfile.night;

  @override
  Future<void> save(BatteryCareProfile profile) async {}
}

class _Controller extends AppController {
  final writes = <MonitoringConfig>[];
  bool fail = false;
  BatteryEtaEstimate? suppliedEta;

  @override
  BatteryEtaEstimate get effectiveEta => suppliedEta ?? super.effectiveEta;

  @override
  Future<void> updateConfig(MonitoringConfig next) async {
    writes.add(next);
    if (fail) throw StateError('unavailable');
    config = next;
  }
}

Future<void> _open(WidgetTester tester, _Controller controller) async {
  final host = MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: ListView(
        children: [
          BatteryCareProfilesCard(controller: controller, store: _Store()),
        ],
      ),
    ),
  );
  await tester.pumpWidget(host);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Preview notification settings'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Night never presents an ETA from fallback charging without plug provenance',
    (tester) async {
      final ctrl = _Controller()
        ..suppliedEta = const BatteryEtaEstimate(
          kind: EtaKind.standard,
          minutes: 25,
          confidence: 'medium',
          historySamples: 0,
          screenContextUsed: false,
        );
      addTearDown(ctrl.dispose);
      final native = <String, dynamic>{
        'isCharging': true,
        'isPlugged': true,
        'protectionStatus': 'CHARGING',
        'plugType': 'USB',
        'signals': {
          for (final name in ['plugType', 'status'])
            name: {'available': true, 'source': 'system_reported'},
        },
      };
      ctrl.snapshot = BatterySnapshot.fromMap({...native, 'signals': {}});
      await _open(tester, ctrl);
      expect(find.textContaining('Standard ETA'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      ctrl.snapshot = BatterySnapshot.fromMap(native);
      await _open(tester, ctrl);
      expect(find.textContaining('≈ 25 min'), findsOneWidget);
    },
  );

  testWidgets(
    'A concurrent alert change reloads the preview and needs fresh confirmation',
    (tester) async {
      final controller = _Controller();
      addTearDown(controller.dispose);
      await _open(tester, controller);
      controller.config = controller.config.copyWith(notifyUnplugged: false);
      await tester.tap(find.text('Apply notifications'));
      await tester.pumpAndSettle();
      expect(controller.writes, isEmpty);
      expect(find.textContaining('reloaded'), findsOneWidget);
      await tester.tap(find.text('Apply notifications'));
      await tester.pumpAndSettle();
      expect(controller.writes.single.notifyUnplugged, false);
      expect(controller.writes.single.nightMode, false);
    },
  );

  testWidgets('Equal hours are explicitly shown as all-day quiet', (
    tester,
  ) async {
    final controller = _Controller();
    controller.config = controller.config.copyWith(
      nightStartMinutes: 420,
      nightEndMinutes: 420,
    );
    addTearDown(controller.dispose);
    await _open(tester, controller);
    expect(find.textContaining('silent all day'), findsOneWidget);
    expect(controller.writes, isEmpty);
  });

  testWidgets('Night preview and cancel do not write configuration', (
    tester,
  ) async {
    final controller = _Controller();
    addTearDown(controller.dispose);
    await _open(tester, controller);
    expect(find.textContaining('does not schedule charging'), findsOneWidget);
    expect(controller.config.nightMode, false);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.writes, isEmpty);
  });

  testWidgets(
    'Applying writes only notification options, preserving the latest safety settings',
    (tester) async {
      final controller = _Controller();
      addTearDown(controller.dispose);
      controller.config = controller.config.copyWith(
        notifyLow: false,
        nightEndMinutes: 375,
      );
      await _open(tester, controller);
      final low = find.widgetWithText(
        SwitchListTile,
        'Notify when it is time to charge',
      );
      await tester.ensureVisible(low);
      await tester.tap(low);
      await tester.pumpAndSettle();
      expect(controller.writes, isEmpty);
      controller.config = controller.config.copyWith(
        targetLevel: 90,
        chargeProtectionEnabled: true,
        temperatureThresholdC: 43,
      );
      await tester.tap(find.text('Apply notifications'));
      await tester.pumpAndSettle();
      final applied = controller.writes.single;
      expect(applied.notifyLow, true);
      expect(applied.nightMode, true);
      expect(applied.nightEndMinutes, 375);
      expect(applied.targetLevel, 90);
      expect(applied.temperatureThresholdC, 43);
      expect(applied.enabled, false);
      expect(applied.chargeProtectionEnabled, true);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets('A write error leaves the dialog open without false success', (
    tester,
  ) async {
    final controller = _Controller()..fail = true;
    addTearDown(controller.dispose);
    await _open(tester, controller);
    await tester.tap(find.text('Apply notifications'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not confirm'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(controller.config.nightMode, false);
  });
}
