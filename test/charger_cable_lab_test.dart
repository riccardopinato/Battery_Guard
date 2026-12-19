import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/models/charge_test.dart';
import 'package:battery_guard/models/charging_setup_profile.dart';
import 'package:battery_guard/screens/charge_doctor_screen.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ChargeTest recorded(
  String id,
  String profile,
  double power,
  int minute, {
  String confidence = 'medium',
}) => ChargeTest.fromMap({
  'id': id,
  'label': id,
  'profileId': profile,
  'chargerName': 'Wall adapter',
  'cableName': 'Cable $profile',
  'startedAt': 86400000 * 100 + minute * 60000,
  'endedAt': 86400000 * 100 + (minute + 5) * 60000,
  'startLevel': 40,
  'endLevel': 45,
  'averagePowerW': power,
  'samples': 10,
  'source': 'Caricatore AC',
  'confidence': confidence,
  'temperatureAvailable': false,
});

ChargingSetupProfile setup(String id) =>
    ChargingSetupProfile.fromMap({'id': id, 'name': 'Setup $id'});

class PreviewController extends AppController {
  @override
  bool get isWebPreview => true;
}

Widget host(Widget screen) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: screen,
);

void main() {
  testWidgets(
    'Charge Doctor opens a free same-setup comparison with coverage',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = AppController()
        ..chargingSetups = [setup('a'), setup('b')]
        ..chargeTests = [
          recorded('Latest hidden setup', 'b', 99, 50),
          recorded('Test alpha', 'a', 8, 30),
          recorded('Test beta', 'a', double.infinity, 10, confidence: 'low'),
        ];
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        host(Scaffold(body: ChargeDoctorScreen(controller: controller))),
      );
      await tester.tap(find.byKey(const ValueKey('open-charger-lab')));
      await tester.pumpAndSettle();
      expect(find.byType(ChargerCableLabScreen), findsOneWidget);
      expect(find.textContaining('not charger output'), findsOneWidget);
      expect(find.textContaining('Latest hidden setup'), findsNothing);
      expect(find.text('Samples: 10'), findsNWidgets(2));
      expect(find.textContaining('low confidence'), findsOneWidget);
      expect(find.textContaining('Infinity'), findsNothing);
      expect(find.text('Battery level: 40% → 45%'), findsNWidgets(2));
    },
  );

  testWidgets('Web preview cannot compare demonstrative measurements', (
    tester,
  ) async {
    final controller = PreviewController()
      ..chargeTests = [recorded('Demonstrative result', 'a', 99, 10)];
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      host(ChargerCableLabScreen(controller: controller)),
    );
    expect(find.textContaining('Demonstrative result'), findsNothing);
    expect(find.byKey(const ValueKey('charger-lab-first')), findsNothing);
  });
}
