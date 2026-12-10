import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:freedata_ai/screens/market_pro_screen.dart';
import 'package:freedata_ai/screens/farm_operating_account_screen.dart';
import 'package:freedata_ai/screens/campaign_plan_screen.dart';
import 'package:freedata_ai/services/api_service.dart';

class _MarketRadarApi extends ApiService {
  @override
  bool can(String capability) => capability == 'agro_pro';

  int arbitrageCalls = 0;
  int watchlistCreateCalls = 0;

  @override
  Future<Map<String, dynamic>> createMarketWatchlist({
    required String cropId,
    required double thresholdXafKg,
    String direction = 'above',
    String province = '',
  }) async {
    watchlistCreateCalls++;
    return {'watch_id': 'test-watch'};
  }

  @override
  Future<Map<String, dynamic>> getMarketProOverview({String? cropId}) async => {
        'validated_forecasts': const [],
        'arbitrage': const [],
        'watchlists': const [],
      };

  @override
  Future<Map<String, dynamic>> getSpatialArbitrage({
    required String cropId,
    double? transportCostXafKg,
    double? tonnage,
  }) async {
    arbitrageCalls++;
    return {
      'status': 'ok',
      'forecast_month': '2026-11',
      'historical_mape_pct': 12.3,
      'routes': [
        {
          'origin_province': 'Salamat',
          'dest_province': "N'Djamena",
          'net_margin_xaf_kg': 45,
          'estimated_net_margin_xaf': 450000,
          'roi_pct': 18,
        },
      ],
    };
  }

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
  }) async =>
      {
        'label_fr': 'Mil',
        'province': province,
        'area_hectares': areaHectares,
        'production_kg': 2000,
        'yield_kg_ha': 1000,
        'yield_source': 'saisie utilisateur',
        'opex_total_xaf': 200000,
        'capex_total_xaf': capexTotalXaf,
        'total_investment_xaf': 200000 + capexTotalXaf,
        'breakeven_price_opex_xaf_kg': 100,
        'breakeven_yield_kg_ha': 500,
        'opex_breakdown': const [],
        'investor_readiness_notes': const ['Prix de vente à confirmer.'],
        'history_data_scope': 'commodity_fallback',
        'forecast_data_scope': 'province',
        'used_nonlocal_fallback': true,
        'history_source_provinces': const ['Mandoul'],
        'forecast_source_provinces': const ['Salamat'],
        'history_observations': 8,
        'forecast_observations': 1,
        'scenarios': [
          {
            'id': 'central_ml',
            'label': 'Central',
            'data_scope': 'province',
            'source_provinces': const ['Salamat'],
            'farmgate_price_xaf_kg': 180,
            'gross_revenue_xaf': 360000,
            'ebitda_margin_xaf': 160000,
            'net_profit_after_capex_xaf': 120000,
            'roi_on_opex_pct': 60,
            'dscr': 1.4,
          },
        ],
      };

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
  }) async =>
      {
        'origin_province': originProvince,
        'entrepreneur_label': 'Petit commerçant',
        'recommended_plan': {
          'label_fr': 'Mil',
          'timing_signal': 'fenetre_achat',
          'timing_label': 'Fenêtre d’achat',
          'percentile_rank_pct': 25,
          'bags_count': 10,
          'coros_equiv': 20,
          'coro_weight_kg': coroWeightKg,
          'buy_price_xaf_kg': 150,
          'buy_price_bag_100kg_xaf': 15000,
          'breakeven_price_xaf_kg': 180,
          'cash_reserve_xaf': 100000,
          'cheapest_months': ['Juin'],
          'peak_months': ['Novembre'],
          'holding_months': holdingMonths ?? 2,
          'target_exit_month': 'Août',
          'whatsapp_summary': 'Plan test',
          'scenarios': [
            {
              'label': 'Central',
              'sell_price_xaf_kg': 250,
              'net_profit_xaf': 200000,
              'roi_pct': 40,
            },
          ],
        },
        'strategic_advice': const [],
        'all_opportunities': const [],
      };

  @override
  Future<Map<String, dynamic>> getAgroCampaignRadar() async => {
        'summary': {
          'hubs_count': 1,
          'double_vulnerability_count': 1,
        },
        'hubs': [
          {
            'region': 'Moundou',
            'province': 'Logone Occidental',
            'root_anomaly_pct': 18.5,
            'critical_july_aug_years': 3,
            'dry_year_freq_pct': 25,
            'best_crop': {
              'label_fr': 'Sorgho rouge',
              'ca_per_ha_xaf': 420000,
            },
            'credit_risk_level': 'Élevé',
            'double_vulnerability': true,
          },
        ],
      };
}

