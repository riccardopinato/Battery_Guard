import 'package:battery_guard/l10n/generated/app_localizations.dart';
import 'package:battery_guard/services/battery_care_profile_store.dart';
import 'package:battery_guard/widgets/battery_care_profiles_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('com.riccardopinato.batteryguard/control');

Widget _page({
  required Key key,
  Future<void> Function()? open,
  Locale locale = const Locale('en'),
  TargetPlatform platform = TargetPlatform.android,
}) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: Scaffold(
    body: ListView(
      children: [
        BatteryCareProfilesCard(
          key: key,
          onOpenNotificationSettings: open,
          store: PlatformBatteryCareProfileStore(targetPlatform: platform),
        ),
      ],
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
  });

  BatteryCareProfile? selected(WidgetTester tester) => tester
      .widget<RadioGroup<BatteryCareProfile>>(
        find.byType(RadioGroup<BatteryCareProfile>),
      )
      .groupValue;

  testWidgets(
    'selection persists through the channel without applying alerts',
    (tester) async {
      String? stored = 'daily';
      final methods = <String>[];
      var opened = 0;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        methods.add(call.method);
        switch (call.method) {
          case 'getBatteryCareProfile':
            return stored;
          case 'setBatteryCareProfile':
            stored = call.arguments as String;
            return null;
          default:
            throw PlatformException(code: 'unexpected', message: call.method);
        }
      });
      Future<void> open() async {
        opened++;
      }

      await tester.pumpWidget(_page(key: const ValueKey(1), open: open));
      await tester.pumpAndSettle();
      expect(selected(tester), BatteryCareProfile.daily);
      expect(find.text('Daily'), findsOneWidget);
      expect(find.text('Longevity'), findsOneWidget);
      expect(find.text('Night'), findsOneWidget);
      await tester.tap(find.text('Longevity'));
      await tester.pumpAndSettle();
      expect(stored, 'longevity');
      await tester.tap(find.text('Night'));
      await tester.pumpAndSettle();
      expect(stored, 'night');
      expect(selected(tester), BatteryCareProfile.night);
      expect(opened, 0);
      expect(methods, [
        'getBatteryCareProfile',
        'setBatteryCareProfile',
        'setBatteryCareProfile',
      ]);
      await tester.pumpWidget(_page(key: const ValueKey(2), open: open));
      await tester.pumpAndSettle();
      expect(selected(tester), BatteryCareProfile.night);
      await tester.tap(find.text('Open notification settings'));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(methods.last, 'getBatteryCareProfile');
    },
  );

  testWidgets(
    'read failure offers a retry; save failure keeps the old choice',
    (tester) async {
      var reads = 0;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        switch (call.method) {
          case 'getBatteryCareProfile':
            if (++reads == 1) throw PlatformException(code: 'read_failed');
            return 'daily';
          case 'setBatteryCareProfile':
            throw PlatformException(code: 'write_failed');
          default:
            throw PlatformException(code: 'unexpected');
        }
      });
      await tester.pumpWidget(_page(key: const ValueKey('failure')));
      await tester.pumpAndSettle();
      expect(
        find.text("Couldn't load your saved profile. Try again."),
        findsOneWidget,
      );
      expect(
        tester
            .widgetList<RadioListTile<BatteryCareProfile>>(
              find.byType(RadioListTile<BatteryCareProfile>),
            )
            .every((tile) => tile.enabled == false),
        isTrue,
      );
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(selected(tester), BatteryCareProfile.daily);
      await tester.tap(find.text('Night'));
      await tester.pumpAndSettle();
      expect(selected(tester), BatteryCareProfile.daily);
      expect(
        find.text("Couldn't save the profile. Your previous choice was kept."),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'preview is session-only and remains readable at narrow 150% text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var nativeCalls = 0;
      messenger.setMockMethodCallHandler(_channel, (_) async {
        nativeCalls++;
        return null;
      });
      await tester.pumpWidget(
        _page(
          key: const ValueKey('preview'),
          locale: const Locale('de'),
          platform: TargetPlatform.linux,
          open: () async => throw StateError('preview must not open settings'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Akkupflegeprofile'), findsOneWidget);
      expect(
        find.text(
          'In dieser Vorschau gilt deine Auswahl nur für die aktuelle Sitzung.',
        ),
        findsOneWidget,
      );
      expect(find.text('Benachrichtigungseinstellungen öffnen'), findsNothing);
      final night = find.text('Nacht').hitTestable();
      await tester.scrollUntilVisible(night, 120);
      await tester.pumpAndSettle();
      await tester.tap(night);
      await tester.pumpAndSettle();
      expect(selected(tester), BatteryCareProfile.night);
      expect(nativeCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
