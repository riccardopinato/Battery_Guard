import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/screens/settings_screen.dart';
import 'package:battery_guard/services/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('temperature slider announces its setting and °C in $locale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final semantics = tester.ensureSemantics();
      try {
        final controller = AppController();
        // This fixture does not exercise the unrelated mobile consent plugin.
        controller.premium
          ..loading = false
          ..isPro = true;
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(body: SettingsScreen(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();

        final slider = find.byType(Slider);
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        final l10n = AppLocalizations.of(tester.element(slider));
        final node = tester.semantics
            .simulatedAccessibilityTraversal()
            .map((node) => node.getSemanticsData())
            .singleWhere(
              (data) =>
                  data.hasAction(SemanticsAction.increase) &&
                  data.hasAction(SemanticsAction.decrease),
            );
        final value = controller.config.temperatureThresholdC;
        String spoken(double celsius) =>
            '${l10n.maxTemperature}: ${celsius.toStringAsFixed(0)} °C';

        expect(node.value, spoken(value));
        expect(node.increasedValue, spoken(value + 1));
        expect(node.decreasedValue, spoken(value - 1));
        expect(node.hasAction(SemanticsAction.increase), isTrue);
        expect(node.hasAction(SemanticsAction.decrease), isTrue);
      } finally {
        semantics.dispose();
      }
    });
  }
}