class _CampaignNoRecommendationApi extends _MarketRadarApi {
  int campaignCalls = 0;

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
    campaignCalls++;
    return {
      'origin_province': originProvince,
      'recommended_plan': null,
      'recommendation_message':
          'Aucune opportunité viable selon les hypothèses.',
      'all_opportunities': [
        {
          'label_fr': 'Mil',
          'recommendation_status': 'negative_central_margin',
          'buy_price_xaf_kg': 250,
          'bags_count': 10,
          'breakeven_price_xaf_kg': 280,
          'data_scope': 'province',
          'used_nonlocal_fallback': false,
          'forecast_month': '2026-11',
          'last_observed_month': '2026-10',
          'scenarios': [
            {
              'label': 'Central',
              'sell_price_xaf_kg': 260,
              'net_profit_xaf': -20000,
              'roi_pct': -8,
            },
          ],
        },
      ],
      'strategic_advice': const [],
    };
  }
}

Future<void> _selectCampaignContext(
  WidgetTester tester, {
  String province = 'Salamat',
}) async {
  await tester.tap(find.text('Petit commerçant'));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('campaign-province-dropdown')));
  await tester.pumpAndSettle();
  final provinceOption = find.text(province).last;
  await tester.ensureVisible(provinceOption);
  await tester.tap(provinceOption);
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

