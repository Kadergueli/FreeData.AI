import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:freedata_ai/screens/agriculture_screen.dart';
import 'package:freedata_ai/screens/analytics_screen.dart';
import 'package:freedata_ai/screens/campaign_plan_screen.dart';
import 'package:freedata_ai/screens/farm_operating_account_screen.dart';
import 'package:freedata_ai/screens/forecast_screen.dart';
import 'package:freedata_ai/screens/passport_screen.dart';
import 'package:freedata_ai/screens/settings_screen.dart';
import 'package:freedata_ai/screens/subscription_screen.dart';
import 'package:freedata_ai/screens/support_screen.dart';
import 'package:freedata_ai/services/api_service.dart';

/// Contrat « mobile d'abord » : sur un petit téléphone (360 px) avec un texte
/// agrandi à 130 %, aucun écran principal ne doit déborder.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final screens = <String, Widget Function(ApiService)>{
    'campagne': (api) => CampaignPlanScreen(apiService: api),
    'compte d’exploitation': (api) =>
        FarmOperatingAccountScreen(apiService: api),
    'agriculture': (api) => AgricultureScreen(apiService: api),
    'passeport': (api) => PassportScreen(apiService: api),
    'prévisions': (api) => ForecastScreen(apiService: api),
    'analyses': (api) => AnalyticsScreen(apiService: api),
    'support': (api) => SupportScreen(apiService: api),
    'abonnement': (api) => SubscriptionScreen(apiService: api),
    'réglages': (api) => SettingsScreen(apiService: api),
  };

  for (final entry in screens.entries) {
    testWidgets('écran ${entry.key} sans débordement à 360 px / texte 130 %',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final errors = <String>[];
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        if (errors.length < 3) {
          errors.add(details.toString());
        }
        previous?.call(details);
      };
      addTearDown(() => FlutterError.onError = previous);

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(body: entry.value(ApiService())),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      if (errors.isNotEmpty) {
        // ignore: avoid_print
        print('OVERFLOW ${entry.key}: ${errors.join('\n----\n')}');
      }
      expect(tester.takeException(), isNull);

      // Parcourt la page pour construire aussi les blocs hors écran.
      final scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().isNotEmpty) {
        for (var i = 0; i < 6; i++) {
          await tester.drag(scrollables.first, const Offset(0, -600),
              warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
