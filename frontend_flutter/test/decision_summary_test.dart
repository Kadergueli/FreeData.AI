import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freedata_ai/l10n/app_locale.dart';
import 'package:freedata_ai/widgets/decision_summary.dart';

Map<String, dynamic> _rec(num prudentNet, num centralNet, {num? mape}) => {
      'breakeven_price_xaf_kg': 300,
      'invested_xaf': 1000000,
      'historical_mape_pct': mape,
      'scenarios': [
        {'sell_price_xaf_kg': 280, 'net_profit_xaf': prudentNet},
        {'sell_price_xaf_kg': 330, 'net_profit_xaf': centralNet},
        {'sell_price_xaf_kg': 400, 'net_profit_xaf': 300000},
      ],
    };

Map<String, dynamic> _farm(
        {num opex = 500000, num low = -50000, num central = 200000}) =>
    {
      'opex_total_xaf': opex,
      'breakeven_price_opex_xaf_kg': 150,
      'yield_kg_ha': 1000,
      'breakeven_yield_kg_ha': 600,
      'opex_breakdown': [
        {'category': 'Engrais', 'total_xaf': 300000},
        {'category': 'Main-d’œuvre', 'total_xaf': 200000},
      ],
      'scenarios': [
        {'farmgate_price_xaf_kg': 130, 'net_profit_after_capex_xaf': low},
        {'farmgate_price_xaf_kg': 200, 'net_profit_after_capex_xaf': central},
        {'farmgate_price_xaf_kg': 260, 'net_profit_after_capex_xaf': 400000},
      ],
    };

void main() {
  test('campagne : trois niveaux de verdict', () {
    expect(campaignDecision(_rec(10000, 80000))!.level, DecisionLevel.solid);
    expect(campaignDecision(_rec(-40000, 80000))!.level, DecisionLevel.fragile);
    expect(
        campaignDecision(_rec(-90000, -5000))!.level, DecisionLevel.negative);
    expect(campaignDecision(null), isNull);
  });

  test('campagne : marge inférieure à l’erreur de prévision signalée', () {
    final d = campaignDecision(_rec(-40000, 80000, mape: 25))!;
    expect(d.risks.any((r) => r.contains('erreur habituelle')), isTrue);
    final d2 = campaignDecision(_rec(-40000, 80000, mape: 5))!;
    expect(d2.risks.any((r) => r.contains('erreur habituelle')), isFalse);
  });

  test('exploitation : verdicts et coûts incomplets', () {
    expect(farmDecision(_farm())!.level, DecisionLevel.fragile);
    expect(farmDecision(_farm(low: 10000))!.level, DecisionLevel.solid);
    expect(farmDecision(_farm(central: -1))!.level, DecisionLevel.negative);
    expect(farmDecision(_farm(opex: 0))!.level, DecisionLevel.incomplete);
  });

  test('exploitation : poste de coût dominant signalé', () {
    final d = farmDecision(_farm())!;
    expect(d.risks.any((r) => r.contains('Engrais')), isTrue);
  });

  testWidgets('carte de décision affiche verdict et vérifications',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DecisionSummaryCard(
              summary: campaignDecision(_rec(-40000, 80000))!),
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('decision-summary')), findsOneWidget);
    expect(find.textContaining('seulement si le prix se maintient'),
        findsOneWidget);
    expect(find.textContaining('À vérifier'), findsOneWidget);
  });

  test('verdict et vérifications en anglais', () {
    AppLocale.setForTest('en');
    addTearDown(() => AppLocale.setForTest('fr'));
    final d = campaignDecision(_rec(-40000, 80000))!;
    expect(d.title, 'Profitable only if the price holds');
    expect(d.checks.first, startsWith('Ask 2 or 3 sellers'));
    final f = farmDecision(_farm(opex: 0))!;
    expect(f.title, 'Costs to complete');
  });
}
