import 'dart:typed_data';

import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/launcher_state.dart';
import 'package:flauncher/widgets/settings/accessibility_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flauncher/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:flauncher/widgets/settings/startup_app_page.dart';
import 'package:provider/provider.dart';

import 'package:flauncher/providers/settings_service.dart';
import '../../mocks.dart';
import '../../mocks.mocks.dart';

void main() {
  setUpAll(() async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.window.physicalSizeTestValue = Size(1280, 720);
    binding.window.devicePixelRatioTestValue = 1.0;
    binding.platformDispatcher.textScaleFactorTestValue = 0.8;
  });

  testWidgets("AccessibilityPage renders correctly when default launcher", (tester) async {
    final appsService = MockAppsService();
    final launcherState = LauncherState();
    final settingsService = MockSettingsService();

    when(appsService.isDefaultLauncher()).thenAnswer((_) async => true);
    when(settingsService.appHighlightAnimationEnabled).thenReturn(true);
    when(settingsService.startOnBoot).thenReturn(false);
    when(settingsService.startupApp).thenReturn("");
    when(settingsService.startupAppOnWake).thenReturn(true);
    when(settingsService.startupAppOnScreensaverEnd).thenReturn(false);
    when(settingsService.accentColorHex).thenReturn("7C4DFF");

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppsService>.value(value: appsService),
          ChangeNotifierProvider<LauncherState>.value(value: launcherState),
          ChangeNotifierProvider<SettingsService>.value(value: settingsService),
        ],
        builder: (_, __) => MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: AccessibilityPage()),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text("Accessibility"), findsOneWidget);
    expect(find.text("LTvLauncher is the default launcher"), findsOneWidget);
    expect(find.text("Set as default launcher"), findsOneWidget);
  });

  testWidgets("AccessibilityPage renders correctly when not default launcher", (tester) async {
    final appsService = MockAppsService();
    final launcherState = LauncherState();
    final settingsService = MockSettingsService();

    when(appsService.isDefaultLauncher()).thenAnswer((_) async => false);
    when(settingsService.appHighlightAnimationEnabled).thenReturn(true);
    when(settingsService.startOnBoot).thenReturn(false);
    when(settingsService.startupApp).thenReturn("");
    when(settingsService.startupAppOnWake).thenReturn(true);
    when(settingsService.startupAppOnScreensaverEnd).thenReturn(false);
    when(settingsService.accentColorHex).thenReturn("7C4DFF");

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppsService>.value(value: appsService),
          ChangeNotifierProvider<LauncherState>.value(value: launcherState),
          ChangeNotifierProvider<SettingsService>.value(value: settingsService),
        ],
        builder: (_, __) => MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: AccessibilityPage()),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text("Accessibility"), findsOneWidget);
    expect(find.text("LTvLauncher is not the default launcher"), findsOneWidget);
  });

  group("start-up app", () {
    late MockAppsService appsService;
    late SettingsService settingsService;

    setUp(() async {
      SharedPreferencesStorePlatform.instance = InMemorySharedPreferencesStore.empty();
      final sharedPreferences = await SharedPreferences.getInstance();
      await sharedPreferences.clear();
      settingsService = SettingsService(sharedPreferences);
      appsService = MockAppsService();
      when(appsService.isDefaultLauncher()).thenAnswer((_) async => true);
      when(appsService.applications).thenReturn([
        fakeApp(packageName: "com.example.zeta", name: "Zeta TV"),
        fakeApp(packageName: "com.example.alpha", name: "Alpha TV"),
      ]);
      when(appsService.getApp("com.example.alpha")).thenReturn(fakeApp(packageName: "com.example.alpha", name: "Alpha TV"));
      when(appsService.getAppIcon(any)).thenAnswer((_) async => Uint8List(0));
    });

    Future<void> pumpPage(WidgetTester tester, Widget page) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppsService>.value(value: appsService),
            ChangeNotifierProvider<LauncherState>.value(value: LauncherState()),
            ChangeNotifierProvider<SettingsService>.value(value: settingsService),
          ],
          builder: (_, __) => MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: page),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets("AccessibilityPage shows start-up app options with defaults", (tester) async {
      await pumpPage(tester, const AccessibilityPage());

      expect(find.text("Start-up app"), findsOneWidget);
      expect(find.text("None"), findsOneWidget);
      await tester.scrollUntilVisible(find.text("Also when the screensaver ends"), 100);
      expect(find.text("Also when waking from sleep"), findsOneWidget);
      expect(find.text("Also when the screensaver ends"), findsOneWidget);
      expect(find.byType(Switch), findsNWidgets(2));
      expect(tester.widgetList<Switch>(find.byType(Switch)).map((s) => s.value), [true, false]);
    });

    testWidgets("AccessibilityPage toggles wake and screensaver-end options", (tester) async {
      await pumpPage(tester, const AccessibilityPage());

      await tester.scrollUntilVisible(find.text("Also when the screensaver ends"), 100);
      await tester.tap(find.text("Also when waking from sleep"));
      await tester.pumpAndSettle();
      expect(settingsService.startupAppOnWake, isFalse);

      await tester.tap(find.text("Also when the screensaver ends"));
      await tester.pumpAndSettle();
      expect(settingsService.startupAppOnScreensaverEnd, isTrue);
    });

    testWidgets("AccessibilityPage shows the name of the chosen start-up app", (tester) async {
      await settingsService.setStartupApp("com.example.alpha");
      await pumpPage(tester, const AccessibilityPage());

      expect(find.text("Alpha TV"), findsOneWidget);
      expect(find.text("None"), findsNothing);
    });

    testWidgets("StartupAppPage lists apps alphabetically and stores the selection", (tester) async {
      await pumpPage(tester, const StartupAppPage());

      expect(find.text("None"), findsOneWidget);
      expect(tester.getTopLeft(find.text("Alpha TV")).dy, lessThan(tester.getTopLeft(find.text("Zeta TV")).dy));

      await tester.tap(find.text("Zeta TV"));
      await tester.pumpAndSettle();
      expect(settingsService.startupApp, "com.example.zeta");

      await tester.tap(find.text("None"));
      await tester.pumpAndSettle();
      expect(settingsService.startupApp, "");
    });
  });
}
