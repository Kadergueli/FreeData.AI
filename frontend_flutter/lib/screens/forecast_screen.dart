import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import 'package:flutter/services.dart';
import '../core/fd_theme.dart';
import '../core/utils/error_text.dart';
import '../core/utils/formatters.dart';
import '../services/api_service.dart';
import '../widgets/chat/data_cards.dart';
import '../l10n/app_locale.dart';

/// Libellé honnête du niveau de calibration d'un intervalle de prévision.
String forecastIntervalLabelForStatus(String status) {
  switch (status) {
    case 'calibrated_80':
      return tr('Intervalle prévisionnel 80 % (calibré)');
    case 'wide_reduced':
      return tr('Intervalle élargi (série lacunaire)');
    case 'insufficient_history':
      return tr('Fourchette indicative (historique insuffisant)');
    default:
      return tr('Intervalle indicatif (calibration non confirmée)');
  }
}

/// Explique ce que le statut permet réellement d'affirmer.
String forecastTrackRecordSampleLabel(Map<String, dynamic> trackRecord) {
  final comparisons = parseNum(trackRecord['n'])?.toInt() ?? 0;
  final origins = parseNum(trackRecord['months'])?.toInt() ?? 0;
  if (comparisons <= 0) {
    return tr('Échantillon de validation non communiqué.');
  }
  if (origins > 0) {
    return tr(
      'Évaluation sur {v1} comparaisons issues de {v2} origines.',
      {'v1': comparisons, 'v2': origins},
    );
  }
  return tr('Évaluation sur {v1} comparaisons.', {'v1': comparisons});
}

String forecastIntervalEvidenceForStatus(String status) {
  switch (status) {
    case 'calibrated_80':
      return tr(
          'Calibration estimée hors échantillon (split chronologique 70/30). La couverture réelle reste à contrôler sur le backtest.');
    case 'wide_reduced':
      return tr(
          'Calibration hors échantillon disponible ; intervalle élargi pour tenir compte d’une série lacunaire.');
    case 'insufficient_history':
      return tr(
          'Échantillon de calibration insuffisant : cette fourchette est indicative et ne constitue pas un intervalle calibré à 80 %.');
    default:
      return tr(
          'Calibration non confirmée : la couverture statistique de cette fourchette n’est pas établie.');
  }
}

class ForecastScreen extends StatefulWidget {
  final ApiService apiService;
  final void Function(String prompt)? onSelectPrompt;
  const ForecastScreen(
      {super.key, required this.apiService, this.onSelectPrompt});

  @override
  State<ForecastScreen> createState() => _ForecastScreenState();
}

class _ForecastScreenState extends State<ForecastScreen> {
  static List<String> get _monthsFr => [
        tr('Janvier'),
        tr('Février'),
        tr('Mars'),
        tr('Avril'),
        tr('Mai'),
        tr('Juin'),
        tr('Juillet'),
        tr('Août'),
        tr('Septembre'),
        tr('Octobre'),
        tr('Novembre'),
        tr('Décembre'),
      ];

  static const List<String> _defaultProvinces = [
    "N'Djamena",
    'Logone Occidental',
    'Moyen-Chari',
    'Ouaddaï',
    'Salamat',
    'Lac',
  ];
  static const List<String> _defaultCommodities = [
    'Millet',
    'Sorghum (red)',
    'Maize (white)',
    'Rice (imported)',
    'Groundnuts (shelled)',
    'Sesame',
  ];

