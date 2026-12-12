import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freedata_ai/screens/market_alerts_center_screen.dart';
import 'package:freedata_ai/screens/market_intel_screen.dart';
import 'package:freedata_ai/services/api_service.dart';

class _FailingAlertsApi extends ApiService {
  final bool pro;
  _FailingAlertsApi({required this.pro});

  @override
  bool can(String capability) =>
      pro && (capability == 'market_intel' || capability == 'watchlists');

  @override
  Future<List<dynamic>> getAlerts({
    double thresholdPct = 15.0,
    String? province,
    String? commodity,
  }) async =>
      throw Exception('ClientException: Failed to fetch, uri=https://x.test/a');

  @override
  Future<Map<String, dynamic>> getMarketIntelAlerts() async =>
      throw const ApiHttpException(500, 'Internal 500 https://x.test');

  @override
  Future<Map<String, dynamic>> getMarketProOverview({String? cropId}) async =>
      throw Exception('boom');
}

class _PartialIntelApi extends ApiService {
  int entryCalls = 0;

  @override
  bool can(String capability) => capability == 'market_intel';

  @override
  Future<Map<String, dynamic>> getMarketIntelProduct(String id) async => {
        'status': 'ok',
        'label_fr': 'Mil',
        'as_of': '2026-10',
        'national_median_xaf_kg': 300,
        'mom_pct': 1.2,
        'three_month_pct': 2.0,
        'yoy_pct': 5.0,
        'n_markets': 40,
        'direction': 'stable',
        'volatility': {'label': 'dans la normale'},
        'range_12m': {'min': 250, 'max': 340},
        'percentile_vs_history': 60,
        'series': const [],
        'limits': const ['Prix de détail.'],
      };

  @override
  Future<Map<String, dynamic>> getMarketIntelEntryBrief(String id) async {
    entryCalls++;
    if (entryCalls == 1) throw Exception('timeout https://x.test');
    return {'status': 'insufficient'};
  }

  @override
  Future<Map<String, dynamic>> getMarketIntelBasket() async =>
      {'status': 'insufficient'};

  @override
  Future<Map<String, dynamic>> getMarketIntelWorld(String id) async =>
      {'status': 'unavailable', 'reason': 'Pas de donnée.'};

  @override
  Future<Map<String, dynamic>> getMarketIntelAlerts() async =>
      {'rules': const [], 'triggered': const []};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Surveillance shows calm notices, never raw technical errors',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarketAlertsCenterScreen(
            apiService: _FailingAlertsApi(pro: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('momentanément indisponible'), findsWidgets);
    expect(find.textContaining('Exception'), findsNothing);
    expect(find.textContaining('https://'), findsNothing);
    expect(find.textContaining('500'), findsNothing);
    expect(find.text('Réessayer'), findsWidgets);
  });

  testWidgets('Standard users see a neutral PRO notice, not an error',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarketAlertsCenterScreen(
            apiService: _FailingAlertsApi(pro: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('fait partie de l’offre PRO'), findsNWidgets(2));
    expect(find.textContaining('Fonctionnalité réservée'), findsNothing);
  });

  testWidgets(
      'Intelligence: a failed PRO block shows a retry instead of vanishing',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final api = _PartialIntelApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MarketIntelScreen(apiService: api)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Brief d’entrée marché'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Ce bloc est momentanément indisponible'),
      findsOneWidget,
    );
    expect(find.textContaining('https://'), findsNothing);

    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();

    expect(api.entryCalls, 2);
    expect(
      find.textContaining('Données insuffisantes pour établir un brief'),
      findsOneWidget,
    );
  });
}
