import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:freedata_ai/screens/campaign_plan_screen.dart';
import 'package:freedata_ai/services/api_service.dart';

class _CampaignFakeApi extends ApiService {
  int calls = 0;

  @override
  Future<Map<String, dynamic>> computeCampaignPlan({
    required double capitalXaf,
    required String originProvince,
    String entrepreneurStatus = 'petit_commercant',
    String? cropId,
    int? holdingMonths,
    double coroWeightKg = 2.5,
    double transportPerBagXaf = 0,
    double storagePerBagMonthXaf = 0,
    double lossPct = 0,
  }) async {
    calls++;
    return <String, dynamic>{};
  }
}

Future<void> _selectCampaignContext(WidgetTester tester) async {
  await tester.tap(find.text('Petit commerçant'));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('campaign-province-dropdown')));
  await tester.pumpAndSettle();
  final salamat = find.text('Salamat').last;
  await tester.ensureVisible(salamat);
  await tester.tap(salamat);
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('campaign-crop-dropdown')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Auto (meilleure opportunité)').last);
  await tester.pumpAndSettle();

  await tester.enterText(
    find.widgetWithText(TextField, 'Poids du coro (kg)'),
    '2.5',
  );
}

void main() {

  testWidgets(
    'campaign plan does not preselect an activity, province or crop',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final api = _CampaignFakeApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CampaignPlanScreen(apiService: api)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Choisir une province'), findsOneWidget);
      expect(find.text('Choisir une culture ou Auto'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, 'Petit commerçant'),
            )
            .selected,
        isFalse,
      );

      final simulate = find.text('Simuler mon Plan de Campagne');
      await tester.scrollUntilVisible(
        simulate,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(simulate);
      await tester.pumpAndSettle();

      expect(
        find.text('Sélectionnez votre profil d’activité.'),
        findsOneWidget,
      );
      expect(api.calls, 0);
    },
  );

  testWidgets(
    'campaign plan requires explicit transport, storage and loss assumptions',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final api = _CampaignFakeApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CampaignPlanScreen(apiService: api)),
        ),
      );
      await tester.pumpAndSettle();

      await _selectCampaignContext(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Capital réellement disponible (FCFA)'),
        '250000',
      );
      final simulate = find.text('Simuler mon Plan de Campagne');
      await tester.scrollUntilVisible(
        simulate,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(simulate);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Renseignez le transport par sac'),
        findsOneWidget,
      );
      expect(api.calls, 0);

      await tester.enterText(
        find.widgetWithText(TextField, 'Transport / sac (XAF)'),
        '0',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Stockage / sac / mois (XAF)'),
        '0',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Pertes (%)'),
        '0',
      );
      await tester.tap(simulate);
      await tester.pumpAndSettle();

      expect(api.calls, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
