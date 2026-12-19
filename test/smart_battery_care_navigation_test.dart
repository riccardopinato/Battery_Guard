import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/screens/battery_care_report_screen.dart';
import 'package:battery_guard/screens/home_screen.dart';
import 'package:battery_guard/screens/charge_doctor_screen.dart';
import 'package:battery_guard/widgets/battery_care_recommendations.dart';
import 'package:battery_guard/screens/smart_battery_care_screen.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:battery_guard/widgets/battery_care_profiles_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Home opens recommendations, profiles, report and lab in all six locales',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1150);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const channel = MethodChannel('com.riccardopinato.batteryguard/control');
      final messenger = tester.binding.defaultBinaryMessenger;
      var notificationVisits = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getBatteryCareProfile':
            return null;
          case 'openNotificationSettings':
            notificationVisits++;
            return null;
          default:
            fail('Unexpected native operation: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final controller = AppController();
      addTearDown(controller.dispose);

      const languages = ['de', 'en', 'es', 'fr', 'it', 'pt'];
      expect(
        AppLocalizations.supportedLocales.map((locale) => locale.languageCode),
        unorderedEquals(languages),
      );

      for (final language in languages) {
        final locale = Locale(language);
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(language),
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: HomeScreen(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();
        final entry = find.byKey(const ValueKey('smart-battery-care-entry'));
        final l10n = AppLocalizations.of(tester.element(entry));
        expect(find.text(l10n.careHomeSubtitle), findsOneWidget);
        await tester.tap(entry);
        await tester.pumpAndSettle();
        expect(find.byType(SmartBatteryCareScreen), findsOneWidget);
        expect(find.text(l10n.careStateUnavailable), findsOneWidget);
        expect(find.text(l10n.careCycleTitle), findsOneWidget);
        expect(find.byType(BatteryCareRecommendations), findsOneWidget);
        final labLink = find.text(l10n.chargerLabTitle);
        await tester.ensureVisible(labLink);
        await tester.tap(labLink);
        await tester.pumpAndSettle();
        final lab = find.byType(ChargerCableLabScreen);
        expect(lab, findsOneWidget);
        Navigator.of(tester.element(lab)).pop();
        await tester.pumpAndSettle();

        final profilesLink = find.text(l10n.careProfilesTitle);
        await tester.ensureVisible(profilesLink);
        await tester.tap(profilesLink);
        await tester.pumpAndSettle();
        expect(find.byType(BatteryCareProfilesCard), findsOneWidget);
        for (final profile in [
          l10n.careProfileDaily,
          l10n.careProfileLongevity,
          l10n.careProfileNight,
        ]) {
          expect(find.text(profile), findsOneWidget);
        }
        final settingsLink = find.text(l10n.careProfilesNotificationSettings);
        await tester.ensureVisible(settingsLink);
        await tester.tap(settingsLink);
        await tester.pumpAndSettle();

        Navigator.of(tester.element(find.byType(BatteryCareProfilesCard)))
            .pop();
        await tester.pumpAndSettle();
        final reportLink = find.text(l10n.careReportTitle);
        await tester.ensureVisible(reportLink);
        await tester.tap(reportLink);
        await tester.pumpAndSettle();
        expect(find.byType(BatteryCareReportScreen), findsOneWidget);
        expect(find.text(l10n.careReportSummary), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'locale: $language');
      }
      expect(notificationVisits, languages.length);
    },
  );
}