  List<String> _provinces = List<String>.from(_defaultProvinces);
  List<String> _commodities = List<String>.from(_defaultCommodities);
  String? _selectedProvince = "N'Djamena";
  String? _selectedCommodity = 'Millet';
  String _activeMode = 'forecasts';
  String _anomalyFilter = 'all';
  bool _anomaliesAllProvinces = false;
  double? _storageCostPctMonth;
  List<dynamic> _items = [];
  List<dynamic> _alerts = [];
  List<dynamic> _anomalies = [];
  Map<String, dynamic> _trackRecords = const {};
  Map<String, dynamic>? _seasonality;
  bool _loading = true;
  bool _showTechnicalDetails = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(covariant ForecastScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.apiService.can('advanced_analytics') &&
        (_activeMode == 'seasonality' || _activeMode == 'anomalies')) {
      setState(() => _activeMode = 'forecasts');
      _loadForecasts();
    }
  }

  Future<void> _init() async {
    Future<void> loadMeta() async {
      try {
        final meta = await widget.apiService.getMetadata();
        final legacy = meta['legacy_fields'];
        final rawProvs = meta['provinces'] ??
            (legacy is Map ? legacy['provinces'] : null) ??
            const [];
        final rawComms = meta['products'] ??
            (legacy is Map ? legacy['commodities'] : null) ??
            meta['commodities'] ??
            const [];
        final rawTrack = meta['track_records'];
        final provs = List<String>.from(rawProvs);
        final comms = List<String>.from(rawComms);
        if (!mounted) return;
        if (provs.isNotEmpty || comms.isNotEmpty || rawTrack is Map) {
          final prevProv = _selectedProvince;
          final prevComm = _selectedCommodity;
          setState(() {
            if (provs.isNotEmpty) {
              _provinces = provs;
              if (!provs.contains(_selectedProvince)) {
                _selectedProvince =
                    provs.contains("N'Djamena") ? "N'Djamena" : provs.first;
              }
            }
            if (comms.isNotEmpty) {
              _commodities = comms;
              if (!comms.contains(_selectedCommodity)) {
                _selectedCommodity =
                    comms.contains('Millet') ? 'Millet' : comms.first;
              }
            }
            if (rawTrack is Map) {
              _trackRecords = Map<String, dynamic>.from(rawTrack);
            }
          });
          if ((_selectedProvince != prevProv ||
                  _selectedCommodity != prevComm) &&
              mounted) {
            await _loadCurrentMode();
          }
        }
      } catch (_) {
        // Conservation des filtres par défaut si les métadonnées échouent.
      }
    }

    await Future.wait([loadMeta(), _loadCurrentMode()]);
  }

  Future<void> _loadCurrentMode() async {
    if (_activeMode == 'alerts') {
      await _loadAlerts();
    } else if (_activeMode == 'seasonality') {
      await _loadSeasonality();
    } else if (_activeMode == 'anomalies') {
      await _loadAnomalies();
    } else {
      await _loadForecasts();
    }
  }

  int _requestToken = 0;

  Future<void> _loadForecasts() async {
    final token = ++_requestToken;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.apiService.getForecasts(
        province: _selectedProvince,
        commodity: _selectedCommodity,
      );
      if (mounted && token == _requestToken) setState(() => _items = items);
    } catch (_) {
      if (mounted && token == _requestToken) {
        setState(() => _error =
            tr('Les prévisions ne sont pas accessibles pour le moment.'));
      }
    } finally {
      if (mounted && token == _requestToken) setState(() => _loading = false);
    }
  }

  Future<void> _loadAlerts() async {
    final token = ++_requestToken;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.apiService.getAlerts(
        province: _selectedProvince,
        commodity: _selectedCommodity,
      );
      if (mounted && token == _requestToken) setState(() => _alerts = items);
    } catch (_) {
      if (mounted && token == _requestToken) {
        setState(() =>
            _error = tr('Les alertes ne sont pas accessibles pour le moment.'));
      }
    } finally {
      if (mounted && token == _requestToken) setState(() => _loading = false);
    }
  }

  Future<void> _loadAnomalies() async {
    final token = ++_requestToken;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.apiService.getAnomalies(
        province: _anomaliesAllProvinces ? null : _selectedProvince,
        commodity: _selectedCommodity,
      );
      if (mounted && token == _requestToken) setState(() => _anomalies = items);
    } catch (_) {
      if (mounted && token == _requestToken) {
        setState(() => _error =
            tr('Le radar d’anomalies n’est pas accessible pour le moment.'));
      }
    } finally {
      if (mounted && token == _requestToken) setState(() => _loading = false);
    }
  }

  Future<void> _loadSeasonality() async {
    final token = ++_requestToken;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final study = await widget.apiService.getSeasonalityStudy(
        commodity: _selectedCommodity ?? 'Millet',
        province: _selectedProvince,
        storageCostPctMonth: _storageCostPctMonth,
      );
      if (mounted && token == _requestToken)
        setState(() => _seasonality = study);
    } on ApiHttpException catch (e) {
      if (mounted && token == _requestToken) {
        if (e.statusCode == 403 || e.statusCode == 503) {
          setState(
            () => _error = tr(
                '{v1}\nPassez à l’abonnement PRO depuis « Abonnement » pour débloquer cette étude, ou utilisez l’Assistant IA.',
                {'v1': e.message}),
          );
        } else {
          setState(() => _error = errText(e));
        }
      }
    } catch (_) {
      if (mounted && token == _requestToken) {
        setState(() => _error =
            tr('L’étude saisonnière n’est pas accessible pour le moment.'));
      }
    } finally {
      if (mounted && token == _requestToken) setState(() => _loading = false);
    }
  }

  String _formatMonthList(dynamic rawMonths) {
    if (rawMonths is! List || rawMonths.isEmpty) return tr('Non précisé');
    final names = <String>[];
    for (final m in rawMonths) {
      final idx = parseNum(m)?.toInt();
      if (idx != null && idx >= 1 && idx <= 12) {
        names.add(_monthsFr[idx - 1]);
      } else if (m != null) {
        names.add(m.toString());
      }
    }
    return names.isEmpty ? tr('Non précisé') : names.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 640;
    final hasAdvancedAnalytics = widget.apiService.can('advanced_analytics');
    final effectiveMode = (!hasAdvancedAnalytics &&
            (_activeMode == 'seasonality' || _activeMode == 'anomalies'))
        ? 'forecasts'
        : _activeMode;
    final trackRecord =
        hasAdvancedAnalytics ? _resolveTrackRecord(_selectedCommodity) : null;

    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 14 : 24,
        vertical: compact ? 14 : 20,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FDCard(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey(_selectedProvince),
                        initialValue: _selectedProvince,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Province',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 12, vertical: 12),
                        ),
                        items: _provinces
                            .map((p) => DropdownMenuItem(
                                  value: p,
                                  child: Text(p,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) {
                          setState(() {
                            _selectedProvince = v;
                            _anomaliesAllProvinces = false;
                          });
                          _loadCurrentMode();
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey(_selectedCommodity),
                        initialValue: _selectedCommodity,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: tr('Produit'),
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 12, vertical: 12),
                        ),
                        items: _commodities
                            .map((c) => DropdownMenuItem(
                                  value: c,
                                  child: Text(
                                    commodityLabelFr(c),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) {
                          setState(() => _selectedCommodity = v);
                          _loadCurrentMode();
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      avatar: Icon(
                        Icons.show_chart_rounded,
                        size: 16,
                        color: effectiveMode == 'forecasts'
                            ? FDTheme.blue
                            : FDTheme.subtle,
                      ),
                      label: Text(tr('Séries prévues')),
                      selected: effectiveMode == 'forecasts',
                      selectedColor: FDTheme.blueSoft,
                      labelStyle: TextStyle(
                        color: effectiveMode == 'forecasts'
                            ? FDTheme.blue
                            : FDTheme.body,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) {
                        if (_activeMode == 'forecasts') return;
                        setState(() => _activeMode = 'forecasts');
                        _loadCurrentMode();
                      },
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      avatar: Icon(
                        Icons.warning_amber_rounded,
                        size: 16,
                        color: effectiveMode == 'alerts'
                            ? FDTheme.danger
                            : FDTheme.subtle,
                      ),
                      label: Text(tr('Alertes (>15%)')),
                      selected: effectiveMode == 'alerts',
                      selectedColor: FDTheme.dangerSoft,
                      labelStyle: TextStyle(
                        color: effectiveMode == 'alerts'
                            ? FDTheme.danger
                            : FDTheme.body,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) {
                        if (_activeMode == 'alerts') return;
                        setState(() => _activeMode = 'alerts');
                        _loadCurrentMode();
                      },
                    ),
                    if (hasAdvancedAnalytics) ...[
                      const SizedBox(width: 8),
                      ChoiceChip(
                        avatar: Icon(
                          Icons.calendar_month_outlined,
                          size: 16,
                          color: effectiveMode == 'seasonality'
                              ? FDTheme.green
                              : FDTheme.subtle,
                        ),
                        label: Text(tr('Saisonnalité & Stockage')),
                        selected: effectiveMode == 'seasonality',
                        selectedColor: FDTheme.greenSoft,
                        labelStyle: TextStyle(
                          color: effectiveMode == 'seasonality'
                              ? FDTheme.greenDark
                              : FDTheme.body,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (_) {
                          if (_activeMode == 'seasonality') return;
                          setState(() => _activeMode = 'seasonality');
                          _loadCurrentMode();
                        },
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        avatar: Icon(
                          Icons.radar_rounded,
                          size: 16,
                          color: effectiveMode == 'anomalies'
                              ? FDTheme.warningDark
                              : FDTheme.subtle,
                        ),
                        label: Text(tr('Anomalies & Qualité')),
                        selected: effectiveMode == 'anomalies',
                        selectedColor: FDTheme.warning.withValues(alpha: 0.14),
                        labelStyle: TextStyle(
                          color: effectiveMode == 'anomalies'
                              ? FDTheme.warningDark
                              : FDTheme.body,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (_) {
                          if (_activeMode == 'anomalies') return;
                          setState(() => _activeMode = 'anomalies');
                          _loadCurrentMode();
                        },
                      ),
                    ],
                  ],
                ),
              ),
              if (trackRecord != null &&
                  (effectiveMode == 'forecasts' ||
                      effectiveMode == 'seasonality')) ...[
                const SizedBox(height: 12),
                _TrackRecordBanner(
                  commodityLabel:
                      commodityLabelFr(_selectedCommodity ?? 'Millet'),
                  trackRecord: trackRecord,
                ),
              ],
              const SizedBox(height: 14),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                _StateMessage(text: _error!, onRetry: _loadCurrentMode)
              else if (effectiveMode == 'alerts')
                ..._buildAlertsSection()
              else if (effectiveMode == 'seasonality')
                ..._buildSeasonalitySection()
              else if (effectiveMode == 'anomalies')
                ..._buildAnomaliesSection()
              else if (_items.isEmpty)
                _StateMessage(
                    text: tr('Aucune prévision disponible pour ces filtres.'))
              else ...[
                _buildForecastKpis(),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Text(
                        tr('{v1} résultat(s)', {'v1': _items.length}),
                        style: const TextStyle(
                          color: FDTheme.muted,
                          fontSize: AppText.caption,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (widget.onSelectPrompt != null)
                            TextButton.icon(
                              onPressed: () {
                                final comm = commodityLabelFr(
                                    _selectedCommodity ?? 'Millet');
                                final prov = _selectedProvince ?? 'Moundou';
                                widget.onSelectPrompt!(
                                  tr('Simule la rentabilité pour acheter du {v1} à {v2} et le revendre sur un autre marché au Tchad.',
                                      {'v1': comm, 'v2': prov}),
                                );
                              },
                              icon: const Icon(Icons.auto_awesome_outlined,
                                  size: 16),
                              label: Text(tr('Simuler marge (IA)'),
                                  style: TextStyle(
                                      fontSize: AppText.body,
                                      fontWeight: FontWeight.w600)),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                minimumSize: const Size(0, 36),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                          TextButton.icon(
                            onPressed: () => setState(() =>
                                _showTechnicalDetails = !_showTechnicalDetails),
                            icon: Icon(
                              _showTechnicalDetails
                                  ? Icons.visibility_off_outlined
                                  : Icons.tune_rounded,
                              size: 16,
                            ),
                            label: Text(
                              _showTechnicalDetails
                                  ? tr('Vue simple')
                                  : tr('Détails'),
                              style: const TextStyle(
                                  fontSize: AppText.body,
                                  fontWeight: FontWeight.w600),
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: FDTheme.subtle,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              minimumSize: const Size(0, 36),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: _copyForecastsCsv,
                            icon: const Icon(Icons.download_rounded, size: 16),
                            label: Text(tr('Copier CSV'),
                                style: TextStyle(
                                    fontSize: AppText.body,
                                    fontWeight: FontWeight.w600)),
                            style: TextButton.styleFrom(
                              foregroundColor: FDTheme.subtle,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              minimumSize: const Size(0, 36),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                ..._items.map((raw) {
                  final r = Map<String, dynamic>.from(raw as Map);
                  final lastRaw = parseNum(r['last_observed_price']);
                  final forecastRaw = parseNum(r['forecast_t1']);
                  if (lastRaw == null || forecastRaw == null || lastRaw <= 0) {
                    // Donnée absente : on le dit, on n'affiche ni 0 XAF/kg ni -100 %.
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: FDCard(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          tr(
                              '{v1} : prix observé ou prévision indisponible pour cette série.',
                              {
                                'v1':
                                    r['market_name'] ?? tr('Marché non précisé')
                              }),
                          style: const TextStyle(
                            color: FDTheme.muted,
                            fontSize: AppText.body,
                          ),
                        ),
                      ),
                    );
                  }
                  final last = lastRaw;
                  final forecast = forecastRaw;
                  final pct = ((forecast - last) / last) * 100;
                  final up = pct >= 0;
                  final ciLow = parseNum(r['ci_low_80']);
                  final ciHigh = parseNum(r['ci_high_80']);
                  final quality =
                      r['forecast_quality']?.toString() ?? 'standard';
                  final intervalStatus = r['interval_status']?.toString() ?? '';
                  final intervalLabel =
                      forecastIntervalLabelForStatus(intervalStatus);
                  final rawHorizons = r['forecast_horizons'];
                  final horizonRows = rawHorizons is List
                      ? rawHorizons
                          .whereType<Map>()
                          .map((item) => Map<String, dynamic>.from(item))
                          .toList()
                      : <Map<String, dynamic>>[];

                  // Hors du builder du StatefulBuilder : sinon il est réinitialisé à chaque rebuild et ne se déplie jamais.
                  bool expanded = false;

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: FDCard(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${r['market_name'] ?? tr('Marché non précisé')}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: FDTheme.ink,
                                    fontSize: AppText.heading,
                                  ),
                                ),
                              ),
                              if (quality == 'reduced') ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 5),
                                  decoration: BoxDecoration(
                                    color:
                                        FDTheme.warning.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(30),
                                  ),
                                  child: Text(
                                    tr('Confiance réduite'),
                                    style: TextStyle(
                                      color: FDTheme.warningDark,
                                      fontWeight: FontWeight.w700,
                                      fontSize: AppText.caption,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              _ChangeBadge(
                                text:
                                    '${up ? '+' : ''}${pct.toStringAsFixed(1)}%',
                                positive: !up,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 24,
                            runSpacing: 10,
                            children: [
                              _PriceValue(
                                label: tr('Dernier prix observé'),
                                value: '${formatXaf(last)} XAF/kg',
                              ),
                              _PriceValue(
                                label: tr('Prévision {v1}',
                                    {'v1': r['forecast_month'] ?? ''}),
                                value: '${formatXaf(forecast)} XAF/kg',
                              ),
                              _PriceValue(
                                label: tr('Sac 100 kg (prévu)'),
                                value: '${formatXaf(forecast * 100)} XAF',
                              ),
                            ],
                          ),
                          if (horizonRows.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.calendar_view_month_rounded,
                                  size: 19,
                                  color: FDTheme.blue,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    tr('Projection indicative sur six mois'),
                                    style: const TextStyle(
                                      color: FDTheme.ink,
                                      fontWeight: FontWeight.w700,
                                      fontSize: AppText.body,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              tr('Estimations distinctes par variante, classées par mois.'),
                              style: const TextStyle(
                                color: FDTheme.muted,
                                fontSize: AppText.caption,
                              ),
                            ),
                            const SizedBox(height: 10),
                            ...(() {
                              final grouped =
                                  <String, List<Map<String, dynamic>>>{};
                              for (final item in horizonRows) {
                                final rawVariant =
                                    item['commodity_source_label']
                                            ?.toString()
                                            .trim() ??
                                        '';
                                final variant = rawVariant.isEmpty
                                    ? tr('Variante non précisée')
                                    : rawVariant;
                                grouped
                                    .putIfAbsent(variant, () => [])
                                    .add(item);
                              }
                              final entries = grouped.entries.toList()
                                ..sort((a, b) => a.key.compareTo(b.key));
                              return entries.map((entry) {
                                final rows = entry.value
                                    .where((item) =>
                                        (item['forecast_month']
                                                ?.toString()
                                                .isNotEmpty ??
                                            false) &&
                                        (parseNum(item['predicted_price']) ??
                                                0) >
                                            0)
                                    .toList()
                                  ..sort((a, b) => (a['horizon'] as num? ?? 0)
                                      .compareTo(b['horizon'] as num? ?? 0));
                                if (rows.isEmpty) {
                                  return const SizedBox.shrink();
                                }
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: FDTheme.canvasSoft,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: FDTheme.line),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        entry.key,
                                        style: const TextStyle(
                                          color: FDTheme.ink,
                                          fontWeight: FontWeight.w700,
                                          fontSize: AppText.body,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        tr(
                                            'Dernière observation de cette variante : {v1}',
                                            {
                                              'v1': rows.first[
                                                      'last_observed_month'] ??
                                                  tr('indisponible'),
                                            }),
                                        style: const TextStyle(
                                          color: FDTheme.muted,
                                          fontSize: AppText.caption,
                                        ),
                                      ),
                                      Text(
                                        tr(
                                            'Couverture récente : {v1}/3 mois · Historique : {v2} mois',
                                            {
                                              'v1': parseNum(rows.first[
                                                          'recent_coverage_3m'])
                                                      ?.toInt() ??
                                                  0,
                                              'v2': parseNum(rows.first[
                                                          'history_observations'])
                                                      ?.toInt() ??
                                                  0,
                                            }),
                                        style: const TextStyle(
                                          color: FDTheme.muted,
                                          fontSize: AppText.caption,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      ...rows.map((item) {
                                        final month =
                                            item['forecast_month'].toString();
                                        final price =
                                            parseNum(item['predicted_price'])!;
                                        final horizon =
                                            parseNum(item['horizon'])
                                                    ?.toInt() ??
                                                0;
                                        final originCount = parseNum(item[
                                                    'benchmark_origin_count'])
                                                ?.toInt() ??
                                            0;
                                        final smape = parseNum(
                                            item['pooled_benchmark_smape_pct']);
                                        final cautious =
                                            item['reliability_status'] ==
                                                'caution';
                                        final statusLabel = cautious
                                            ? tr('Prudence')
                                            : tr('Preuves limitées');
                                        return Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 9,
                                            horizontal: 10,
                                          ),
                                          margin:
                                              const EdgeInsets.only(bottom: 6),
                                          decoration: BoxDecoration(
                                            color: FDTheme.surface,
                                            borderRadius:
                                                BorderRadius.circular(9),
                                            border:
                                                Border.all(color: FDTheme.line),
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      month,
                                                      style: const TextStyle(
                                                        color: FDTheme.ink,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        fontSize: AppText.body,
                                                      ),
                                                    ),
                                                  ),
                                                  Text(
                                                    tr('Horizon H{v1}',
                                                        {'v1': horizon}),
                                                    style: const TextStyle(
                                                      color: FDTheme.muted,
                                                      fontSize: AppText.caption,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.center,
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      '${formatXaf(price)} XAF/kg',
                                                      style: const TextStyle(
                                                        color: FDTheme.ink,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        fontSize:
                                                            AppText.heading,
                                                      ),
                                                    ),
                                                  ),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 8,
                                                      vertical: 4,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: cautious
                                                          ? FDTheme.warning
                                                              .withValues(
                                                                  alpha: 0.10)
                                                          : FDTheme.canvasSoft,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              20),
                                                    ),
                                                    child: Text(
                                                      statusLabel,
                                                      style: TextStyle(
                                                        color: cautious
                                                            ? FDTheme
                                                                .warningDark
                                                            : FDTheme.muted,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        fontSize:
                                                            AppText.caption,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                tr(
                                                    'Validation historique : {v1} origines',
                                                    {
                                                      'v1': originCount,
                                                    }),
                                                style: const TextStyle(
                                                  color: FDTheme.muted,
                                                  fontSize: AppText.caption,
                                                ),
                                              ),
                                              if (smape != null)
                                                Text(
                                                  tr(
                                                      'Repère benchmark global sMAPE : {v1} %',
                                                      {
                                                        'v1': smape
                                                            .toStringAsFixed(2),
                                                      }),
                                                  style: const TextStyle(
                                                    color: FDTheme.muted,
                                                    fontSize: AppText.caption,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        );
                                      }),
                                    ],
                                  ),
                                );
                              });
                            })(),
                            Container(
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color: FDTheme.warning.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color:
                                      FDTheme.warning.withValues(alpha: 0.30),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(
                                    Icons.info_outline_rounded,
                                    size: 17,
                                    color: FDTheme.warningDark,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      tr('Ces valeurs sont des projections MA3 indicatives, pas des prix observés ni garantis. La même moyenne des trois derniers mois est prolongée ; aucun intervalle de confiance calibré n’est disponible. Les horizons longs ont moins de validations historiques.'),
                                      style: const TextStyle(
                                        color: FDTheme.body,
                                        fontSize: AppText.caption,
                                        height: 1.4,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color: FDTheme.canvasSoft,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: FDTheme.line),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(
                                    Icons.info_outline_rounded,
                                    size: 17,
                                    color: FDTheme.muted,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      tr('Projection sur six mois non disponible pour cette série. Elle peut ne pas satisfaire les critères d’historique et de fraîcheur, ou ne pas encore avoir été publiée.'),
                                      style: const TextStyle(
                                        color: FDTheme.muted,
                                        fontSize: AppText.caption,
                                        height: 1.4,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          Text(
                            tr(
                                'Source : {v1}  •  Dernière observation : {v2}  •  Mois prévu : {v3}',
                                {
                                  'v1': r['source'] ?? tr('Non précisée'),
                                  'v2': r['last_observed_month'] ??
                                      tr('indisponible'),
                                  'v3':
                                      r['forecast_month'] ?? tr('indisponible')
                                }),
                            style: const TextStyle(
                                color: FDTheme.muted,
                                fontSize: AppText.caption),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            ciLow != null && ciHigh != null
                                ? tr('{v1} : {v2} – {v3} XAF/kg', {
                                    'v1': intervalLabel,
                                    'v2': formatXaf(ciLow),
                                    'v3': formatXaf(ciHigh)
                                  })
                                : tr('Intervalle de prévision : indisponible'),
                            key: const ValueKey('forecast-interval'),
                            style: const TextStyle(
                                color: FDTheme.muted,
                                fontSize: AppText.caption),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            tr('Estimation indicative, pas une promesse de prix.'),
                            key: ValueKey('forecast-indicative'),
                            style: TextStyle(
                                color: FDTheme.muted,
                                fontSize: AppText.caption,
                                fontStyle: FontStyle.italic),
                          ),
                          if (_showTechnicalDetails) ...[
                            const SizedBox(height: 6),
                            StatefulBuilder(
                              builder: (ctx, setLocal) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Semantics(
                                      button: true,
                                      expanded: expanded,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () => setLocal(
                                            () => expanded = !expanded),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 3),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  tr('Preuve & Détails du calcul'),
                                                  style: TextStyle(
                                                      fontSize: AppText.caption,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: FDTheme.blue),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              Icon(
                                                expanded
                                                    ? Icons
                                                        .keyboard_arrow_up_rounded
                                                    : Icons
                                                        .keyboard_arrow_down_rounded,
                                                size: 16,
                                                color: FDTheme.blue,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (expanded)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          tr(
                                              'Série normalisée en XAF/kg (source : {v1}, dernier relevé : {v2}). Statut de l’intervalle : {v3}. {v4}',
                                              {
                                                'v1': r['source'] ?? '—',
                                                'v2':
                                                    r['last_observed_month'] ??
                                                        '—',
                                                'v3': intervalStatus.isEmpty
                                                    ? 'absent'
                                                    : intervalStatus,
                                                'v4':
                                                    forecastIntervalEvidenceForStatus(
                                                        intervalStatus)
                                              }),
                                          style: const TextStyle(
                                              fontSize: AppText.caption,
                                              height: 1.45,
                                              color: FDTheme.muted),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ],
                          if (widget.onSelectPrompt != null) ...[
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: () {
                                  final comm = commodityLabelFr(
                                      _selectedCommodity ?? 'Millet');
                                  final mkt = r['market_name']?.toString() ??
                                      (_selectedProvince ?? '');
                                  widget.onSelectPrompt!(
                                    tr('Explique la prévision et fais un business plan pour du {v1} à {v2}.',
                                        {'v1': comm, 'v2': mkt}),
                                  );
                                },
                                icon: const Icon(Icons.auto_awesome_outlined,
                                    size: 15),
                                label: Text(tr('Analyser / Business Plan (IA)'),
                                    style:
                                        TextStyle(fontSize: AppText.caption)),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  minimumSize: const Size(0, 30),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }),
              ],
              const SizedBox(height: 12),
              Text(
                effectiveMode == 'alerts'
                    ? tr(
                        'Détection automatique des écarts entre le dernier prix observé et le prix attendu. Ce signal (>15 %) n’est pas une règle personnalisée ni une alerte sur une prévision future.')
                    : (effectiveMode == 'seasonality'
                        ? tr(
                            'Étude fondée sur les écarts saisonniers historiques (hors frais de transport et pertes).')
                        : (effectiveMode == 'anomalies'
                            ? tr(
                                'Signaux statistiques à vérifier sur le terrain avant engagement commercial ou décision de financement.')
                            : tr(
                                'Une prévision est une estimation issue du modèle, et non un prix observé ou garanti.'))),
                style: const TextStyle(
                    color: FDTheme.muted, fontSize: AppText.caption),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildAlertsSection() {
    if (_alerts.isEmpty) {
      return [
        const _StateMessage(
            text: 'Aucune alerte active (>15 %) pour ces filtres.'),
      ];
    }
    return [
      Text(
        tr('{v1} alerte(s) active(s)', {'v1': _alerts.length}),
        style: const TextStyle(
          color: FDTheme.muted,
          fontSize: AppText.caption,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 10),
      ..._alerts.map((raw) {
        final r = Map<String, dynamic>.from(raw as Map);
        final observed = parseNum(r['value'] ?? r['last_observed_price']) ?? 0;
        final expected = parseNum(r['predicted_price']) ?? 0;
        final dev = parseNum(r['deviation_pct']) ?? 0;
        final commRaw = r['commodity_std']?.toString() ?? '';

        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: FDCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${r['market_name'] ?? tr('Marché')} (${r['province'] ?? '—'})',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: FDTheme.ink,
                          fontSize: AppText.heading,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: FDTheme.danger.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(30),
                      ),
                      child: Text(
                        '${dev >= 0 ? '+' : ''}${dev.toStringAsFixed(1)}%',
                        style: const TextStyle(
                          color: FDTheme.danger,
                          fontWeight: FontWeight.w800,
                          fontSize: AppText.caption,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  commodityLabelFr(commRaw),
                  style: const TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w600,
                    color: FDTheme.blue,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 24,
                  runSpacing: 10,
                  children: [
                    _PriceValue(
                      label: tr('Prix observé'),
                      value: '${formatXaf(observed)} XAF/kg',
                    ),
                    _PriceValue(
                      label: tr('Prix attendu'),
                      value: '${formatXaf(expected)} XAF/kg',
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  tr('Source : {v1}  •  Mois : {v2}', {
                    'v1': r['source'] ?? tr('Non précisée'),
                    'v2': r['month'] ?? '—'
                  }),
                  style: const TextStyle(
                      color: FDTheme.muted, fontSize: AppText.caption),
                ),
              ],
            ),
          ),
        );
      }),
    ];
  }

  List<Widget> _buildSeasonalitySection() {
    final study = _seasonality;
    if (study == null || study['status'] != 'ok') {
      return [
        _StateMessage(
          text: tr(
              'Historique insuffisant pour établir une étude saisonnière fiable pour cette sélection.'),
        ),
      ];
    }

    final cal = study['calendar'] is Map
        ? Map<String, dynamic>.from(study['calendar'] as Map)
        : const <String, dynamic>{};
    final buyMonths =
        cal['buy_months'] ?? study['low_months'] ?? study['best_buy_months'];
    final sellMonths =
        cal['sell_months'] ?? study['high_months'] ?? study['best_sell_months'];
    final amplitude = parseNum(cal['amplitude_pct'] ?? study['amplitude_pct']);
    final buyDiscount = parseNum(cal['buy_discount_pct']);
    final sellPremium = parseNum(cal['sell_premium_pct']);
    final bool? isReliable =
        cal['reliable'] is bool ? cal['reliable'] as bool : null;
    final minYearsObserved = parseNum(cal['min_years_observed'])?.toInt();
    final strategy = study['storage_strategy'] is Map
        ? Map<String, dynamic>.from(study['storage_strategy'] as Map)
        : const <String, dynamic>{};
    final profile = study['profile'] is List
        ? (study['profile'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];
    final provincesComp = study['provinces'] is List
        ? (study['provinces'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];
    final caveats =
        study['caveats'] is List ? study['caveats'] as List : const <dynamic>[];
    final requestedProvince = study['requested_province']?.toString();
    final scopeProvince = study['scope_province']?.toString();
    final scope = scopeProvince ?? tr('Toutes provinces suivies');
    final commName = commodityLabelFr(
        study['commodity']?.toString() ?? _selectedCommodity ?? '');

    final typicalGap = parseNum(strategy['typical_gap_months'])?.toInt();
    final nYears = parseNum(strategy['n_years'])?.toInt();
    final p10Return = parseNum(strategy['p10_return_pct'])?.toDouble();
    final p90Return = parseNum(strategy['p90_return_pct'])?.toDouble();

    final storageOptions = <({double? value, String label})>[
      (value: null, label: tr('Sans frais (0%)')),
      (value: 1.5, label: tr('Stockage 1,5%/mois')),
      (value: 3.0, label: tr('Stockage 3%/mois')),
    ];

    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: storageOptions.map((opt) {
          final selected = _storageCostPctMonth == opt.value;
          return ChoiceChip(
            label: Text(opt.label),
            selected: selected,
            selectedColor: FDTheme.blueSoft,
            labelStyle: TextStyle(
              fontSize: AppText.body,
              color: selected ? FDTheme.blue : FDTheme.body,
              fontWeight: FontWeight.w600,
            ),
            onSelected: (_) {
              if (_storageCostPctMonth == opt.value) return;
              setState(() => _storageCostPctMonth = opt.value);
              _loadSeasonality();
            },
          );
        }).toList(),
      ),
      const SizedBox(height: 12),
      FDCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.calendar_month_rounded,
                      color: FDTheme.blue, size: 20),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$commName · $scope',
                    style: const TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w800,
                      color: FDTheme.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (isReliable != null)
                      FDBadge(
                        label: isReliable ? 'FIABLE' : 'PRUDENCE',
                        color: isReliable
                            ? FDTheme.greenDark
                            : FDTheme.warningDark,
                        backgroundColor: isReliable
                            ? FDTheme.greenSoft
                            : FDTheme.warning.withValues(alpha: 0.14),
                      ),
                    if (amplitude != null)
                      FDBadge(
                        label: tr('AMPLITUDE {v1} %',
                            {'v1': amplitude.toStringAsFixed(0)}),
                        color: FDTheme.blueDark,
                        backgroundColor: FDTheme.blueSoft,
                      ),
                  ],
                ),
              ],
            ),
            if (requestedProvince != null &&
                requestedProvince.isNotEmpty &&
                scopeProvince == null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: FDTheme.blueSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  tr('Historique propre à {v1} insuffisant : étude établie sur la tendance nationale (toutes provinces suivies).',
                      {'v1': requestedProvince}),
                  style: const TextStyle(
                      fontSize: AppText.caption,
                      color: FDTheme.blueDark,
                      height: 1.35),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 24,
              runSpacing: 12,
              children: [
                _PriceValue(
                  label: buyDiscount != null
                      ? tr('Mois favorables d’achat ({v1}%)',
                          {'v1': buyDiscount.toStringAsFixed(0)})
                      : tr('Mois favorables d’achat'),
                  value: _formatMonthList(buyMonths),
                ),
                _PriceValue(
                  label: sellPremium != null
                      ? tr('Mois hauts de revente (+{v1}%)',
                          {'v1': sellPremium.toStringAsFixed(0)})
                      : tr('Mois hauts de revente'),
                  value: _formatMonthList(sellMonths),
                ),
                if (typicalGap != null)
                  _PriceValue(
                    label: tr('Durée de stockage typique'),
                    value: tr('~{v1} mois', {'v1': typicalGap}),
                  ),
              ],
            ),
            if (minYearsObserved != null && minYearsObserved < 3) ...[
              const SizedBox(height: 10),
              Text(
                tr('Historique court : chaque mois n’a été observé que sur {v1} année(s).',
                    {'v1': minYearsObserved}),
                style: const TextStyle(
                  fontSize: AppText.caption,
                  fontWeight: FontWeight.w600,
                  color: FDTheme.warningDark,
                ),
              ),
            ],
            if (strategy['status'] == 'ok') ...[
              const SizedBox(height: 16),
              const Divider(height: 1, color: FDTheme.line),
              const SizedBox(height: 12),
              Text(
                tr(
                    'Stratégie achat au creux / vente au pic : {v1} % de réussite (rendement médian {v2} % sur {v3} cycles{v4})',
                    {
                      'v1': (parseNum(strategy['hit_rate_pct']) ?? 0)
                          .toStringAsFixed(0),
                      'v2': (parseNum(strategy['median_return_pct']) ?? 0)
                          .toStringAsFixed(1),
                      'v3': strategy['n_cycles'] ?? '—',
                      'v4': nYears != null
                          ? tr(' · {v1} ans', {'v1': nYears})
                          : ''
                    }),
                style: const TextStyle(
                  fontSize: AppText.bodyLarge,
                  fontWeight: FontWeight.w600,
                  color: FDTheme.inkSoft,
                  height: 1.45,
                ),
              ),
              if (p10Return != null && p90Return != null) ...[
                const SizedBox(height: 4),
                Text(
                  tr(
                      'Risque & potentiel historiques : 10 % pires cas ({v1}{v2} %) · 10 % meilleurs cas ({v3}{v4} %)',
                      {
                        'v1': p10Return >= 0 ? '+' : '',
                        'v2': p10Return.toStringAsFixed(0),
                        'v3': p90Return >= 0 ? '+' : '',
                        'v4': p90Return.toStringAsFixed(0)
                      }),
                  style: const TextStyle(
                    fontSize: AppText.body,
                    color: FDTheme.muted,
                    height: 1.4,
                  ),
                ),
              ],
              if (strategy['net_hit_rate_pct'] != null &&
                  strategy['net_median_return_pct'] != null) ...[
                const SizedBox(height: 6),
                Text(
                  tr(
                      'Rendement net après frais de stockage ({v1} %/mois) : {v2} % de réussite (médiane nette {v3} %)',
                      {
                        'v1': (parseNum(strategy['storage_cost_pct_month']) ??
                                _storageCostPctMonth ??
                                0)
                            .toStringAsFixed(1),
                        'v2': (parseNum(strategy['net_hit_rate_pct']) ?? 0)
                            .toStringAsFixed(0),
                        'v3': (parseNum(strategy['net_median_return_pct']) ?? 0)
                            .toStringAsFixed(1)
                      }),
                  style: const TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w600,
                    color: FDTheme.greenDark,
                    height: 1.4,
                  ),
                ),
              ],
            ] else if (strategy.isNotEmpty &&
                strategy['status'] != 'not_computed') ...[
              const SizedBox(height: 16),
              const Divider(height: 1, color: FDTheme.line),
              const SizedBox(height: 12),
              Text(
                tr(
                    'Taux de réussite non publié : historique insuffisant ({v1} cycle(s){v2}, minimum 3 années requis).',
                    {
                      'v1': strategy['n_cycles'] ?? 0,
                      'v2': nYears != null
                          ? tr(' sur {v1} an(s)', {'v1': nYears})
                          : ''
                    }),
                style: const TextStyle(
                    fontSize: AppText.body, color: FDTheme.muted, height: 1.4),
              ),
            ],
            if (caveats.isNotEmpty) ...[
              const SizedBox(height: 12),
              ...caveats.take(3).map(
                    (c) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '• $c',
                        style: const TextStyle(
                            fontSize: AppText.caption,
                            color: FDTheme.muted,
                            height: 1.4),
                      ),
                    ),
                  ),
            ],
          ],
        ),
      ),
      if (profile.isNotEmpty) ...[
        const SizedBox(height: 12),
        FDCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Profil saisonnier sur 12 mois'),
                style: TextStyle(
                    fontSize: AppText.heading,
                    fontWeight: FontWeight.w800,
                    color: FDTheme.ink),
              ),
              const SizedBox(height: 3),
              Text(
                tr('Écart mensuel moyen par rapport à la moyenne annuelle et régularité historique.'),
                style:
                    TextStyle(fontSize: AppText.caption, color: FDTheme.muted),
              ),
              const SizedBox(height: 12),
              ...profile.map((row) {
                final label = row['label']?.toString() ??
                    tr('Mois {v1}', {'v1': row['month'] ?? ''});
                final pct = parseNum(row['pct_vs_avg'])?.toDouble() ?? 0.0;
                final cons =
                    ((parseNum(row['consistency'])?.toDouble() ?? 0.0) * 100)
                        .round();
                final isLow = pct < 0;
                final barColor =
                    isLow ? FDTheme.green : const Color(0xFFD97706);
                final barRatio = (pct.abs() / 35.0).clamp(0.06, 1.0);

                return Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 78,
                        child: Text(
                          label,
                          style: const TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w600,
                            color: FDTheme.inkSoft,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: barRatio,
                            minHeight: 7,
                            backgroundColor: FDTheme.canvasSoft,
                            valueColor: AlwaysStoppedAnimation<Color>(barColor),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 58,
                        child: Text(
                          '${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)} %',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w700,
                            color:
                                isLow ? FDTheme.greenDark : FDTheme.warningDark,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 48,
                        child: Text(
                          '$cons %',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                              fontSize: AppText.caption, color: FDTheme.muted),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ],
      if (provincesComp.isNotEmpty) ...[
        const SizedBox(height: 12),
        FDCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Comparaison des provinces'),
                style: TextStyle(
                    fontSize: AppText.heading,
                    fontWeight: FontWeight.w800,
                    color: FDTheme.ink),
              ),
              const SizedBox(height: 3),
              Text(
                tr('Provinces classées par fiabilité et amplitude saisonnière (achat bas / vente haute).'),
                style:
                    TextStyle(fontSize: AppText.caption, color: FDTheme.muted),
              ),
              const SizedBox(height: 12),
              ...provincesComp.map((p) {
                final provName = p['province']?.toString() ?? '—';
                final amp = parseNum(p['amplitude_pct'])?.toDouble() ?? 0.0;
                final reliable = p['reliable'] == true;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: FDTheme.canvas,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: FDTheme.line),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                provName,
                                style: const TextStyle(
                                  fontSize: AppText.bodyLarge,
                                  fontWeight: FontWeight.w700,
                                  color: FDTheme.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                tr('Achat : {v1} · Vente : {v2}', {
                                  'v1': _formatMonthList(p['buy_months']),
                                  'v2': _formatMonthList(p['sell_months'])
                                }),
                                style: const TextStyle(
                                    fontSize: AppText.caption,
                                    color: FDTheme.muted),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FDBadge(
                          label:
                              '${amp.toStringAsFixed(0)} % · ${reliable ? tr('Fiable') : tr('Faible')}',
                          color: reliable
                              ? FDTheme.greenDark
                              : FDTheme.warningDark,
                          backgroundColor: reliable
                              ? FDTheme.greenSoft
                              : FDTheme.warning.withValues(alpha: 0.14),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    ];
  }

  Map<String, dynamic>? _resolveTrackRecord(String? commodity) {
    if (commodity == null || _trackRecords.isEmpty) return null;
    final direct = _trackRecords[commodity];
    if (direct is Map) return Map<String, dynamic>.from(direct);
    final lower = commodity.trim().toLowerCase();
    for (final entry in _trackRecords.entries) {
      if (entry.key.toLowerCase() == lower && entry.value is Map) {
        return Map<String, dynamic>.from(entry.value as Map);
      }
    }
    return null;
  }

  Widget _buildForecastKpis() {
    final prices = _items
        .whereType<Map>()
        .map((r) => parseNum(r['forecast_t1'])?.toDouble())
        .whereType<double>()
        .toList()
      ..sort();
    if (prices.isEmpty) return const SizedBox.shrink();
    final mid = prices.length ~/ 2;
    final medianFc = prices.length.isOdd
        ? prices[mid]
        : (prices[mid - 1] + prices[mid]) / 2.0;
    final spread = prices.last - prices.first;

    final chartData = <String, num>{};
    for (final raw in _items.whereType<Map>().take(6)) {
      final name = raw['market_name']?.toString().trim() ?? '';
      final fc = parseNum(raw['forecast_t1'])?.toDouble();
      if (name.isNotEmpty && fc != null) {
        chartData[name] = fc.round();
      }
    }

    final lastPrices = _items
        .whereType<Map>()
        .map((r) => parseNum(r['last_observed_price'])?.toDouble())
        .whereType<double>()
        .toList()
      ..sort();
    final medianLast = lastPrices.isNotEmpty
        ? (lastPrices.length.isOdd
            ? lastPrices[lastPrices.length ~/ 2]
            : (lastPrices[lastPrices.length ~/ 2 - 1] +
                    lastPrices[lastPrices.length ~/ 2]) /
                2.0)
        : medianFc;
    final trendPct =
        medianLast > 0 ? ((medianFc - medianLast) / medianLast) * 100.0 : 0.0;
    final trendLabel = trendPct > 1.5
        ? tr('Hausse attendue (+{v1}%)', {'v1': trendPct.toStringAsFixed(1)})
        : (trendPct < -1.5
            ? tr('Baisse attendue ({v1}%)', {'v1': trendPct.toStringAsFixed(1)})
            : tr('Prix stables ({v1}{v2}%)', {
                'v1': trendPct >= 0 ? '+' : '',
                'v2': trendPct.toStringAsFixed(1)
              }));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FDCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(
                trendPct > 1.5
                    ? Icons.trending_up_rounded
                    : (trendPct < -1.5
                        ? Icons.trending_down_rounded
                        : Icons.trending_flat_rounded),
                color: trendPct > 1.5 ? FDTheme.danger : FDTheme.green,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr(
                      'Verdict rapide · {v1} ({v2}) : {v3} · Sac 100 kg ≈ {v4} XAF',
                      {
                        'v1': commodityLabelFr(_selectedCommodity ?? 'Millet'),
                        'v2': _selectedProvince ?? '',
                        'v3': trendLabel,
                        'v4': formatXaf(medianFc * 100)
                      }),
                  style: const TextStyle(
                      color: FDTheme.ink,
                      fontSize: AppText.bodyLarge,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FDMetricCard(
              label: tr('Médiane prévue'),
              value: '${formatXaf(medianFc)} XAF/kg',
              icon: Icons.show_chart_rounded,
            ),
            FDMetricCard(
              label: tr('Sac 100 kg (médian)'),
              value: '${formatXaf(medianFc * 100)} XAF',
              icon: Icons.inventory_2_outlined,
            ),
            FDMetricCard(
              label: tr('Écart Min–Max'),
              value: '${formatXaf(spread)} XAF/kg',
              icon: Icons.swap_vert_rounded,
            ),
          ],
        ),
        if (chartData.length >= 2) ChartCard(data: chartData),
      ],
    );
  }

  void _copyForecastsCsv() {
    final buf = StringBuffer(
      'source,province,market_name,commodity,last_observed_month,last_observed_price_xaf_kg,forecast_month,forecast_t1_xaf_kg,sac_100kg_xaf,ci_low_80,ci_high_80,forecast_quality,interval_status,hist_mae_xaf_kg\n',
    );
    for (final raw in _items) {
      if (raw is! Map) continue;
      final fc = parseNum(raw['forecast_t1'])?.toDouble();
      final sac = fc != null ? (fc * 100).round().toString() : '';
      buf.writeln([
        raw['source'] ?? '',
        raw['province'] ?? _selectedProvince ?? '',
        '"${(raw['market_name'] ?? '').toString().replaceAll('"', '""')}"',
        '"${commodityLabelFr(raw['commodity_std']?.toString() ?? _selectedCommodity ?? '')}"',
        raw['last_observed_month'] ?? '',
        raw['last_observed_price'] ?? '',
        raw['forecast_month'] ?? '',
        raw['forecast_t1'] ?? '',
        sac,
        raw['ci_low_80'] ?? '',
        raw['ci_high_80'] ?? '',
        raw['forecast_quality'] ?? 'standard',
        raw['interval_status'] ?? 'unknown',
        raw['hist_mae'] ?? '',
      ].join(','));
    }
    Clipboard.setData(ClipboardData(text: buf.toString()));
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('Tableau CSV des prévisions copié pour Excel')),
          duration: Duration(seconds: 2),
        ),
      );
  }

  List<Widget> _buildAnomaliesSection() {
    final filters = <({String id, String label})>[
      (id: 'all', label: tr('Tous les signaux')),
      (id: 'arbitrage', label: tr('Écarts & Arbitrage')),
      (id: 'regional', label: tr('Chocs régionaux')),
      (id: 'quality', label: tr('Qualité relevés')),
    ];

    final filtered = _anomalies.where((raw) {
      if (raw is! Map) return false;
      final kind = raw['kind']?.toString() ?? '';
      switch (_anomalyFilter) {
        case 'arbitrage':
          return kind == 'divergence' ||
              kind == 'jump+divergence' ||
              kind == 'jump';
        case 'regional':
          return kind == 'regional';
        case 'quality':
          return kind == 'stale' || kind == 'stopped';
        default:
          return true;
      }
    }).toList();

    final totalAnom = _anomalies.whereType<Map>().length;
    final strongAnom = _anomalies
        .whereType<Map>()
        .where((r) => r['severity'] == 'forte')
        .length;
    final qualityAnom = _anomalies
        .whereType<Map>()
        .where((r) => r['kind'] == 'stale' || r['kind'] == 'stopped')
        .length;

    return [
      if (totalAnom > 0) ...[
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FDMetricCard(
              label: tr('Signaux détectés'),
              value: '$totalAnom',
              icon: Icons.radar_rounded,
            ),
            FDMetricCard(
              label: tr('Sévérité FORTE'),
              value: '$strongAnom',
              icon: Icons.priority_high_rounded,
            ),
            FDMetricCard(
              label: tr('Qualité relevés'),
              value: '$qualityAnom',
              icon: Icons.fact_check_outlined,
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilterChip(
            avatar: Icon(
              Icons.public_rounded,
              size: 16,
              color:
                  _anomaliesAllProvinces ? FDTheme.greenDark : FDTheme.subtle,
            ),
            label: Text(tr('Tout le Tchad')),
            selected: _anomaliesAllProvinces,
            selectedColor: FDTheme.greenSoft,
            labelStyle: TextStyle(
              fontSize: AppText.body,
              color: _anomaliesAllProvinces ? FDTheme.greenDark : FDTheme.body,
              fontWeight: FontWeight.w600,
            ),
            onSelected: (val) {
              setState(() => _anomaliesAllProvinces = val);
              _loadAnomalies();
            },
          ),
          ...filters.map((f) {
            final selected = _anomalyFilter == f.id;
            return ChoiceChip(
              label: Text(f.label),
              selected: selected,
              selectedColor: FDTheme.blueSoft,
              labelStyle: TextStyle(
                fontSize: AppText.body,
                color: selected ? FDTheme.blue : FDTheme.body,
                fontWeight: FontWeight.w600,
              ),
              onSelected: (_) {
                if (_anomalyFilter == f.id) return;
                setState(() => _anomalyFilter = f.id);
              },
            );
          }),
        ],
      ),
      const SizedBox(height: 12),
      if (filtered.isEmpty)
        _StateMessage(
          text: tr(
              'Aucun signal d’anomalie ou de qualité détecté pour ces filtres.'),
        )
      else ...[
        Text(
          tr('{v1} signal(aux) détecté(s)', {'v1': filtered.length}),
          style: const TextStyle(
            color: FDTheme.muted,
            fontSize: AppText.caption,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        ...filtered.map((raw) {
          final r = Map<String, dynamic>.from(raw as Map);
          final kind = r['kind']?.toString() ?? '';
          final severity = r['severity']?.toString() ?? tr('modérée');
          final source = r['source']?.toString().trim() ?? '';
          final marketName =
              r['market_name']?.toString().trim() ?? tr('Marché');
          final provinceName = r['province']?.toString().trim() ?? '';
          final isStrong = severity == 'forte';
          final isQuality = kind == 'stale' || kind == 'stopped';
          final value = parseNum(r['value'])?.toDouble() ?? 0.0;
          final reference = parseNum(r['reference'])?.toDouble() ?? 0.0;
          final changePct = parseNum(r['change_pct'])?.toDouble() ?? 0.0;
          final score = parseNum(r['score'])?.toDouble() ?? 0.0;
          final commLabel =
              commodityLabelFr(r['commodity_std']?.toString() ?? '');
          final kindLabel = _anomalyKindLabel(kind);
          final b2bHint =
              _anomalyB2bInsight(kind, changePct, score, value, source);

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: FDCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          _formatMarketTitle(marketName, provinceName),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: FDTheme.ink,
                            fontSize: AppText.heading,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FDBadge(
                        label: isStrong ? 'FORTE' : tr('MODÉRÉE'),
                        color: isStrong ? FDTheme.danger : FDTheme.warningDark,
                        backgroundColor: isStrong
                            ? FDTheme.dangerSoft
                            : FDTheme.warning.withValues(alpha: 0.14),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '$commLabel · ${r['month'] ?? '—'}',
                        style: const TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w600,
                          color: FDTheme.blue,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: FDTheme.canvasSoft,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: FDTheme.line),
                        ),
                        child: Text(
                          kindLabel,
                          style: const TextStyle(
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w600,
                            color: FDTheme.body,
                          ),
                        ),
                      ),
                      if (source.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: FDTheme.blueSoft,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            source == 'multi' ? tr('Multi-marchés') : source,
                            style: const TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w600,
                              color: FDTheme.blueDark,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (!isQuality)
                    Wrap(
                      spacing: 24,
                      runSpacing: 10,
                      children: [
                        _PriceValue(
                          label: tr('Prix observé'),
                          value: '${formatXaf(value)} XAF/kg',
                        ),
                        _PriceValue(
                          label: tr('Référence attendue'),
                          value: '${formatXaf(reference)} XAF/kg',
                        ),
                        _PriceValue(
                          label: tr('Écart'),
                          value:
                              '${changePct >= 0 ? '+' : ''}${changePct.toStringAsFixed(1)} %',
                        ),
                      ],
                    )
                  else
                    _PriceValue(
                      label: kind == 'stopped'
                          ? tr('Collecte interrompue')
                          : tr('Série figée'),
                      value: tr('{v1} mois · {v2} XAF/kg', {
                        'v1': score.toStringAsFixed(0),
                        'v2': formatXaf(value)
                      }),
                    ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: FDTheme.canvas,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: FDTheme.line),
                    ),
                    child: Text(
                      b2bHint,
                      style: const TextStyle(
                        fontSize: AppText.caption,
                        color: FDTheme.inkSoft,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    ];
  }

  String _formatMarketTitle(String market, String province) {
    if (province.isEmpty ||
        market.toLowerCase().contains(province.toLowerCase())) {
      return market;
    }
    return '$market ($province)';
  }

  String _anomalyKindLabel(String kind) {
    switch (kind) {
      case 'divergence':
        return tr('Écart inter-marchés');
      case 'jump+divergence':
        return tr('Saut & Écart');
      case 'regional':
        return tr('Épisode régional');
      case 'jump':
        return tr('Saut brusque');
      case 'stale':
        return tr('Prix figé');
      case 'stopped':
        return tr('Collecte arrêtée');
      default:
        return kind;
    }
  }

  String _anomalyB2bInsight(
    String kind,
    double changePct,
    double score,
    double value,
    String source,
  ) {
    final srcPrefix = source.isNotEmpty && source != 'multi'
        ? tr('Source {v1}', {'v1': source})
        : tr('Collecte');
    switch (kind) {
      case 'stopped':
        return tr(
            '{v1} interrompue depuis {v2} mois : appuyez-vous sur les prévisions actives (FEWS NET) ou vérifiez le cours sur place avant contrat.',
            {'v1': srcPrefix, 'v2': score.toStringAsFixed(0)});
      case 'stale':
        return tr(
            '{v1} figée à {v2} XAF/kg depuis {v3} mois : ne pas engager de chiffrage sur cette seule série.',
            {
              'v1': srcPrefix,
              'v2': formatXaf(value),
              'v3': score.toStringAsFixed(0)
            });
      case 'regional':
        return tr(
            'Choc provincial coordonné : vérifiez l’état des routes, la logistique et l’offre régionale.');
      case 'divergence':
      case 'jump+divergence':
        if (changePct <= -15) {
          return tr(
              'Décote locale marquée par rapport aux marchés pairs : piste potentielle d’approvisionnement B2B (à confirmer sur place).');
        }
        if (changePct >= 15) {
          return tr(
              'Prime locale marquée par rapport aux marchés pairs : tension d’offre ou débouché vendeur potentiel.');
        }
        return tr(
            'Décrochage par rapport aux marchés pairs : vérifiez les conditions locales d’offre et de transport.');
      default:
        return tr(
            'Variation mensuelle atypique : confirmez s’il s’agit d’un choc d’offre ou d’une anomalie de relevé.');
    }
  }
}

class _TrackRecordBanner extends StatelessWidget {
  final String commodityLabel;
  final Map<String, dynamic> trackRecord;

  const _TrackRecordBanner({
    required this.commodityLabel,
    required this.trackRecord,
  });

  @override
  Widget build(BuildContext context) {
    final verdict = trackRecord['verdict']?.toString() ?? 'equivalent';
    final vsNaive = parseNum(trackRecord['vs_naive_pct'])?.toDouble() ?? 0.0;
    final months = parseNum(trackRecord['months'])?.toInt() ?? 12;
    final sampleNote = forecastTrackRecordSampleLabel(trackRecord);

    final Color bg;
    final Color border;
    final Color fg;
    final IconData icon;
    final String title;
    final String subtitle;

    if (verdict == 'better') {
      bg = FDTheme.greenSoft;
      border = FDTheme.greenBorder;
      fg = FDTheme.greenDark;
      icon = Icons.verified_outlined;
      title = tr(
          'Fiabilité vérifiée ({v1} mois · {v2}) : +{v3} % plus précis que la référence naïve',
          {
            'v1': months,
            'v2': commodityLabel,
            'v3': vsNaive.abs().toStringAsFixed(0)
          });
      subtitle = tr(
          'Exploitable pour calibrer vos achats, stocks et besoins de trésorerie B2B.');
    } else if (verdict == 'worse') {
      bg = FDTheme.warning.withValues(alpha: 0.10);
      border = FDTheme.warning.withValues(alpha: 0.35);
      fg = FDTheme.warningDark;
      icon = Icons.info_outline_rounded;
      title = tr(
          'Prudence modèle ({v1} mois · {v2}) : écart supérieur de {v3} % à la référence naïve',
          {
            'v1': months,
            'v2': commodityLabel,
            'v3': vsNaive.abs().toStringAsFixed(0)
          });
      subtitle = tr(
          'Privilégiez des engagements courts et croisez avec les cours locaux.');
    } else {
      bg = FDTheme.blueSoft;
      border = FDTheme.blue.withValues(alpha: 0.25);
      fg = FDTheme.blueDark;
      icon = Icons.balance_outlined;
      title = tr(
          'Fiabilité ({v1} mois · {v2}) : précision équivalente au prix du mois précédent',
          {'v1': months, 'v2': commodityLabel});
      subtitle = tr(
          'Croisez la prévision avec les écarts inter-marchés et la saisonnalité.');
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$subtitle $sampleNote',
                  style: TextStyle(
                    fontSize: AppText.caption,
                    color: fg.withValues(alpha: 0.85),
                    height: 1.35,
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

class _PriceValue extends StatelessWidget {
  final String label;
  final String value;
  const _PriceValue({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: AppText.caption, color: FDTheme.muted)),
          const SizedBox(height: 3),
          Text(
            value,
            style: const TextStyle(
              fontSize: AppText.title,
              fontWeight: FontWeight.w800,
              color: FDTheme.ink,
            ),
          ),
        ],
      );
}

class _ChangeBadge extends StatelessWidget {
  final String text;
  final bool positive;
  const _ChangeBadge({required this.text, required this.positive});

  @override
  Widget build(BuildContext context) {
    final color = positive ? FDTheme.green : const Color(0xFFB54745);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text(
        text,
        style: TextStyle(
            color: color,
            fontWeight: FontWeight.w800,
            fontSize: AppText.caption),
      ),
    );
  }
}

class _StateMessage extends StatelessWidget {
  final String text;
  final VoidCallback? onRetry;
  const _StateMessage({required this.text, this.onRetry});

  @override
  Widget build(BuildContext context) => FDCard(
        child: Column(
          children: [
            const Icon(Icons.query_stats, size: 30, color: FDTheme.muted),
            const SizedBox(height: 10),
            Text(text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: FDTheme.muted)),
            if (onRetry != null)
              TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: Text(tr('Réessayer')),
              ),
          ],
        ),
      );
}
