import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:freedata_ai/screens/analytics_screen.dart';
import 'package:freedata_ai/services/api_service.dart';

class _FakeAnalyticsApiService extends ApiService {
  _FakeAnalyticsApiService();

  @override
  Future<Map<String, dynamic>> getMetadata() async => {
        'commodities': [
          'Millet',
          'Sorghum (red)',
          'Groundnuts (shelled)',
          'Cowpeas'
        ],
        'provinces': ["N'Djamena", 'Lac', 'Salamat', 'Batha'],
      };

  @override
  Future<Map<String, dynamic>> getAnalyticsProfile() async => {
        'forecast_rows': 120,
        'provinces_count': 12,
        'commodities_count': 8,
        'latest_observed_month': '2026-10',
      };

  @override
  Future<Map<String, dynamic>> getAnalyticsSummary(
          {String? commodity, String? province}) async =>
      {
        'descriptive': {
          'stats': {
            'median': 275,
            'mean': 280,
            'min': 190,
            'max': 390,
            'cv_pct': 14.2
          },
        },
        'most_volatile_commodities': [
          {'commodity': 'Fish (dry)', 'avg_cv_pct': 24.5},
          {'commodity': 'Millet', 'avg_cv_pct': 12.1},
        ],
      };

  @override
  Future<Map<String, dynamic>> getRegionalComparison(
          {String? commodity}) async =>
      {
        'provinces': [
          {
            'province': "N'Djamena",
            'markets_count': 2,
            'median_observed_xaf_kg': 290,
            'median_forecast_t1_xaf_kg': 276,
          },
          {
            'province': 'Lac',
            'markets_count': 3,
            'median_observed_xaf_kg': 230,
            'median_forecast_t1_xaf_kg': 235,
          },
        ],
      };

  @override
  Future<Map<String, dynamic>> getAnalyticsTrends(
          {String? commodity, String? province, int limit = 24}) async =>
      {
        'change_12m_pct': -4.5,
        'records': [
          {'month': '2026-07', 'median_price_xaf_kg': 300.0},
          {'month': '2026-08', 'median_price_xaf_kg': 295.0},
          {'month': '2026-09', 'median_price_xaf_kg': 285.0},
          {'month': '2026-10', 'median_price_xaf_kg': 276.0},
        ],
      };

  @override
  Future<Map<String, dynamic>> getForecastBenchmark(
          {required String commodity, required String province}) async =>
      {
        'status': 'evaluated',
        'observations': 24,
        'models': [
          {'model': 'Naive (t-1)', 'mae': 18.4, 'rmse': 22.1, 'mape_pct': 6.7},
          {
            'model': 'Moyenne Mobile (3m)',
            'mae': 15.2,
            'rmse': 19.0,
            'mape_pct': 5.5
          },
        ],
      };

  @override
  Future<List<dynamic>> getForecasts(
          {String? province, String? commodity}) async =>
      [
        {
          'commodity': 'Millet',
          'province': "N'Djamena",
          'forecast_t1': 276.0,
          'ci_low_80': 245.0,
          'ci_high_80': 308.0,
        },
      ];
}

class _UnavailableOptionalAnalyticsApiService extends _FakeAnalyticsApiService {
  @override
  Future<Map<String, dynamic>> getForecastBenchmark({
    required String commodity,
    required String province,
  }) async {
    throw Exception('benchmark unavailable');
  }

  @override
  Future<List<dynamic>> getForecasts({
    String? province,
    String? commodity,
  }) async {
    throw Exception('forecast unavailable');
  }

  @override
  Future<Map<String, dynamic>> getAnalyticsTrends({
    String? commodity,
    String? province,
    int limit = 24,
  }) async =>
      {
        'records': [
          {'month': '2026-08', 'median_price_xaf_kg': 295.0},
          {'month': '2026-09', 'median_price_xaf_kg': null},
          {'month': '2026-10', 'median_price_xaf_kg': 276.0},
        ],
      };
}

class _OtherProvinceForecastApiService extends _FakeAnalyticsApiService {
  @override
  Future<List<dynamic>> getForecasts(
          {String? province, String? commodity}) async =>
      [
        {
          'commodity': 'Millet',
          'province': 'Lac',
          'forecast_t1': 999.0,
          'ci_low_80': 900.0,
          'ci_high_80': 1100.0,
        },
      ];
}

Future<void> _selectScope(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Toutes les provinces'),
    160,
    scrollable: find.byType(Scrollable).first,
  );
  // The filter card is below the fold in the lazy ListView; build it before finding fields.
  final scopeHeading = find.text('Périmètre de l’analyse');
  await tester.ensureVisible(scopeHeading);
  await tester.pumpAndSettle();
  await tester.tap(
    find
        .byWidgetPredicate(
          (widget) => widget is DropdownButtonFormField<String?>,
        )
        .at(0),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mil (Millet)').last);
  await tester.pumpAndSettle();
  await tester.tap(
    find
        .byWidgetPredicate(
          (widget) => widget is DropdownButtonFormField<String?>,
        )
        .at(1),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text("N'Djamena").last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'AnalyticsScreen renders trend curve, backtest benchmark, and formula panel',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AnalyticsScreen(apiService: _FakeAnalyticsApiService()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('analytics-data-coverage')),
      findsOneWidget,
    );
    expect(find.text('Dernier mois'), findsNothing);
    await tester.ensureVisible(
      find.byKey(const ValueKey('analytics-data-coverage')),
    );
    await tester.tap(find.byKey(const ValueKey('analytics-data-coverage')));
    await tester.pumpAndSettle();
    expect(find.text('Dernier mois'), findsOneWidget);

    // Sans produit ni province choisis, aucune prévision n'est superposée à l'historique.
    expect(find.textContaining('Prévision mois suivant : 276'), findsNothing);
    expect(
        find.byKey(const ValueKey('analytics-forecast-note')), findsOneWidget);
    await _selectScope(tester);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('analytics-details-toggle')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('analytics-details-toggle')));
    await tester.pumpAndSettle();

    expect(find.text('Historique + prévision du mois suivant (XAF/kg)'),
        findsOneWidget);
    expect(find.textContaining('Prévision mois suivant : 276'), findsOneWidget);
    expect(find.textContaining('Fourchette indicative : [245 – 308]'),
        findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Backtest 70/30'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Backtest 70/30'), findsOneWidget);
    expect(find.textContaining('MAE : 15.2'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Méthode & Formules Mathématiques'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Méthode & Formules Mathématiques'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'AnalyticsScreen labels optional service failures and ignores invalid prices',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AnalyticsScreen(
          apiService: _UnavailableOptionalAnalyticsApiService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _selectScope(tester);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('analytics-details-toggle')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('analytics-details-toggle')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Prévision temporairement indisponible'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.textContaining('backtest est temporairement indisponible'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.textContaining('backtest est temporairement indisponible'),
      findsOneWidget,
    );
    expect(find.textContaining('Min : 0 XAF/kg'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AnalyticsScreen never overlays a forecast from another province',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AnalyticsScreen(apiService: _OtherProvinceForecastApiService()),
      ),
    );
    await tester.pumpAndSettle();
    await _selectScope(tester);

    expect(find.textContaining('Prévision mois suivant : 999'), findsNothing);
    expect(find.text('Aucune prévision disponible pour cette sélection.'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
