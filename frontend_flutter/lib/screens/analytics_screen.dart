import 'dart:math' as math;
import '../l10n/app_locale.dart';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../services/api_service.dart';
import '../widgets/chat/data_cards.dart';
import '../core/utils/error_text.dart';

class AnalyticsScreen extends StatefulWidget {
  final ApiService apiService;

  const AnalyticsScreen({super.key, required this.apiService});

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  Map<String, dynamic>? _profile;
  Map<String, dynamic>? _summary;
  Map<String, dynamic>? _regional;
  Map<String, dynamic>? _trends;
  Map<String, dynamic>? _benchmark;
  Map<String, dynamic>? _latestForecast;
  bool _benchmarkUnavailable = false;
  bool _forecastUnavailable = false;
  bool _forecastNeedsScope = false;
  List<String> _commodities = const [
    'Millet',
    'Sorghum (red)',
    'Rice (imported)',
    'Maize (white)'
  ];
  List<String> _provinces = const [
    "N'Djamena",
    'Lac',
    'Salamat',
    'Logone Occidental',
    'Ouaddai'
  ];
  String? _selectedCommodity;
  String? _selectedProvince;
  bool _loading = true;
  bool _refreshing = false;
  bool _showDetails = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadMetadata();
    _load();
  }

  Future<void> _loadMetadata() async {
    try {
      final meta = await widget.apiService.getMetadata();
      final legacy = meta['legacy_fields'] ?? meta['legacy'];
      final rawComms = meta['products'] ??
          meta['commodities'] ??
          meta['passport_products'] ??
          (legacy is Map
              ? (legacy['products'] ?? legacy['commodities'])
              : null) ??
          const [];
      final rawProvs = meta['provinces'] ??
          (legacy is Map ? legacy['provinces'] : null) ??
          const [];
      final comms = rawComms is List
          ? rawComms
              .map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
          : <String>[];
      final provs = rawProvs is List
          ? rawProvs
              .map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
          : <String>[];
      comms.sort((a, b) => commodityLabelFr(a).compareTo(commodityLabelFr(b)));
      provs.sort();
      if (!mounted) return;
      setState(() {
        if (comms.isNotEmpty) _commodities = comms;
        if (provs.isNotEmpty) _provinces = provs;
      });
    } catch (_) {}
  }

  int _loadSeq = 0;

  Future<void> _load() async {
    // Jeton de requête : une réponse ancienne ne doit pas écraser la plus récente.
    final seq = ++_loadSeq;
    setState(() {
      _loading = _profile == null || _summary == null;
      _refreshing = true;
      _error = null;
    });
    try {
      final benchComm = _selectedCommodity ?? 'Millet';
      final benchProv = _selectedProvince ?? "N'Djamena";
      // Les 4 blocs principaux sont obligatoires ; benchmark et prévision sont facultatifs
      // (404 / série trop courte) et ne doivent pas faire disparaître tout le tableau de bord.
      final core = Future.wait([
        widget.apiService.getAnalyticsProfile(),
        widget.apiService.getAnalyticsSummary(commodity: _selectedCommodity),
        widget.apiService.getRegionalComparison(commodity: _selectedCommodity),
        widget.apiService.getAnalyticsTrends(
          commodity: _selectedCommodity,
          province: _selectedProvince,
          limit: 24,
        ),
      ]);
      var benchmarkUnavailable = false;
      var forecastUnavailable = false;
      final benchFuture = widget.apiService
          .getForecastBenchmark(commodity: benchComm, province: benchProv)
          .then<Map<String, dynamic>?>((v) => v)
          .catchError((_) {
        benchmarkUnavailable = true;
        return null;
      });
      // La prévision n'est superposée à l'historique que si elle correspond exactement
      // à la sélection (produit ET province) ; jamais une prévision d'une autre zone.
      final selCommodity = _selectedCommodity;
      final selProvince = _selectedProvince;
      final forecastScoped = selCommodity != null && selProvince != null;
      final forecastFuture = () async {
        if (!forecastScoped) return null;
        try {
          final fcList = await widget.apiService.getForecasts(
            commodity: selCommodity,
            province: selProvince,
          );
          final maps = fcList
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
          final wantedProv = selProvince.toLowerCase();
          final wantedComm = selCommodity.toLowerCase();
          for (final m in maps) {
            final prov = (m['province'] ?? '').toString().toLowerCase();
            final comm = (m['commodity_std'] ?? m['commodity'] ?? selCommodity)
                .toString()
                .toLowerCase();
            if (prov == wantedProv && comm == wantedComm) return m;
          }
          return null;
        } catch (_) {
          forecastUnavailable = true;
          return null;
        }
      }();
      // Le tableau de bord principal s'affiche dès que ses quatre blocs sont prêts.
      // Benchmark et prévisions sont secondaires : ils ne doivent jamais le bloquer.
      final results = await core;
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _profile = results[0];
        _summary = results[1];
        _regional = results[2];
        _trends = results[3];
        _loading = false;
        _refreshing = false;
      });

      final optional = await Future.wait([benchFuture, forecastFuture]);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _benchmark = optional[0];
        _latestForecast = optional[1];
        _benchmarkUnavailable = benchmarkUnavailable;
        _forecastUnavailable = forecastUnavailable;
        _forecastNeedsScope = !forecastScoped;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = errText(e);
        _loading = false;
        _refreshing = false;
      });
    }
  }

  Widget _statPill(String label, String value, {Color color = AppColors.ink}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: AppText.caption, color: AppColors.muted)),
          const SizedBox(height: 2),
          Text(value,
              style: TextStyle(
                  fontSize: AppText.bodyLarge,
                  fontWeight: FontWeight.w700,
                  color: color)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stats = (_summary?['descriptive'] as Map?)?['stats'] as Map?;
    final volatileList =
        (_summary?['most_volatile_commodities'] as List? ?? []).cast<Map>();
    final provinces = (_regional?['provinces'] as List? ?? []).cast<Map>();
    final trendRecords =
        (_trends?['records'] as List? ?? []).whereType<Map>().where((record) {
      final price =
          double.tryParse(record['median_price_xaf_kg']?.toString() ?? '');
      return price != null && price.isFinite && price > 0;
    }).toList();
    final change12m = _trends?['change_12m_pct'];
    final benchModels = (_benchmark?['models'] as List? ?? []).cast<Map>();

    final provinceChart = <String, dynamic>{
      for (final p in provinces.take(8))
        if (p['median_observed_xaf_kg'] != null)
          p['province'].toString():
              num.tryParse(p['median_observed_xaf_kg'].toString()) ?? 0,
    };
    final volatilityChart = <String, dynamic>{
      for (final v in volatileList.take(6))
        if (v['avg_cv_pct'] != null)
          v['commodity'].toString():
              num.tryParse(v['avg_cv_pct'].toString()) ?? 0,
    };

    final filterBar = FDCard(
      padding: const EdgeInsets.all(14),
      child: LayoutBuilder(
        builder: (ctx, constraints) {
          final isWide = constraints.maxWidth >= 540;
          final productField = DropdownButtonFormField<String?>(
            initialValue: (_selectedCommodity == null ||
                    _commodities.contains(_selectedCommodity))
                ? _selectedCommodity
                : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr('Produit / Céréale')),
            items: [
              DropdownMenuItem<String?>(
                  value: null, child: Text(tr('Tous les produits'))),
              ..._commodities.map(
                (c) => DropdownMenuItem<String?>(
                  value: c,
                  child: Text(commodityLabelFr(c),
                      overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
            onChanged: (v) {
              setState(() => _selectedCommodity = v);
              _load();
            },
          );
          final provinceField = DropdownButtonFormField<String?>(
            initialValue: (_selectedProvince == null ||
                    _provinces.contains(_selectedProvince))
                ? _selectedProvince
                : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Province'),
            items: [
              DropdownMenuItem<String?>(
                  value: null, child: Text(tr('Toutes les provinces'))),
              ..._provinces.map(
                (p) => DropdownMenuItem<String?>(
                  value: p,
                  child: Text(p, overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
            onChanged: (v) {
              setState(() => _selectedProvince = v);
              _load();
            },
          );
          if (isWide) {
            return Row(
              children: [
                Expanded(child: productField),
                const SizedBox(width: 12),
                Expanded(child: provinceField),
              ],
            );
          }
          return Column(
            children: [
              productField,
              const SizedBox(height: 10),
              provinceField,
            ],
          );
        },
      ),
    );

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      filterBar,
                      const SizedBox(height: 12),
                      FDErrorState(
                        message: _error!.contains('TimeoutException')
                            ? tr(
                                'Le serveur met plus de temps que prévu à répondre (démarrage en cours).')
                            : _error!,
                        onRetry: _load,
                      ),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    FDCard(
                      padding: const EdgeInsets.all(18),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: AppColors.blueSoft,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.insights_rounded,
                              color: AppColors.blue,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tr('Analytique PRO'),
                                  style: const TextStyle(
                                    fontSize: AppText.title,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                    color: AppColors.ink,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  tr('Explorez les prix observés, les tendances et les écarts régionaux.'),
                                  style: const TextStyle(
                                    fontSize: AppText.body,
                                    color: AppColors.muted,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('Périmètre de l’analyse'),
                            style: const TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        if (_refreshing)
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    filterBar,
                    if (_refreshing)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                    const SizedBox(height: 12),
                    if (_profile != null) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              tr('Couverture des données'),
                              style: const TextStyle(
                                fontSize: AppText.body,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                          ),
                          FDBadge(
                            label: tr('Profil disponible'),
                            color: AppColors.green,
                            backgroundColor: AppColors.greenSoft,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      FDCard(
                        padding: EdgeInsets.zero,
                        child: ExpansionTile(
                          key: const ValueKey('analytics-data-coverage'),
                          initiallyExpanded: false,
                          tilePadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                          ),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            14,
                            0,
                            14,
                            14,
                          ),
                          leading: const Icon(
                            Icons.dataset_outlined,
                            color: AppColors.blue,
                          ),
                          title: Text(
                            tr('Détail de la couverture'),
                            style: const TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          subtitle: Text(
                            tr('{v1} séries · {v2} provinces · {v3} produits', {
                              'v1': _profile!['forecast_rows'] ?? '—',
                              'v2': _profile!['provinces_count'] ?? '—',
                              'v3': _profile!['commodities_count'] ?? '—',
                            }),
                            style: const TextStyle(
                              fontSize: AppText.caption,
                              color: AppColors.muted,
                            ),
                          ),
                          children: [
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                _statPill(
                                  tr('Séries suivies'),
                                  '${_profile!['forecast_rows'] ?? '—'}',
                                  color: AppColors.blue,
                                ),
                                _statPill(
                                  tr('Provinces'),
                                  '${_profile!['provinces_count'] ?? '—'}',
                                ),
                                _statPill(
                                  tr('Produits'),
                                  '${_profile!['commodities_count'] ?? '—'}',
                                ),
                                _statPill(
                                  tr('Dernier mois'),
                                  '${_profile!['latest_observed_month'] ?? '—'}',
                                  color: AppColors.green,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (trendRecords.length >= 2) ...[
                      const SizedBox(height: 12),
                      FDCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    tr('Historique + prévision du mois suivant (XAF/kg)'),
                                    style: TextStyle(
                                        fontSize: AppText.heading,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.ink),
                                  ),
                                ),
                                if (change12m != null)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color:
                                          (num.tryParse(change12m.toString()) ??
                                                      0) >
                                                  0
                                              ? AppColors.dangerSoft
                                              : AppColors.greenSoft,
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      tr('12m : {v1} %', {'v1': change12m}),
                                      style: TextStyle(
                                        fontSize: AppText.caption,
                                        fontWeight: FontWeight.w700,
                                        color: (num.tryParse(
                                                        change12m.toString()) ??
                                                    0) >
                                                0
                                            ? AppColors.dangerDark
                                            : AppColors.greenDark,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _PriceTrendLineChart(
                              records: trendRecords,
                              forecastT1: double.tryParse(
                                  _latestForecast?['forecast_t1']?.toString() ??
                                      ''),
                              ciLow80: double.tryParse(
                                  _latestForecast?['ci_low_80']?.toString() ??
                                      ''),
                              ciHigh80: double.tryParse(
                                  _latestForecast?['ci_high_80']?.toString() ??
                                      ''),
                            ),
                            if (_forecastUnavailable)
                              Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text(
                                  tr('Prévision temporairement indisponible. Les prix historiques restent affichés.'),
                                  style: TextStyle(
                                      fontSize: AppText.caption,
                                      color: AppColors.muted),
                                ),
                              )
                            else if (_latestForecast == null)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  _forecastNeedsScope
                                      ? tr(
                                          'Choisissez un produit et une province pour afficher la prévision correspondante.')
                                      : tr(
                                          'Aucune prévision disponible pour cette sélection.'),
                                  key:
                                      const ValueKey('analytics-forecast-note'),
                                  style: const TextStyle(
                                      fontSize: AppText.caption,
                                      color: AppColors.muted),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.center,
                      child: TextButton.icon(
                        key: const ValueKey('analytics-details-toggle'),
                        onPressed: () {
                          setState(() {
                            _showDetails = !_showDetails;
                          });
                        },
                        icon: Icon(
                          _showDetails
                              ? Icons.expand_less_rounded
                              : Icons.tune_rounded,
                        ),
                        label: Text(
                          _showDetails
                              ? tr('Masquer les analyses détaillées')
                              : tr('Afficher les analyses détaillées'),
                        ),
                      ),
                    ),
                    if (_showDetails && benchModels.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      FDCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr(
                                  'Preuve Statistique — Backtest 70/30 ({v1} · {v2})',
                                  {
                                    'v1': _selectedCommodity ?? 'Millet',
                                    'v2': _selectedProvince ?? "N'Djamena"
                                  }),
                              style: const TextStyle(
                                  fontSize: AppText.heading,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              tr('Évaluation chronologique hors-échantillon sur {v1} mois observés (zéro fuite future).',
                                  {'v1': _benchmark?['observations'] ?? '—'}),
                              style: const TextStyle(
                                  fontSize: AppText.body,
                                  color: AppColors.muted),
                            ),
                            const SizedBox(height: 10),
                            ...benchModels.map((m) => Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          m['model']?.toString() ??
                                              tr('Modèle'),
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.ink),
                                        ),
                                      ),
                                      Text(
                                        'MAE : ${m['mae'] ?? '—'} · RMSE : ${m['rmse'] ?? '—'} · MAPE : ${m['mape_pct'] ?? '—'} %',
                                        style: const TextStyle(
                                            fontSize: AppText.body,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.blue),
                                      ),
                                    ],
                                  ),
                                )),
                          ],
                        ),
                      ),
                    ],
                    if (_showDetails && benchModels.isEmpty) ...[
                      const SizedBox(height: 12),
                      FDCard(
                        child: Text(
                          _benchmarkUnavailable
                              ? tr(
                                  'Le backtest est temporairement indisponible pour cette sélection.')
                              : tr(
                                  'Aucun backtest disponible pour cette sélection.'),
                          style: const TextStyle(
                              fontSize: AppText.body, color: AppColors.muted),
                        ),
                      ),
                    ],
                    if (_showDetails && stats != null) ...[
                      const SizedBox(height: 12),
                      FDCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('Statistiques descriptives (XAF/kg)'),
                              style: TextStyle(
                                  fontSize: AppText.heading,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                _statPill(
                                    tr('Médiane'), '${stats['median']} XAF/kg',
                                    color: AppColors.blue),
                                _statPill(
                                    tr('Moyenne'), '${stats['mean']} XAF/kg'),
                                _statPill(tr('Min – Max'),
                                    '${stats['min']} – ${stats['max']}'),
                                _statPill(tr('Volatilité (CV)'),
                                    '${stats['cv_pct']} %',
                                    color: AppColors.warning),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_showDetails && provinceChart.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      FDCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('Graphique — Prix médians observés par province (XAF/kg)'),
                              style: TextStyle(
                                  fontSize: AppText.heading,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink),
                            ),
                            ChartCard(data: provinceChart),
                            const SizedBox(height: 10),
                            ...provinces.take(8).map(
                                  (p) => Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 4),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            tr(
                                                '{v1} ({v2} marchés · prévu mois suivant : {v3})',
                                                {
                                                  'v1': p['province'],
                                                  'v2': p['markets_count'],
                                                  'v3':
                                                      p['median_forecast_t1_xaf_kg'] ??
                                                          '—'
                                                }),
                                            style: const TextStyle(
                                                fontSize: AppText.body,
                                                color: AppColors.body),
                                          ),
                                        ),
                                        Text(
                                          '${p['median_observed_xaf_kg'] ?? '—'} XAF/kg',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.blue),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ],
                    if (_showDetails && volatilityChart.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      FDCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('Graphique — Produits les plus volatils (CV %)'),
                              style: TextStyle(
                                  fontSize: AppText.heading,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink),
                            ),
                            ChartCard(data: volatilityChart),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    FDCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 6),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text(
                          tr('Méthode & Formules Mathématiques'),
                          style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink),
                        ),
                        children: [
                          Padding(
                            padding: EdgeInsets.only(bottom: 10),
                            child: Text(
                              tr('1. Normalisation : tous les relevés WFP / FEWS NET sont convertis en XAF/kg.\n2. Backtest chronologique 70/30 : MAE = moyenne(|y - ŷ|), RMSE = √(moyenne((y - ŷ)²)), MAPE = moyenne(|y - ŷ| / y) × 100.\n3. Intervalles 80 % : calibration conforme hors-échantillon (ci_low_80, ci_high_80) avec mention explicite si l’historique est lacunaire.\n4. Moteur financier 80/8/12 : sépare données observées, simulées et hypothèses promoteur sans jamais forcer la rentabilité.'),
                              style: TextStyle(
                                  fontSize: AppText.body,
                                  height: 1.5,
                                  color: AppColors.body),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }
}

class _PriceTrendLineChart extends StatelessWidget {
  final List<Map> records;
  final double? forecastT1;
  final double? ciLow80;
  final double? ciHigh80;

  const _PriceTrendLineChart({
    required this.records,
    this.forecastT1,
    this.ciLow80,
    this.ciHigh80,
  });

  @override
  Widget build(BuildContext context) {
    final values = records
        .map((r) =>
            double.tryParse(r['median_price_xaf_kg']?.toString() ?? '') ?? 0.0)
        .toList();
    final allScale = <double>[
      ...values,
      if (forecastT1 != null) forecastT1!,
      if (ciLow80 != null) ciLow80!,
      if (ciHigh80 != null) ciHigh80!,
    ];
    final minVal = allScale.reduce(math.min);
    final maxVal = allScale.reduce(math.max);
    final firstMonth = records.first['month']?.toString() ?? '';
    final lastMonth = records.last['month']?.toString() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Min : ${minVal.toStringAsFixed(0)} XAF/kg',
                style: const TextStyle(
                    fontSize: AppText.caption, color: AppColors.muted)),
            Text('Max : ${maxVal.toStringAsFixed(0)} XAF/kg',
                style: const TextStyle(
                    fontSize: AppText.caption,
                    color: AppColors.blue,
                    fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 145,
          width: double.infinity,
          child: Semantics(
            label: tr(
                'Courbe des prix de {v1} à {v2} : de {v3} à {v4} XAF/kg, dernier relevé {v5} XAF/kg.',
                {
                  'v1': firstMonth,
                  'v2': lastMonth,
                  'v3': minVal.toStringAsFixed(0),
                  'v4': maxVal.toStringAsFixed(0),
                  'v5': values.last.toStringAsFixed(0)
                }),
            image: true,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _TrendPainter(
                  values: values,
                  forecastT1: forecastT1,
                  ciLow80: ciLow80,
                  ciHigh80: ciHigh80,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(firstMonth,
                style: const TextStyle(
                    fontSize: AppText.caption, color: AppColors.subtle)),
            Text(
              forecastT1 != null
                  ? tr('{v1} → mois suivant ({v2})',
                      {'v1': lastMonth, 'v2': forecastT1!.toStringAsFixed(0)})
                  : lastMonth,
              style: const TextStyle(
                  fontSize: AppText.caption, color: AppColors.subtle),
            ),
          ],
        ),
        if (forecastT1 != null) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(tr('● Historique (XAF/kg)'),
                  style: TextStyle(
                      fontSize: AppText.caption,
                      color: AppColors.blue,
                      fontWeight: FontWeight.w600)),
              Text(
                tr('● Prévision mois suivant : {v1} XAF/kg',
                    {'v1': forecastT1!.toStringAsFixed(0)}),
                style: const TextStyle(
                    fontSize: AppText.caption,
                    color: AppColors.greenDark,
                    fontWeight: FontWeight.w600),
              ),
              if (ciLow80 != null && ciHigh80 != null)
                Text(
                  tr('▒ Fourchette indicative : [{v1} – {v2}]', {
                    'v1': ciLow80!.toStringAsFixed(0),
                    'v2': ciHigh80!.toStringAsFixed(0)
                  }),
                  style: const TextStyle(
                      fontSize: AppText.caption, color: AppColors.muted),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<double> values;
  final double? forecastT1;
  final double? ciLow80;
  final double? ciHigh80;

  _TrendPainter({
    required this.values,
    this.forecastT1,
    this.ciLow80,
    this.ciHigh80,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final allScale = <double>[
      ...values,
      if (forecastT1 != null) forecastT1!,
      if (ciLow80 != null) ciLow80!,
      if (ciHigh80 != null) ciHigh80!,
    ];
    final minVal = allScale.reduce(math.min);
    final maxVal = allScale.reduce(math.max);
    final span = (maxVal - minVal).abs() < 1e-6 ? 1.0 : (maxVal - minVal);
    final totalSteps = forecastT1 != null ? values.length : values.length - 1;

    double yFor(double v) =>
        size.height - (((v - minVal) / span) * (size.height - 16) + 8);

    final gridPaint = Paint()
      ..color = AppColors.line
      ..strokeWidth = 1;
    for (int i = 0; i <= 2; i++) {
      final y = size.height * (i / 2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final points = <Offset>[];
    for (int i = 0; i < values.length; i++) {
      final x = (i / totalSteps) * size.width;
      points.add(Offset(x, yFor(values[i])));
    }

    final fillPath = Path()..moveTo(points.first.dx, size.height);
    for (final p in points) {
      fillPath.lineTo(p.dx, p.dy);
    }
    fillPath.lineTo(points.last.dx, size.height);
    fillPath.close();
    canvas.drawPath(
      fillPath,
      Paint()..color = AppColors.blue.withValues(alpha: 0.10),
    );

    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      linePath.lineTo(points[i].dx, points[i].dy);
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..color = AppColors.blue
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final dotPaint = Paint()..color = AppColors.blueDark;
    for (final p in points) {
      canvas.drawCircle(p, 3.0, dotPaint);
    }

    if (forecastT1 != null) {
      final fx = size.width;
      final fy = yFor(forecastT1!);
      if (ciLow80 != null && ciHigh80 != null) {
        final yLow = yFor(ciLow80!);
        final yHigh = yFor(ciHigh80!);
        final band = Path()
          ..moveTo(points.last.dx, points.last.dy)
          ..lineTo(fx, yHigh)
          ..lineTo(fx, yLow)
          ..close();
        canvas.drawPath(
            band, Paint()..color = AppColors.green.withValues(alpha: 0.18));
      }
      canvas.drawLine(
        points.last,
        Offset(fx, fy),
        Paint()
          ..color = AppColors.green
          ..strokeWidth = 2.0,
      );
      canvas.drawCircle(
          Offset(fx, fy), 4.5, Paint()..color = AppColors.greenDark);
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) =>
      !listEquals(oldDelegate.values, values) ||
      oldDelegate.forecastT1 != forecastT1 ||
      oldDelegate.ciLow80 != ciLow80 ||
      oldDelegate.ciHigh80 != ciHigh80;
}