Future<void> _expandMarketProSection(
  WidgetTester tester,
  String title,
) async {
  final scrollable = find.byType(Scrollable).first;
  await tester.drag(scrollable, const Offset(0, 5000), warnIfMissed: false);
  await tester.pumpAndSettle();
  final heading = find.text(title);
  await tester.scrollUntilVisible(
    heading,
    220,
    scrollable: scrollable,
  );
  await tester.tap(heading);
  await tester.pumpAndSettle();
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

class _InsufficientArbitrageApi extends _MarketRadarApi {
  @override
  Future<Map<String, dynamic>> getSpatialArbitrage({
    required String cropId,
    double? transportCostXafKg,
    double? tonnage,
  }) async =>
      {
        'status': 'insufficient_data',
        'status_message':
            'Aucun mois de prévision commun à au moins deux provinces.',
        'forecast_month': null,
        'routes': const [],
      };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Market PRO has no overflow on a 360 px phone with 130 % text',
      (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    final api = _MarketRadarApi();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: MarketProScreen(apiService: api),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Simuler un arbitrage'), findsOneWidget);
    expect(find.text('Écarts inter-provinces : 0'), findsOneWidget);
    expect(
      find.text('Alertes sur prix prévu : 0 · déclenchées : 0'),
      findsOneWidget,
    );
    expect(find.text('Radar national Agro-Marché'), findsOneWidget);

    // ExpansionTile may keep collapsed descendants in the widget tree.
    // Assert the configured initial state rather than assuming hidden
    // descendants are absent from finders.
    for (final key in [
      'market-pro-arbitrage-simulator',
      'market-pro-observed-spreads',
      'market-pro-forecast-alerts',
      'market-pro-campaign-radar',
    ]) {
      final tile = tester.widget<ExpansionTile>(
        find.byKey(PageStorageKey<String>(key)),
      );
      expect(tile.initiallyExpanded, isFalse, reason: key);
    }
    expect(tester.takeException(), isNull);
    for (var i = 0; i < 25; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -500),
          warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }

    for (final section in [
      'Simuler un arbitrage',
      'Écarts inter-provinces : 0',
      'Alertes sur prix prévu : 0 · déclenchées : 0',
      'Radar national Agro-Marché',
    ]) {
      await _expandMarketProSection(tester, section);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Market PRO rejects non-finite watchlist thresholds',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    final api = _MarketRadarApi();
    await tester.pumpWidget(
      MaterialApp(home: MarketProScreen(apiService: api)),
    );
    await tester.pumpAndSettle();

    await _expandMarketProSection(
      tester,
      'Alertes sur prix prévu : 0 · déclenchées : 0',
    );
    final threshold = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'Seuil (XAF/kg)',
    );
    await tester.scrollUntilVisible(
      threshold,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(threshold, 'NaN');
    final addAlert = find.text('Ajouter l’alerte');
    await tester.ensureVisible(addAlert);
    await tester.tap(addAlert);
    await tester.pump();

    expect(
      find.text('Saisissez un seuil fini en XAF/kg supérieur à 0.'),
      findsOneWidget,
    );
    expect(api.watchlistCreateCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Market PRO rejects non-finite transport input before arbitrage',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    final api = _MarketRadarApi();
    await tester.pumpWidget(
      MaterialApp(home: MarketProScreen(apiService: api)),
    );
    await tester.pumpAndSettle();

    await _expandMarketProSection(tester, 'Simuler un arbitrage');
    final transport = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'Transport réel (XAF/kg)',
    );
    await tester.scrollUntilVisible(
      transport,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(transport, 'Infinity');
    final calculate = find.text('Calculer écart / marge');
    await tester.ensureVisible(calculate);
    await tester.tap(calculate);
    await tester.pump();

    expect(
      find.text(
        'Le coût de transport doit être un nombre fini positif ou nul.',
      ),
      findsOneWidget,
    );
    expect(api.arbitrageCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('campaign plan shows why an opportunity was rejected',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    final api = _CampaignNoRecommendationApi();
    await tester.pumpWidget(
      MaterialApp(home: CampaignPlanScreen(apiService: api)),
    );
    await tester.pumpAndSettle();

    await _selectCampaignContext(tester);

    await tester.enterText(find.byType(TextField).first, '1000000');
    for (final label in [
      'Transport / sac (XAF)',
      'Stockage / sac / mois (XAF)',
      'Pertes (%)',
    ]) {
      await tester.enterText(
        find.widgetWithText(TextField, label),
        '0',
      );
    }
    final simulate = find.text('Simuler mon Plan de Campagne');
    await tester.ensureVisible(simulate);
    await tester.tap(simulate);
    await tester.pumpAndSettle();

    expect(find.text('Diagnostic des cultures évaluées'), findsOneWidget);
    expect(find.text('Marge centrale négative'), findsOneWidget);
    expect(find.textContaining('résultat -20 000 FCFA'), findsOneWidget);
    expect(
        find.textContaining('Période de prévision : 2026-11'), findsOneWidget);
    expect(api.campaignCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'campaign plan rejects missing capital instead of simulating defaults',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    final api = _CampaignNoRecommendationApi();
    await tester.pumpWidget(
      MaterialApp(home: CampaignPlanScreen(apiService: api)),
    );
    await tester.pumpAndSettle();

    await _selectCampaignContext(tester, province: 'Batha');

    final simulate = find.text('Simuler mon Plan de Campagne');
    await tester.ensureVisible(simulate);
    await tester.tap(simulate);
    await tester.pumpAndSettle();

    expect(find.text('Saisissez un capital valide supérieur à 0 FCFA.'),
        findsOneWidget);
    expect(api.campaignCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('radar uses readable metric cards on narrow screens',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    await tester.pumpWidget(
      MaterialApp(home: MarketProScreen(apiService: _MarketRadarApi())),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('indicative-banner')), findsOneWidget);
    await _expandMarketProSection(tester, 'Radar national Agro-Marché');
    final radarHub = find.text('Moundou');
    await tester.scrollUntilVisible(
      radarHub,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(radarHub, findsOneWidget);
    expect(find.text('Province : Logone Occidental'), findsOneWidget);
    expect(find.text('Anomalie Eau'), findsOneWidget);
    expect(find.text('18.5 %'), findsOneWidget);
    expect(find.text('Années sèches'), findsOneWidget);
    expect(find.text('3 (25 %)'), findsOneWidget);
    expect(find.text('Meilleure Culture'), findsOneWidget);
    expect(find.text('Sorgho rouge'), findsOneWidget);
    expect(find.text('CA / ha (mois suivant)'), findsOneWidget);
    expect(find.text('420000 F'), findsOneWidget);
    expect(find.text('Risque Crédit : Élevé'), findsOneWidget);
    expect(find.text('DOUBLE VULNÉRABILITÉ'), findsOneWidget);
    expect(find.byType(DataTable), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('radar retains the comparison table on wide screens',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    await tester.pumpWidget(
      MaterialApp(home: MarketProScreen(apiService: _MarketRadarApi())),
    );
    await tester.pumpAndSettle();

    await _expandMarketProSection(tester, 'Radar national Agro-Marché');
    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('Pôle / Province'), findsOneWidget);
    expect(find.text('Anomalie Eau'), findsOneWidget);
    expect(find.text('Risque Crédit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'arbitrage displays the shared forecast month and gross-spread caveat',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    await tester.pumpWidget(
      MaterialApp(home: MarketProScreen(apiService: _MarketRadarApi())),
    );
    await tester.pumpAndSettle();

    await _expandMarketProSection(tester, 'Simuler un arbitrage');
    final simulate = find.text('Calculer écart / marge');
    await tester.scrollUntilVisible(
      simulate,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(simulate);
    await tester.pumpAndSettle();

    expect(
        find.text('Période commune de comparaison : 2026-11'), findsOneWidget);
    expect(find.textContaining('L’écart de prix est un indicateur brut'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('arbitrage explains when no shared forecast month is available',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    await tester.pumpWidget(
      MaterialApp(
          home: MarketProScreen(apiService: _InsufficientArbitrageApi())),
    );
    await tester.pumpAndSettle();

    await _expandMarketProSection(tester, 'Simuler un arbitrage');
    final simulate = find.text('Calculer écart / marge');
    await tester.scrollUntilVisible(
      simulate,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(simulate);
    await tester.pumpAndSettle();

    expect(
        find.text(
          'Aucun mois de prévision commun à au moins deux provinces.',
        ),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'arbitrage results can be explained or turned into a business plan by AI',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    String? capturedPrompt;
    await tester.pumpWidget(
      MaterialApp(
        home: MarketProScreen(
          apiService: _MarketRadarApi(),
          onAskAssistant: (prompt) => capturedPrompt = prompt,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _expandMarketProSection(tester, 'Simuler un arbitrage');
    final simulate = find.text('Calculer écart / marge');
    await tester.scrollUntilVisible(
      simulate,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(simulate);
    await tester.pumpAndSettle();

    final explain = find.text('Expliquer avec l’IA');
    await tester.scrollUntilVisible(
      explain,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(explain);
    expect(capturedPrompt, contains('Explique les résultats'));
    expect(capturedPrompt, contains('Salamat'));
    expect(capturedPrompt, contains('marge après transport déclaré'));

    final businessPlan = find.text('Créer un business plan');
    await tester.tap(businessPlan);
    expect(capturedPrompt, contains('business plan agricole professionnel'));
    expect(capturedPrompt,
        contains('demande-le avant de produire les projections'));
  });

  testWidgets(
      'farm operating account results can be explained and planned with AI',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    String? capturedPrompt;
    await tester.pumpWidget(
      MaterialApp(
        home: FarmOperatingAccountScreen(
          apiService: _MarketRadarApi(),
          onSelectPrompt: (prompt) => capturedPrompt = prompt,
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

    for (final label in [
      'Semences / ha (FCFA)',
      'Engrais & phyto / ha (FCFA)',
      'Main-d’œuvre / ha (FCFA)',
      'Labour & irrigation / ha (FCFA)',
      'Récolte & sacs / ha (FCFA)',
      'Autres charges / ha (FCFA)',
    ]) {
      await tester.enterText(
        find.widgetWithText(TextField, label),
        '0',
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

    final calculate = find.text('Calculer le Compte d’Exploitation');
    await tester.scrollUntilVisible(
      calculate,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(calculate);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('farm-price-provenance-notice')),
        findsOneWidget);
    expect(
        find.textContaining('Repli multi-provinces : Mandoul'), findsOneWidget);
    expect(
      find.textContaining('Périmètre du prix : Province sélectionnée'),
      findsOneWidget,
    );

    final explain = find.text('Expliquer avec l’IA');
    await tester.scrollUntilVisible(
      explain,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(explain);
    expect(
        capturedPrompt, contains('Explique le compte d’exploitation agricole'));
    expect(capturedPrompt, contains('marge EBITDA'));
    expect(capturedPrompt, contains('Seuil de rentabilité'));
    expect(capturedPrompt, contains('Périmètre historique des prix'));
    expect(capturedPrompt, contains('Mandoul'));
    expect(capturedPrompt, contains('taux saisi : non applicable'));

    await tester.tap(find.text('Créer un business plan'));
    expect(capturedPrompt, contains('business plan agricole'));
    expect(capturedPrompt, contains('capital initial'));
  });

  testWidgets(
      'campaign plan results pass capital provenance and scenarios to AI',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.resetPhysicalSize();
      await tester.pump();
    });

    String? capturedPrompt;
    await tester.pumpWidget(
      MaterialApp(
        home: CampaignPlanScreen(
          apiService: _MarketRadarApi(),
          onSelectPrompt: (prompt) => capturedPrompt = prompt,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _selectCampaignContext(tester);

    final capitalField = find.byType(TextField).first;
    expect(tester.widget<TextField>(capitalField).controller!.text, isEmpty);
    await tester.enterText(capitalField, '500000');
    for (final label in [
      'Transport / sac (XAF)',
      'Stockage / sac / mois (XAF)',
      'Pertes (%)',
    ]) {
      await tester.enterText(
        find.widgetWithText(TextField, label),
        '0',
      );
    }

    final simulate = find.text('Simuler mon Plan de Campagne');
    await tester.scrollUntilVisible(
      simulate,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(simulate);
    await tester.pumpAndSettle();

    final explain = find.text('Expliquer avec l’IA');
    await tester.scrollUntilVisible(
      explain,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(explain);
    expect(capturedPrompt, contains('Explique la recommandation'));
    expect(capturedPrompt, contains('point mort'));
    expect(capturedPrompt, contains('Fenêtre d’achat'));

    await tester.tap(find.text('Créer un business plan'));
    expect(capturedPrompt, contains('business plan commercial agricole'));
    expect(capturedPrompt,
        contains('Capital saisi par l’utilisateur : 500000 XAF'));
    expect(capturedPrompt,
        isNot(contains('capital réel de l’utilisateur n’est pas confirmé')));
  });
}
