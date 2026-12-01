import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:freedata_ai/screens/farm_operating_account_screen.dart';
import 'package:freedata_ai/services/api_service.dart';

class _FarmAccountFakeApi extends ApiService {
  int calls = 0;
  double? lastInterestRatePct;
  double? lastLoanAmountXaf;

  @override
  Future<Map<String, dynamic>> computeFarmOperatingAccount({
    required String province,
    required String cropId,
    required double areaHectares,
    double? targetYieldKgHa,
    double farmgateDiscountPct = 8.0,
    double seedCostPerHaXaf = 0,
    double fertilizerCostPerHaXaf = 0,
    double laborCostPerHaXaf = 0,
    double landPrepIrrigationPerHaXaf = 0,
    double harvestPostharvestPerHaXaf = 0,
    double otherOpexPerHaXaf = 0,
    double capexTotalXaf = 0,
    double loanAmountXaf = 0,
    double interestRatePct = 0,
  }) async {
    calls++;
    lastInterestRatePct = interestRatePct;
    lastLoanAmountXaf = loanAmountXaf;
    return <String, dynamic>{};
  }
}

Future<void> _selectFarmContext(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('farm-province-dropdown')));
  await tester.pumpAndSettle();
  final salamat = find.text('Salamat').last;
  await tester.ensureVisible(salamat);
  await tester.tap(salamat);
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('farm-crop-dropdown')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mil').last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('farm account rejects NaN area before calling the API',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final api = _FarmAccountFakeApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FarmOperatingAccountScreen(apiService: api),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _selectFarmContext(tester);

    await tester.enterText(
      find.widgetWithText(TextField, 'Superficie (ha)'),
      'NaN',
    );
    final calculate = find.text('Calculer le Compte d’Exploitation');
    await tester.scrollUntilVisible(
      calculate,
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(calculate);
    await tester.pumpAndSettle();

    expect(find.textContaining('nombre fini'), findsOneWidget);
    expect(api.calls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('farm account rejects infinite CAPEX before calling the API',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final api = _FarmAccountFakeApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FarmOperatingAccountScreen(apiService: api),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _selectFarmContext(tester);

    await tester.enterText(
      find.widgetWithText(TextField, 'Superficie (ha)'),
      '2',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Décote bord-champ (%)'),
      '8',
    );
    for (final entry in <String, String>{
      'Semences / ha (FCFA)': '0',
      'Engrais & phyto / ha (FCFA)': '0',
      'Main-d’œuvre / ha (FCFA)': '0',
      'Labour & irrigation / ha (FCFA)': '0',
      'Récolte & sacs / ha (FCFA)': '0',
      'Autres charges / ha (FCFA)': '0',
    }.entries) {
      await tester.enterText(
        find.widgetWithText(TextField, entry.key),
        entry.value,
      );
    }
    await tester.enterText(
      find.widgetWithText(TextField, 'CAPEX initial (FCFA, 0 si aucun)'),
      'Infinity',
    );
    final calculate = find.text('Calculer le Compte d’Exploitation');
    await tester.scrollUntilVisible(
      calculate,
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(calculate);
    await tester.pumpAndSettle();

    expect(find.textContaining('nombre fini'), findsOneWidget);
    expect(api.calls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('farm account no longer invents area or discount',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final api = _FarmAccountFakeApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FarmOperatingAccountScreen(apiService: api),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _selectFarmContext(tester);

    final calculate = find.text('Calculer le Compte d’Exploitation');
    await tester.scrollUntilVisible(
      calculate,
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(calculate);
    await tester.pumpAndSettle();

    expect(find.textContaining('Renseignez le champ'), findsOneWidget);
    expect(api.calls, 0);
  });

  testWidgets(
    'farm account requires explicit OPEX entries instead of generic defaults',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final api = _FarmAccountFakeApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FarmOperatingAccountScreen(apiService: api),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _selectFarmContext(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Superficie (ha)'),
        '2',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Décote bord-champ (%)'),
        '8',
      );
      final calculate = find.text('Calculer le Compte d’Exploitation');
      await tester.scrollUntilVisible(
        calculate,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(calculate);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Renseignez le champ « Semences / ha'),
        findsOneWidget,
      );
      expect(api.calls, 0);

      for (final entry in <String, String>{
        'Semences / ha (FCFA)': '0',
        'Engrais & phyto / ha (FCFA)': '0',
        'Main-d’œuvre / ha (FCFA)': '0',
        'Labour & irrigation / ha (FCFA)': '0',
        'Récolte & sacs / ha (FCFA)': '0',
        'Autres charges / ha (FCFA)': '0',
      }.entries) {
        await tester.enterText(
          find.widgetWithText(TextField, entry.key),
          entry.value,
        );
      }
      await tester.enterText(
        find.widgetWithText(TextField, 'CAPEX initial (FCFA, 0 si aucun)'),
        '0',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Prêt demandé (FCFA, 0 si aucun)'),
        '0',
      );
      await tester.tap(calculate);
      await tester.pumpAndSettle();
      expect(api.calls, 1);
      expect(api.lastInterestRatePct, 0);
      expect(api.lastLoanAmountXaf, 0);
    },
  );
  testWidgets(
    'farm account requires an interest rate when a loan is requested',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final api = _FarmAccountFakeApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: FarmOperatingAccountScreen(apiService: api)),
        ),
      );
      await tester.pumpAndSettle();

      await _selectFarmContext(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Superficie (ha)'),
        '2',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Décote bord-champ (%)'),
        '8',
      );
      for (final label in <String>[
        'Semences / ha (FCFA)',
        'Engrais & phyto / ha (FCFA)',
        'Main-d’œuvre / ha (FCFA)',
        'Labour & irrigation / ha (FCFA)',
        'Récolte & sacs / ha (FCFA)',
        'Autres charges / ha (FCFA)',
      ]) {
        await tester.enterText(find.widgetWithText(TextField, label), '0');
      }
      await tester.enterText(
        find.widgetWithText(TextField, 'CAPEX initial (FCFA, 0 si aucun)'),
        '0',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Prêt demandé (FCFA, 0 si aucun)'),
        '100000',
      );

      final calculate = find.text('Calculer le Compte d’Exploitation');
      await tester.scrollUntilVisible(
        calculate,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(calculate);
      await tester.pumpAndSettle();

      expect(find.textContaining('Taux intérêt'), findsOneWidget);
      expect(api.calls, 0);

      await tester.enterText(
        find.widgetWithText(TextField, 'Taux du prêt (%)'),
        '12',
      );
      await tester.tap(calculate);
      await tester.pumpAndSettle();

      expect(api.calls, 1);
      expect(api.lastLoanAmountXaf, 100000);
      expect(api.lastInterestRatePct, 12);
    },
  );
  testWidgets(
    'farm account does not preselect a province or crop',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final api = _FarmAccountFakeApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: FarmOperatingAccountScreen(apiService: api)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Choisir une province'), findsOneWidget);
      expect(find.text('Choisir une culture'), findsOneWidget);

      final calculate = find.text('Calculer le Compte d’Exploitation');
      await tester.scrollUntilVisible(
        calculate,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(calculate);
      await tester.pumpAndSettle();

      expect(find.textContaining('Sélectionnez la province'), findsOneWidget);
      expect(api.calls, 0);
    },
  );
}
