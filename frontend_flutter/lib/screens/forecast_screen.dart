import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import 'package:flutter/services.dart';
import '../core/fd_theme.dart';
import '../core/utils/error_text.dart';
import '../core/utils/formatters.dart';
import '../services/api_service.dart';
import '../widgets/chat/data_cards.dart';
import '../l10n/app_locale.dart';

part 'forecast_helpers.dart';
part 'forecast_widgets.dart';

/// Libellé honnête du niveau de calibration d'un intervalle de prévision.
String forecastIntervalLabelForStatus(String status) {
  switch (status) {
    case 'calibrated_80':
      return tr('Fourchette indicative (calibration non validée)');
    case 'wide_reduced':
      return tr('Fourchette indicative élargie (série lacunaire)');
    case 'insufficient_history':
      return tr('Fourchette indicative (historique insuffisant)');
    default:
      return tr('Fourchette indicative (calibration non confirmée)');
  }
}

/// Explique ce que le statut permet réellement d'affirmer.
String forecastIntervalEvidenceForStatus(String status) {
  switch (status) {
    case 'calibrated_80':
      return tr(
          'Le backtest temporel disponible ne confirme pas une couverture stable à 80 %. Cette fourchette reste indicative et ne doit pas être interprétée comme un intervalle calibré.');
    case 'wide_reduced':
      return tr(
          'Historique lacunaire et couverture statistique non validée : cette fourchette est indicative, même si elle est élargie.');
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
  bool _refreshing = false;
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
    final hasData = _items.isNotEmpty;
    setState(() {
      _loading = !hasData;
      _refreshing = hasData;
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
      if (mounted && token == _requestToken) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _loadAlerts() async {
    final token = ++_requestToken;
    final hasData = _alerts.isNotEmpty;
    setState(() {
      _loading = !hasData;
      _refreshing = hasData;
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
      if (mounted && token == _requestToken) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _loadAnomalies() async {
    final token = ++_requestToken;
    final hasData = _anomalies.isNotEmpty;
    setState(() {
      _loading = !hasData;
      _refreshing = hasData;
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
      if (mounted && token == _requestToken) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _loadSeasonality() async {
    final token = ++_requestToken;
    final hasData = _seasonality != null;
    setState(() {
      _loading = !hasData;
      _refreshing = hasData;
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
                '{v1}\nPassez à l’abonnement PRO depuis Mon compte → Abonnement & Quotas pour débloquer cette étude, ou utilisez l’Assistant IA.',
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
      if (mounted && token == _requestToken) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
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
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final provinceField = DropdownButtonFormField<String>(
                      key: ValueKey(_selectedProvince),
                      initialValue: _selectedProvince,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Province',
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
                    );
                    final commodityField = DropdownButtonFormField<String>(
                      key: ValueKey(_selectedCommodity),
                      initialValue: _selectedCommodity,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: tr('Produit'),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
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
                    );
                    if (constraints.maxWidth < 520) {
                      return Column(
                        children: [
                          provinceField,
                          const SizedBox(height: 10),
                          commodityField,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: provinceField),
                        const SizedBox(width: 10),
                        Expanded(child: commodityField),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('forecast-mode-$effectiveMode'),
                initialValue: effectiveMode,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tr('Mode d’analyse'),
                  prefixIcon: const Icon(Icons.tune_rounded),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'forecasts',
                    child: Text(
                      tr('Séries prévues'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'alerts',
                    child: Text(
                      tr('Alertes (>15 %)'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (hasAdvancedAnalytics)
                    DropdownMenuItem(
                      value: 'seasonality',
                      child: Text(
                        tr('Saisonnalité & Stockage'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (hasAdvancedAnalytics)
                    DropdownMenuItem(
                      value: 'anomalies',
                      child: Text(
                        tr('Anomalies & Qualité'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value == null || value == _activeMode) return;
                  setState(() => _activeMode = value);
                  _loadCurrentMode();
                },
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
              if (_refreshing && !_loading)
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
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
                                label: tr(
                                  'Prévision {v1}',
                                  {'v1': r['forecast_month'] ?? ''},
                                ),
                                value: '${formatXaf(forecast)} XAF/kg',
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            intervalLabel,
                            key: const ValueKey('forecast-interval'),
                            style: const TextStyle(
                              color: FDTheme.muted,
                              fontSize: AppText.caption,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            tr(
                              'Estimation indicative, pas une promesse de prix.',
                            ),
                            key: ValueKey('forecast-indicative'),
                            style: const TextStyle(
                              color: FDTheme.muted,
                              fontSize: AppText.caption,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                          if (_showTechnicalDetails) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AppColors.line),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr('Données de référence'),
                                    style: const TextStyle(
                                      fontSize: AppText.caption,
                                      fontWeight: FontWeight.w700,
                                      color: FDTheme.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    tr(
                                      'Source : {v1} · Dernière observation : {v2} · Mois prévu : {v3}',
                                      {
                                        'v1': r['source'] ?? tr('Non précisée'),
                                        'v2': r['last_observed_month'] ??
                                            tr('indisponible'),
                                        'v3': r['forecast_month'] ??
                                            tr('indisponible'),
                                      },
                                    ),
                                    style: const TextStyle(
                                      color: FDTheme.muted,
                                      fontSize: AppText.caption,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    ciLow != null && ciHigh != null
                                        ? tr('{v1} : {v2} – {v3} XAF/kg', {
                                            'v1': intervalLabel,
                                            'v2': formatXaf(ciLow),
                                            'v3': formatXaf(ciHigh),
                                          })
                                        : tr(
                                            'Fourchette indicative : indisponible',
                                          ),
                                    key: const ValueKey(
                                      'forecast-interval-range',
                                    ),
                                    style: const TextStyle(
                                      color: FDTheme.muted,
                                      fontSize: AppText.caption,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    tr('Sac 100 kg (prévu) : {v1} XAF', {
                                      'v1': formatXaf(forecast * 100),
                                    }),
                                    style: const TextStyle(
                                      color: FDTheme.muted,
                                      fontSize: AppText.caption,
                                    ),
                                  ),
                                ],
                              ),
                            ),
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
                                              'Série en XAF/kg (source : {v1}, dernier relevé : {v2}). {v3}',
                                              {
                                                'v1': r['source'] ?? '—',
                                                'v2':
                                                    r['last_observed_month'] ??
                                                        '—',
                                                'v3':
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
              if (effectiveMode != 'forecasts') ...[
                const SizedBox(height: 12),
                Text(
                  effectiveMode == 'alerts'
                      ? tr(
                          'Détection automatique des écarts entre le dernier prix observé et le prix attendu (>15 %).')
                      : (effectiveMode == 'seasonality'
                          ? tr(
                              'Étude fondée sur les écarts saisonniers historiques (hors frais de transport et pertes).')
                          : tr(
                              'Signaux statistiques à vérifier sur le terrain avant engagement commercial ou décision de financement.')),
                  style: const TextStyle(
                      color: FDTheme.muted, fontSize: AppText.caption),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildAlertsSection() {
    if (_alerts.isEmpty) {
      return [
        _StateMessage(
            text: tr('Aucune alerte active (>15 %) pour ces filtres.')),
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
        final observed = parseNum(r['value'] ?? r['last_observed_price']);
        final expected = parseNum(r['predicted_price']);
        final dev = parseNum(r['deviation_pct']);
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
                        dev == null
                            ? tr('indisponible')
                            : '${dev >= 0 ? '+' : ''}${dev.toStringAsFixed(1)}%',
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
                      value: observed == null
                          ? tr('indisponible')
                          : '${formatXaf(observed)} XAF/kg',
                    ),
                    _PriceValue(
                      label: tr('Prix attendu'),
                      value: expected == null
                          ? tr('indisponible')
                          : '${formatXaf(expected)} XAF/kg',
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
            LayoutBuilder(
              builder: (context, constraints) {
                final headerRow = Row(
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
                  ],
                );
                final badges = Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (isReliable != null)
                      FDBadge(
                        label: isReliable ? tr('FIABLE') : tr('PRUDENCE'),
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
                );
                if (constraints.maxWidth < 540) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      headerRow,
                      const SizedBox(height: 8),
                      badges,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: headerRow),
                    const SizedBox(width: 8),
                    badges,
                  ],
                );
              },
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
              const SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(
                    width: 78,
                    child: Text(
                      tr('Mois'),
                      style: const TextStyle(
                          fontSize: AppText.caption,
                          fontWeight: FontWeight.w600,
                          color: FDTheme.subtle),
                    ),
                  ),
                  const Expanded(child: SizedBox()),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 58,
                    child: Text(
                      tr('Écart'),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                          fontSize: AppText.caption,
                          fontWeight: FontWeight.w600,
                          color: FDTheme.subtle),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 48,
                    child: Text(
                      tr('Régul.'),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                          fontSize: AppText.caption,
                          fontWeight: FontWeight.w600,
                          color: FDTheme.subtle),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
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
                        label: isStrong ? tr('FORTE') : tr('MODÉRÉE'),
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
}
