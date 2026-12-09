import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/pdf_download.dart';
import '../services/api_service.dart';
import '../core/utils/error_text.dart';

/// Espace Marché PRO (P3) : Prévisions 4 cultures avec MAPE, Arbitrage inter-provinces,
/// Watchlists & Alertes de prix, et Export CSV institutionnel.
class MarketProScreen extends StatefulWidget {
  final ApiService apiService;
  final bool embedded;
  final void Function(String prompt)? onAskAssistant;
  final void Function(String prompt, Map<String, dynamic> studyContext)?
      onAskAssistantWithContext;

  const MarketProScreen({
    super.key,
    required this.apiService,
    this.embedded = false,
    this.onAskAssistant,
    this.onAskAssistantWithContext,
  });

  @override
  State<MarketProScreen> createState() => _MarketProScreenState();
}

class _MarketProScreenState extends State<MarketProScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  static Map<String, String> get _cropLabels => {
        'millet': 'Mil',
        'sorghum': tr('Sorgho rouge'),
        'maize': tr('Maïs blanc'),
        'groundnut_raw': 'Arachide',
        'rice_local': 'Riz local',
        'sesame': 'Sésame',
        'cowpeas': tr('Niébé (Haricot)'),
      };

  Map<String, dynamic>? _overview;
  Map<String, dynamic>? _radar;
  bool _loading = true;
  bool _creatingWatch = false;
  bool _exportingCsv = false;
  String? _error;

  String _watchCrop = 'millet';
  String _watchDirection = 'above';
  final _thresholdCtrl = TextEditingController();
  final _provinceCtrl = TextEditingController();

  String _arbCrop = 'millet';
  final _arbTransportCtrl = TextEditingController();
  final _arbTonnageCtrl = TextEditingController();
  Map<String, dynamic>? _arbResult;
  bool _loadingArb = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _thresholdCtrl.dispose();
    _provinceCtrl.dispose();
    _arbTransportCtrl.dispose();
    _arbTonnageCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final radarFuture = widget.apiService.can('agro_pro')
          ? widget.apiService
              .getAgroCampaignRadar()
              .catchError((_) => const <String, dynamic>{})
          : Future.value(const <String, dynamic>{});
      final results = await Future.wait([
        widget.apiService.getMarketProOverview(),
        radarFuture,
      ]);
      if (!mounted) return;
      setState(() {
        _overview = results[0];
        _radar = results[1].isNotEmpty ? results[1] : null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = errText(e);
        _loading = false;
      });
    }
  }

  Future<void> _addWatch() async {
    if (_creatingWatch) return;
    final val =
        double.tryParse(_thresholdCtrl.text.trim().replaceAll(',', '.'));
    if (val == null || !val.isFinite || val <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Saisissez un seuil fini en XAF/kg supérieur à 0.'),
          ),
        ),
      );
      return;
    }
    setState(() => _creatingWatch = true);
    try {
      await widget.apiService.createMarketWatchlist(
        cropId: _watchCrop,
        thresholdXafKg: val,
        direction: _watchDirection,
        province: _provinceCtrl.text.trim(),
      );
      _thresholdCtrl.clear();
      _provinceCtrl.clear();
      await _load();
    } catch (e) {
      if (!mounted) return;
      final userError = errText(e);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
    } finally {
      if (mounted) setState(() => _creatingWatch = false);
    }
  }

  Future<void> _deleteWatch(String watchId) async {
    try {
      await widget.apiService.deleteMarketWatchlist(watchId);
      await _load();
    } catch (e) {
      if (!mounted) return;
      final userError = errText(e);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
    }
  }

  Future<void> _exportCsv() async {
    if (_exportingCsv) return;
    setState(() => _exportingCsv = true);
    try {
      final bytes = await widget.apiService.downloadMarketProCsv();
      triggerFileDownload(
        bytes,
        'freedata_market_pro.csv',
        'text/csv;charset=utf-8',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Export CSV institutionnel téléchargé.'))),
      );
    } catch (e) {
      if (!mounted) return;
      final userError = errText(e);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
    } finally {
      if (mounted) setState(() => _exportingCsv = false);
    }
  }

  void _askAssistantAboutArbitrage({required bool createBusinessPlan}) {
    final result = _arbResult;
    if (result == null ||
        (widget.onAskAssistant == null &&
            widget.onAskAssistantWithContext == null)) {
      return;
    }

    final routes = ((result['routes'] as List?) ?? const [])
        .whereType<Map>()
        .take(3)
        .toList();
    if (routes.isEmpty) return;

    final first = routes.first;
    final origin = first['origin_province']?.toString() ?? '';
    final destination = first['dest_province']?.toString() ?? '';
    final routeSummary = routes.map((route) {
      final routeOrigin = route['origin_province'] ?? tr('Origine');
      final routeDestination = route['dest_province'] ?? tr('Destination');
      final margin =
          route['net_margin_xaf_kg'] ?? route['spread_xaf_kg'] ?? 'N/D';
      final total = route['estimated_net_margin_xaf'] ?? 'N/D';
      final roi = route['roi_pct'] ?? 'N/D';
      final isGrossOnly = route['net_margin_xaf_kg'] == null;
      final marginLabel =
          isGrossOnly ? tr('écart brut') : tr('marge après transport déclaré');
      final totalLabel = total == 'N/D' ? tr('non calculé') : '$total';
      final roiLabel = roi == 'N/D' ? tr('non calculé') : '$roi %';
      final signal = route['commercial_signal'] ?? tr('non évalué');
      return tr(
          '- {v1} → {v2} : {v3} {v4} XAF/kg ; résultat total {v5} XAF ; ROI {v6} ; signal {v7}.',
          {
            'v1': routeOrigin,
            'v2': routeDestination,
            'v3': marginLabel,
            'v4': margin,
            'v5': totalLabel,
            'v6': roiLabel,
            'v7': signal
          });
    }).join('\n');

    final transportInput = _arbTransportCtrl.text.trim();
    final tonnageInput = _arbTonnageCtrl.text.trim();
    final commonContext = <String>[
      'Culture : ${_cropLabels[_arbCrop] ?? _arbCrop}.',
      tr('Coût de transport déclaré : {v1}.', {
        'v1':
            transportInput.isEmpty ? 'non renseigné' : '$transportInput XAF/kg'
      }),
      tr('Tonnage déclaré : {v1}.', {
        'v1': tonnageInput.isEmpty
            ? 'non renseigné'
            : tr('{v1} tonne(s)', {'v1': tonnageInput})
      }),
      tr('Écart moyen constaté sur le passé affiché : ± {v1} % (MAPE).',
          {'v1': result['historical_mape_pct'] ?? 'N/D'}),
      tr('Résultats du simulateur :'),
      routeSummary,
    ].join('\n');

    final prompt = createBusinessPlan
        ? <String>[
            tr(
                'Prépare un business plan agricole professionnel pour la commercialisation de {v1}, sur le corridor {v2} vers {v3}.',
                {
                  'v1': _cropLabels[_arbCrop] ?? _arbCrop,
                  'v2': origin,
                  'v3': destination
                }),
            commonContext,
            tr('Utilise ces paramètres comme contexte de la simulation affichée, puis recoupe les prix avec les données observées et les prévisions disponibles dans FreeData.AI. Distingue les données vérifiées des hypothèses.'),
            tr('Le capital initial ne m’a pas encore été fourni : demande-le avant de produire les projections financières. Ne suppose aucun capital, coût ou prix manquant.'),
          ].join('\n')
        : <String>[
            tr('Explique les résultats du simulateur d’arbitrage inter-provinces de FreeData.AI.'),
            commonContext,
            tr('Explique clairement la différence entre écart brut, marge nette, résultat total et ROI ; décris les principaux coûts et risques, explique ce que signifie le MAPE historique, et distingue les données observées, les prévisions et les hypothèses.'),
            tr('Ne modifie pas les résultats affichés et signale toute limite ou donnée manquante.'),
          ].join('\n');

    double? parseInput(String raw) =>
        double.tryParse(raw.trim().replaceAll(',', '.'));
    final tonnage = parseInput(tonnageInput);
    final transportPerKg = parseInput(transportInput);
    final context = <String, dynamic>{
      'context_version': 1,
      'project_profile': 'agricultural_trading',
      'product_activity': {
        'commodity': _arbCrop,
        'activity_type': 'interprovincial_arbitrage',
        'quantity_kg': tonnage == null ? null : tonnage * 1000,
      },
      'geography': {
        'origin_province': origin,
        'dest_province': destination,
        'provinces_mentioned': [origin, destination],
      },
      'budget_and_assumptions': {
        'capital_xaf': null,
        'transport_cost_per_kg': transportPerKg,
        'monthly_fixed_costs_xaf': null,
        'historical_mape_pct': result['historical_mape_pct'],
      },
      'objectives': [
        createBusinessPlan
            ? tr(
                'Préparer un business plan de négoce agricole sur le corridor sélectionné')
            : tr('Expliquer les résultats de l’arbitrage interprovincial'),
      ],
      'user_instructions': [
        tr('Ne pas modifier les résultats affichés par le simulateur.'),
        tr('Distinguer écart brut et marge nette après transport.'),
        tr('Ne pas inventer de capital, coût, prix ou débouché manquant.'),
        tr('Distinguer les prix observés, les prévisions, les hypothèses et le MAPE historique.'),
      ],
      'missing_information': [
        'capital_xaf',
        if (transportPerKg == null) 'transport_cost_per_kg',
      ],
      'sources_and_evidence_preferences': [
        tr('Recouper les prix avec les données observées et les prévisions disponibles, en précisant leur date et leur périmètre.'),
      ],
      'report_format': 'chat',
      'report_language': 'fr',
    };
    if (widget.onAskAssistantWithContext != null) {
      widget.onAskAssistantWithContext!(prompt, context);
    } else {
      widget.onAskAssistant!(prompt);
    }
  }

  Future<void> _runArbitrageSim() async {
    if (_loadingArb) return;
    setState(() {
      _loadingArb = true;
      _arbResult = null;
    });
    try {
      final transport =
          double.tryParse(_arbTransportCtrl.text.trim().replaceAll(',', '.'));
      final tonnage =
          double.tryParse(_arbTonnageCtrl.text.trim().replaceAll(',', '.'));
      if ((transport != null && (!transport.isFinite || transport < 0)) ||
          (_arbTransportCtrl.text.trim().isNotEmpty && transport == null)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Le coût de transport doit être un nombre fini positif ou nul.'),
            ),
          ),
        );
        return;
      }
      if ((tonnage != null && (!tonnage.isFinite || tonnage <= 0)) ||
          (_arbTonnageCtrl.text.trim().isNotEmpty && tonnage == null)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Le tonnage doit être un nombre fini supérieur à 0.'),
            ),
          ),
        );
        return;
      }
      final res = await widget.apiService.getSpatialArbitrage(
        cropId: _arbCrop,
        transportCostXafKg: transport,
        tonnage: tonnage,
      );
      if (mounted) setState(() => _arbResult = res);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errText(e))));
      }
    } finally {
      if (mounted) setState(() => _loadingArb = false);
    }
  }

  Future<void> _openCreditPassportAgroDialog() async {
    final provCtrl = TextEditingController(text: 'Logone Occidental');
    final areaCtrl = TextEditingController();
    final loanCtrl = TextEditingController(text: '500000');
    String cropId = 'millet';
    Map<String, dynamic>? result;
    bool loading = false;
    String? err;

    String fmtInt(dynamic v) {
      if (v is num) {
        final s = v.round().toString();
        final buf = StringBuffer();
        for (var i = 0; i < s.length; i++) {
          final rev = s.length - i;
          if (i > 0 && rev % 3 == 0) buf.write(' ');
          buf.write(s[i]);
        }
        return buf.toString();
      }
      return '—';
    }

    String scenarioTitle(Map s) {
      switch (s['scenario']?.toString()) {
        case 'stress_floor':
          return tr('Plancher de stress (prix min observé)');
        case 'central_ml':
          return tr('Scénario central (prévision du mois suivant)');
        case 'storage_90d':
          return tr('Arbitrage stockage 90 jours (médiane)');
        default:
          return s['description']?.toString() ?? tr('Scénario');
      }
    }

    final route = DialogRoute<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final maxW = (MediaQuery.sizeOf(ctx).width - 48).clamp(280.0, 540.0);
          final wideForm = maxW >= 440;
          final cp = result?['market_credit_passport'] is Map
              ? Map<String, dynamic>.from(
                  result!['market_credit_passport'] as Map)
              : null;
          final scenarios = ((result?['scenarios'] as List?) ?? const [])
              .whereType<Map>()
              .toList();
          final schedule =
              ((result?['repayment_schedule'] as List?) ?? const [])
                  .whereType<Map>()
                  .toList();

          Widget fieldPair(Widget a, Widget b) {
            if (wideForm) {
              return Row(
                children: [
                  Expanded(child: a),
                  const SizedBox(width: 10),
                  Expanded(child: b),
                ],
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [a, const SizedBox(height: 8), b],
            );
          }

          return AlertDialog(
            title: Row(
              children: [
                const Icon(Icons.verified_user_outlined,
                    size: 20, color: AppColors.blue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Passeport Crédit Agro (3 scénarios)'),
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: maxW,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    fieldPair(
                      TextField(
                        controller: provCtrl,
                        decoration: InputDecoration(labelText: tr('Province')),
                      ),
                      DropdownButtonFormField<String>(
                        initialValue: cropId,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: tr('Culture')),
                        items: _cropLabels.entries
                            .map((e) => DropdownMenuItem(
                                value: e.key, child: Text(tr(e.value))))
                            .toList(),
                        onChanged: (v) =>
                            setDialogState(() => cropId = v ?? 'millet'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    fieldPair(
                      TextField(
                        controller: areaCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration:
                            InputDecoration(labelText: tr('Superficie (ha)')),
                      ),
                      TextField(
                        controller: loanCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                            labelText: tr('Montant du prêt demandé (XAF)')),
                      ),
                    ),
                    if (err != null) ...[
                      const SizedBox(height: 10),
                      Text(err!,
                          style: const TextStyle(
                              color: AppColors.danger, fontSize: 13)),
                    ],
                    if (result != null) ...[
                      const Divider(height: 22),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _buildKpiPill(
                            tr('Rendement World Bank'),
                            '${result!['cereal_yield_mean_2020_2024_kg_ha'] ?? '—'} kg/ha',
                          ),
                          if (result!['estimated_production_kg'] != null)
                            _buildKpiPill(
                              tr('Production estimée'),
                              '${fmtInt(result!['estimated_production_kg'])} kg',
                            ),
                          if (cp != null && cp['credit_score'] != null)
                            _buildKpiPill(
                              tr('Risque marché'),
                              '${cp['credit_score']}/100 · ${cp['risk_grade'] ?? '—'}',
                            ),
                          if (result!['dry_years_count'] != null)
                            _buildKpiPill(
                              tr('Années sèches'),
                              '${result!['dry_years_count']} (${result!['dry_years_frequency'] ?? '—'})',
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr('Ratio CA brut / prêt par scénario (hors charges d’exploitation et intérêts)'),
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink),
                      ),
                      const SizedBox(height: 6),
                      ...scenarios.map((s) {
                        final rawRatio =
                            s['gross_revenue_to_loan_ratio'] ?? s['dscr'];
                        final ratioNum =
                            rawRatio is num ? rawRatio.toDouble() : null;
                        final Color badgeColor;
                        final String badgeLabel;
                        if (ratioNum == null) {
                          badgeColor = AppColors.muted;
                          badgeLabel = tr('N/D');
                        } else if (ratioNum < 1.2) {
                          badgeColor = AppColors.danger;
                          badgeLabel = tr('Fragile');
                        } else if (ratioNum < 2.0) {
                          badgeColor = const Color(0xFFB45309);
                          badgeLabel = tr('Modéré');
                        } else {
                          badgeColor = AppColors.green;
                          badgeLabel = tr('Couverture élevée');
                        }
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.line),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      scenarioTitle(s),
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.ink),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: badgeColor.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      ratioNum != null
                                          ? '${ratioNum.toStringAsFixed(2)}× · $badgeLabel'
                                          : badgeLabel,
                                      style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: badgeColor),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${tr('Prix')} : ${s['price_xaf_kg'] ?? '—'} XAF/kg  ·  ${tr('CA brut estimé')} : ${fmtInt(s['estimated_revenue_xaf'])} XAF',
                                style: const TextStyle(
                                    fontSize: 12, color: AppColors.muted),
                              ),
                            ],
                          ),
                        );
                      }),
                      if (schedule.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          tr('Échéancier saisonnier indicatif (capital)'),
                          style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.line),
                          ),
                          child: Column(
                            children: schedule
                                .map((row) => Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 3),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              row['period']?.toString() ?? '',
                                              style: const TextStyle(
                                                  fontSize: 12,
                                                  color: AppColors.ink),
                                            ),
                                          ),
                                          Text(
                                            '${row['share_pct'] ?? 0}% · ${fmtInt(row['installment_xaf'])} XAF',
                                            style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.blue),
                                          ),
                                        ],
                                      ),
                                    ))
                                .toList(),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.info_outline_rounded,
                                size: 16, color: Color(0xFFB45309)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr('Indicateur informatif basé sur le chiffre d’affaires brut estimé (hors charges OPEX et intérêts) et la volatilité des prix. Il ne constitue ni un DSCR bancaire certifié ni une décision de crédit.'),
                                style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF92400E),
                                    height: 1.35),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              if (result != null)
                TextButton.icon(
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: Text(tr('Copier le résumé')),
                  onPressed: () {
                    final scText = scenarios.map((s) {
                      final r = s['gross_revenue_to_loan_ratio'] ?? s['dscr'];
                      return '- ${scenarioTitle(s)} : ${s['price_xaf_kg'] ?? '—'} XAF/kg · ${tr('CA brut estimé')} ${fmtInt(s['estimated_revenue_xaf'])} XAF · ${tr('Ratio CA/Prêt')} ${r ?? '—'}×';
                    }).join('\n');
                    final summary =
                        '${tr('Passeport Crédit Agro (3 scénarios)')} — ${provCtrl.text.trim()} ($cropId, ${areaCtrl.text.trim()} ha, ${loanCtrl.text.trim()} XAF)\n'
                        '${tr('Rendement World Bank')} : ${result!['cereal_yield_mean_2020_2024_kg_ha'] ?? '—'} kg/ha\n'
                        '$scText';
                    Clipboard.setData(ClipboardData(text: summary));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content:
                              Text(tr('Résumé Credit Passport Agro copié.'))),
                    );
                  },
                ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('Fermer')),
              ),
              ElevatedButton(
                onPressed: loading
                    ? null
                    : () async {
                        final area = double.tryParse(
                            areaCtrl.text.trim().replaceAll(',', '.'));
                        final loan = double.tryParse(
                            loanCtrl.text.trim().replaceAll(',', '.'));
                        if (area == null ||
                            area <= 0 ||
                            loan == null ||
                            loan <= 0) {
                          setDialogState(() => err =
                              tr('Superficie et montant valides requis.'));
                          return;
                        }
                        setDialogState(() {
                          loading = true;
                          err = null;
                        });
                        try {
                          final res =
                              await widget.apiService.computeAgroCreditPassport(
                            province: provCtrl.text,
                            cropId: cropId,
                            areaHectares: area,
                            loanAmountXaf: loan,
                          );
                          if (!ctx.mounted) return;
                          setDialogState(() {
                            result = res;
                            loading = false;
                          });
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDialogState(() {
                            err = errText(e);
                            loading = false;
                          });
                        }
                      },
                child: Text(
                    loading ? tr('Calcul…') : tr('Simuler les 3 scénarios')),
              ),
            ],
          );
        },
      ),
    );
    try {
      await Navigator.of(context).push<void>(route);
      await route.completed;
    } finally {
      provCtrl.dispose();
      areaCtrl.dispose();
      loanCtrl.dispose();
    }
  }

  Widget _buildKpiPill(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          const SizedBox(height: 1),
          Text(value,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final forecasts = ((_overview?['validated_forecasts'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final arbitrage = ((_overview?['arbitrage'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final watchlists = ((_overview?['watchlists'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final body = _loading
        ? FDLoadingState(message: tr('Chargement de l’espace Marché PRO…'))
        : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: FDErrorState(message: _error!, onRetry: _load),
                  ),
                ),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 920),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      FDSoftNotice(
                        key: ValueKey('indicative-banner'),
                        message: tr(
                            'Prévisions et écarts indicatifs : ce ne sont pas des promesses de prix. Vérifiez sur le terrain avant de décider.'),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            tr('Prévisions de prix (4 cultures validées)'),
                            style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (widget.apiService.can('data_exports'))
                                FDSecondaryButton(
                                  label: _exportingCsv
                                      ? tr('Export…')
                                      : tr('Export CSV institutionnel'),
                                  icon: Icons.download_outlined,
                                  onPressed: _exportingCsv ? null : _exportCsv,
                                ),
                              if (widget.apiService.can('credit_passport'))
                                FDPrimaryButton(
                                  label: tr('Générer Credit Passport Agro'),
                                  icon: Icons.shield_outlined,
                                  onPressed: _openCreditPassportAgroDialog,
                                ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final w = constraints.maxWidth;
                          final cardW = w >= 760
                              ? (w - 36) / 4
                              : (w >= 340 ? (w - 12) / 2 : w);
                          return Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: forecasts.map((f) {
                              final mape = f['historical_mape_pct'];
                              return SizedBox(
                                width: cardW,
                                child: FDCard(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        f['label_fr']?.toString() ?? '',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.ink,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        tr('{v1} XAF/kg (prévision)', {
                                          'v1': f['predicted_xaf_kg'] ??
                                              tr('indisponible')
                                        }),
                                        style: const TextStyle(
                                          fontSize: AppText.display,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.blue,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        mape != null
                                            ? tr(
                                                'Écart moyen constaté par le passé : ± {v1} % (indicatif)',
                                                {
                                                    'v1': mape
                                                  })
                                            : tr(
                                                'Écart moyen passé : indisponible'),
                                        style: const TextStyle(
                                          fontSize: AppText.caption,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      ExpansionTile(
                        key: const PageStorageKey<String>(
                            'market-pro-arbitrage-simulator'),
                        initiallyExpanded: false,
                        expansionAnimationStyle: AnimationStyle.noAnimation,
                        tilePadding: EdgeInsets.zero,
                        title: Text(tr('Simuler un arbitrage')),
                        subtitle: Text(
                          tr('Comparez une route avec vos coûts de transport et votre tonnage.'),
                        ),
                        children: [
                          const SizedBox(height: 4),
                          Text(
                            tr('Ce calcul évalue une route précise avec le coût réel du transport et le tonnage saisis. L’écart brut affiché plus haut n’est pas un bénéfice net.'),
                            style: TextStyle(
                                fontSize: AppText.caption,
                                color: AppColors.muted),
                          ),
                          const SizedBox(height: 8),
                          FDCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    SizedBox(
                                      width: 180,
                                      child: DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        key: ValueKey(_arbCrop),
                                        initialValue: _arbCrop,
                                        decoration: InputDecoration(
                                            labelText: tr('Culture')),
                                        items: _cropLabels.entries
                                            .map((e) => DropdownMenuItem(
                                                value: e.key,
                                                child: Text(tr(e.value))))
                                            .toList(),
                                        onChanged: (v) => setState(
                                            () => _arbCrop = v ?? 'millet'),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 170,
                                      child: TextField(
                                        controller: _arbTransportCtrl,
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        decoration: InputDecoration(
                                            labelText:
                                                tr('Transport réel (XAF/kg)')),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 150,
                                      child: TextField(
                                        controller: _arbTonnageCtrl,
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        decoration: InputDecoration(
                                            labelText: tr('Tonnage prévu (t)')),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                FDPrimaryButton(
                                  label: _loadingArb
                                      ? tr('Calcul…')
                                      : tr('Calculer écart / marge'),
                                  icon: Icons.calculate_outlined,
                                  onPressed:
                                      _loadingArb ? null : _runArbitrageSim,
                                ),
                                if (_arbResult != null) ...[
                                  const SizedBox(height: 10),
                                  if ((_arbResult!['forecast_month']
                                              ?.toString() ??
                                          '')
                                      .isNotEmpty)
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: AppColors.blue
                                            .withValues(alpha: 0.06),
                                        borderRadius: BorderRadius.circular(10),
                                        border:
                                            Border.all(color: AppColors.line),
                                      ),
                                      child: Text(
                                        tr(
                                            'Période commune de comparaison : {v1}',
                                            {
                                              'v1':
                                                  _arbResult!['forecast_month']
                                            }),
                                        style: const TextStyle(
                                          fontSize: AppText.body,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.ink,
                                        ),
                                      ),
                                    ),
                                  if (((_arbResult!['status']?.toString() ??
                                              '') ==
                                          'insufficient_data') ||
                                      (((_arbResult!['routes'] as List?) ??
                                              const [])
                                          .isEmpty)) ...[
                                    const SizedBox(height: 8),
                                    FDCard(
                                      padding: const EdgeInsets.all(12),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Icon(Icons.info_outline_rounded,
                                              color: AppColors.muted, size: 19),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              _arbResult!['status_message']
                                                          ?.toString()
                                                          .isNotEmpty ==
                                                      true
                                                  ? _arbResult![
                                                          'status_message']
                                                      .toString()
                                                  : tr(
                                                      'Données insuffisantes pour établir une comparaison interprovinciale fiable sur une période commune. Aucune opportunité n’est affichée.'),
                                              style: const TextStyle(
                                                fontSize: AppText.body,
                                                color: AppColors.muted,
                                                height: 1.4,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  Text(
                                    tr(
                                        'Écart moyen du modèle sur le passé : ± {v1} % (MAPE)',
                                        {
                                          'v1': _arbResult![
                                                  'historical_mape_pct'] ??
                                              'N/D'
                                        }),
                                    style: const TextStyle(
                                        fontSize: AppText.body,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.muted),
                                  ),
                                  const SizedBox(height: 6),
                                  ...(((_arbResult!['routes'] as List?) ??
                                          const [])
                                      .take(3)
                                      .whereType<Map>()
                                      .map((r) => Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 4),
                                            child: Text(
                                              tr(
                                                  '• {v1} → {v2} : {v3} {v4} XAF/kg · Résultat total {v5} XAF · ROI {v6} · {v7}',
                                                  {
                                                    'v1': r['origin_province'],
                                                    'v2': r['dest_province'],
                                                    'v3': r['net_margin_xaf_kg'] ==
                                                            null
                                                        ? tr('écart brut')
                                                        : tr(
                                                            'marge après transport saisi'),
                                                    'v4':
                                                        r['net_margin_xaf_kg'] ??
                                                            r['spread_xaf_kg'],
                                                    'v5':
                                                        r['estimated_net_margin_xaf'] ??
                                                            tr('non calculé'),
                                                    'v6': r['roi_pct'] == null
                                                        ? tr('non calculé')
                                                        : '${r['roi_pct']} %',
                                                    'v7': r['commercial_signal'] ??
                                                        tr('signal non évalué')
                                                  }),
                                              style: const TextStyle(
                                                  fontSize: AppText.body,
                                                  color: AppColors.ink),
                                            ),
                                          ))),
                                  if (((_arbResult!['routes'] as List?) ??
                                          const [])
                                      .isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      tr('L’écart de prix est un indicateur brut. Il ne constitue pas un bénéfice garanti : stockage, pertes, manutention, taxes, financement et disponibilité réelle des marchandises doivent être vérifiés séparément.'),
                                      style: TextStyle(
                                        fontSize: AppText.caption,
                                        color: AppColors.muted,
                                        height: 1.4,
                                      ),
                                    ),
                                  ],
                                  if ((_arbResult!['recommendations'] as List?)
                                          ?.isNotEmpty ==
                                      true) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      ((_arbResult!['recommendations'] as List)
                                              .take(3))
                                          .join(' '),
                                      style: const TextStyle(
                                        fontSize: AppText.caption,
                                        color: AppColors.muted,
                                      ),
                                    ),
                                  ],
                                  if (widget.onAskAssistant != null &&
                                      (((_arbResult!['routes'] as List?) ??
                                              const [])
                                          .isNotEmpty)) ...[
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        FDSecondaryButton(
                                          label: 'Expliquer avec l’IA',
                                          icon: Icons.auto_awesome_outlined,
                                          onPressed: () =>
                                              _askAssistantAboutArbitrage(
                                            createBusinessPlan: false,
                                          ),
                                        ),
                                        FDSecondaryButton(
                                          label: 'Créer un business plan',
                                          icon: Icons.description_outlined,
                                          onPressed: () =>
                                              _askAssistantAboutArbitrage(
                                            createBusinessPlan: true,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      ExpansionTile(
                        key: const PageStorageKey<String>(
                            'market-pro-observed-spreads'),
                        initiallyExpanded: false,
                        expansionAnimationStyle: AnimationStyle.noAnimation,
                        tilePadding: EdgeInsets.zero,
                        title: Text(tr('Écarts inter-provinces : {v1}', {
                          'v1': arbitrage.length,
                        })),
                        subtitle: Text(
                          tr('Prix prévus comparés sur une période commune ; écarts bruts hors coûts logistiques.'),
                        ),
                        children: [
                          const SizedBox(height: 8),
                          if (arbitrage.isEmpty)
                            FDCard(
                              child: Text(
                                tr('Aucun écart inter-provinces significatif détecté.'),
                                style: TextStyle(color: AppColors.muted),
                              ),
                            )
                          else
                            ...arbitrage.map((a) => Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: FDCard(
                                    padding: const EdgeInsets.all(14),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '${a['label_fr']} : ${a['origin_province']} → ${a['dest_province']}',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  color: AppColors.ink,
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                tr(
                                                    'Prix prévus {v1} : {v2} → {v3} XAF/kg (indicatif)',
                                                    {
                                                      'v1':
                                                          a['forecast_month'] ??
                                                              '',
                                                      'v2': a[
                                                          'origin_predicted_xaf_kg'],
                                                      'v3': a[
                                                          'dest_predicted_xaf_kg']
                                                    }),
                                                style: const TextStyle(
                                                  fontSize: AppText.body,
                                                  color: AppColors.muted,
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                tr(
                                                    'Prévisions comparées sur {v1} · écart brut, hors coûts logistiques',
                                                    {
                                                      'v1': a['forecast_month'] ??
                                                          tr('période non précisée')
                                                    }),
                                                style: const TextStyle(
                                                  fontSize: AppText.caption,
                                                  color: AppColors.muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        FDBadge(
                                          label: tr('Écart brut +{v1} XAF/kg',
                                              {'v1': a['spread_xaf_kg']}),
                                          color: AppColors.blue,
                                          backgroundColor: AppColors.blueSoft,
                                        ),
                                      ],
                                    ),
                                  ),
                                )),
                        ],
                      ),
                      const SizedBox(height: 16),
                      ExpansionTile(
                        key: const PageStorageKey<String>(
                            'market-pro-forecast-alerts'),
                        initiallyExpanded: false,
                        expansionAnimationStyle: AnimationStyle.noAnimation,
                        tilePadding: EdgeInsets.zero,
                        title: Text(tr(
                          'Alertes sur prix prévu : {v1} · déclenchées : {v2}',
                          {
                            'v1': watchlists.length,
                            'v2': watchlists
                                .where((w) => w['triggered'] == true)
                                .length,
                          },
                        )),
                        subtitle: Text(
                          tr('Le seuil est comparé au prix prévu (ou au dernier prix observé si la prévision manque). Pour surveiller des seuils sur les prix historiques, utilisez Intelligence → Alertes personnalisées.'),
                        ),
                        children: [
                          const SizedBox(height: 8),
                          FDCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    SizedBox(
                                      width: 180,
                                      child: DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        key: ValueKey(_watchCrop),
                                        initialValue: _watchCrop,
                                        decoration: InputDecoration(
                                            labelText: tr('Culture')),
                                        items: _cropLabels.entries
                                            .map((e) => DropdownMenuItem(
                                                value: e.key,
                                                child: Text(tr(e.value))))
                                            .toList(),
                                        onChanged: (v) => setState(
                                            () => _watchCrop = v ?? 'millet'),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 170,
                                      child: DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        key: ValueKey(_watchDirection),
                                        initialValue: _watchDirection,
                                        decoration: InputDecoration(
                                            labelText: tr('Condition')),
                                        items: [
                                          DropdownMenuItem(
                                              value: 'above',
                                              child: Text(
                                                  tr('Supérieur ou égal'))),
                                          DropdownMenuItem(
                                              value: 'below',
                                              child: Text(
                                                  tr('Inférieur ou égal'))),
                                        ],
                                        onChanged: (v) => setState(() =>
                                            _watchDirection = v ?? 'above'),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 160,
                                      child: TextField(
                                        controller: _thresholdCtrl,
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        decoration: InputDecoration(
                                            labelText: tr('Seuil (XAF/kg)')),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 180,
                                      child: TextField(
                                        controller: _provinceCtrl,
                                        decoration: InputDecoration(
                                            labelText: tr('Province (opt.)')),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                FDPrimaryButton(
                                  label: _creatingWatch
                                      ? tr('Ajout…')
                                      : tr('Ajouter l’alerte'),
                                  icon: Icons.notifications_active_outlined,
                                  onPressed: _creatingWatch ? null : _addWatch,
                                ),
                                if (watchlists.isNotEmpty) ...[
                                  const Divider(height: 24),
                                  ...watchlists.map((w) {
                                    final trig = w['triggered'] == true;
                                    return ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      leading: Icon(
                                        trig
                                            ? Icons.notifications_active_rounded
                                            : Icons.notifications_none_rounded,
                                        color: trig
                                            ? AppColors.danger
                                            : AppColors.muted,
                                      ),
                                      title: Text(
                                        '${w['label_fr']} ${w['direction'] == 'above' ? '≥' : '≤'} ${w['threshold_xaf_kg']} XAF/kg'
                                        '${(w['province']?.toString().isNotEmpty ?? false) ? ' · ${w['province']}' : ''}',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600),
                                      ),
                                      subtitle: Text(
                                        tr('Prévu : {v1} XAF/kg · {v2}', {
                                          'v1': w['predicted_xaf_kg'] ?? '—',
                                          'v2': trig
                                              ? tr('ALERTE DÉCLENCHÉE')
                                              : 'Sous surveillance'
                                        }),
                                        style: TextStyle(
                                          fontSize: AppText.caption,
                                          color: trig
                                              ? AppColors.danger
                                              : AppColors.muted,
                                        ),
                                      ),
                                      trailing: IconButton(
                                        tooltip:
                                            tr('Supprimer cette surveillance'),
                                        icon: const Icon(
                                            Icons.delete_outline_rounded,
                                            color: AppColors.danger,
                                            size: 19),
                                        onPressed: () => _deleteWatch(
                                            w['watch_id'].toString()),
                                      ),
                                    );
                                  }),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (widget.apiService.can('agro_pro') &&
                          _radar != null &&
                          ((_radar!['hubs'] as List?) ?? const [])
                              .isNotEmpty) ...[
                        const SizedBox(height: 16),
                        ExpansionTile(
                          key: const PageStorageKey<String>(
                              'market-pro-campaign-radar'),
                          initiallyExpanded: false,
                          expansionAnimationStyle: AnimationStyle.noAnimation,
                          tilePadding: EdgeInsets.zero,
                          title: Text(tr('Radar national Agro-Marché')),
                          subtitle: Text(tr(
                            '{v1} pôles · {v2} alertes de double vulnérabilité',
                            {
                              'v1': (_radar!['summary'] is Map
                                      ? (_radar!['summary']
                                          as Map)['hubs_count']
                                      : null) ??
                                  ((_radar!['hubs'] as List?) ?? const [])
                                      .length,
                              'v2': (_radar!['summary'] is Map
                                      ? (_radar!['summary']
                                          as Map)['double_vulnerability_count']
                                      : null) ??
                                  0,
                            },
                          )),
                          children: [_buildCampaignRadarCard(_radar!)],
                        ),
                      ],
                      const SizedBox(height: 14),
                      FDCard(
                        padding: EdgeInsets.all(14),
                        child: Text(
                          tr('Sources & Licences : WFP (CC BY-IGO 3.0) · FEWS NET (Attribution Required) · NASA POWER Agro (Public Domain) · World Bank (CC BY 4.0)'),
                          style: TextStyle(
                            fontSize: AppText.caption,
                            color: AppColors.muted,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
    if (widget.embedded) {
      return Container(color: AppColors.canvas, child: body);
    }
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(
          tr('Marché PRO — Watchlists & Arbitrage'),
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: body,
    );
  }

  Widget _buildCampaignRadarCard(Map<String, dynamic> radar) {
    final summary = radar['summary'] is Map
        ? Map<String, dynamic>.from(radar['summary'] as Map)
        : const <String, dynamic>{};
    final hubs = ((radar['hubs'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                tr('Radar National Agro-Marché (Alerte Précoce & Campagne)'),
                style: TextStyle(
                  fontSize: AppText.heading,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              FDBadge(
                label: 'NASA POWER + DELTA-RIDGE ML',
                color: AppColors.greenDark,
                backgroundColor: AppColors.greenSoft,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FDBadge(
                label: tr('Pôles analysés : {v1}',
                    {'v1': summary['hubs_count'] ?? hubs.length}),
                color: AppColors.blue,
                backgroundColor: AppColors.blueSoft,
              ),
              FDBadge(
                label: tr('Double vulnérabilité : {v1}',
                    {'v1': summary['double_vulnerability_count'] ?? 0}),
                color:
                    ((summary['double_vulnerability_count'] as num?) ?? 0) > 0
                        ? AppColors.danger
                        : AppColors.greenDark,
                backgroundColor:
                    ((summary['double_vulnerability_count'] as num?) ?? 0) > 0
                        ? AppColors.dangerTint
                        : AppColors.greenSoft,
              ),
              if (summary['top_opportunity_hub'] != null)
                FDBadge(
                  label: tr('Top opportunité : {v1} ({v2})', {
                    'v1': summary['top_opportunity_hub'],
                    'v2': summary['top_opportunity_crop'] ?? ''
                  }),
                  color: AppColors.greenDark,
                  backgroundColor: AppColors.greenSoft,
                ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 760) {
                return Column(
                  children: hubs
                      .map((hub) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _buildCampaignRadarHubCard(hub),
                          ))
                      .toList(),
                );
              }
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: AppColors.borderStrong),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: DataTable(
                    headingRowColor:
                        WidgetStateProperty.all(AppColors.infoSoft),
                    columnSpacing: 16,
                    horizontalMargin: 12,
                    columns: [
                      DataColumn(label: Text(tr('Pôle / Province'))),
                      DataColumn(label: Text(tr('Anomalie Eau'))),
                      DataColumn(label: Text(tr('Années sèches'))),
                      DataColumn(label: Text(tr('Meilleure Culture'))),
                      DataColumn(label: Text(tr('CA / ha (mois suivant)'))),
                      DataColumn(label: Text(tr('Risque Crédit'))),
                      DataColumn(label: Text(tr('Alerte'))),
                    ],
                    rows: hubs.map((h) {
                      final best = h['best_crop'] is Map
                          ? h['best_crop'] as Map
                          : const {};
                      final anom = h['root_anomaly_pct'];
                      final dbl = h['double_vulnerability'] == true;
                      final risk = h['credit_risk_level']?.toString() ?? '—';
                      return DataRow(cells: [
                        DataCell(Text(
                            '${h['region']} (${h['province'] ?? '—'})',
                            style:
                                const TextStyle(fontWeight: FontWeight.w600))),
                        DataCell(Text(anom != null ? '$anom %' : '—')),
                        DataCell(Text(
                            '${h['critical_july_aug_years'] ?? 0} (${h['dry_year_freq_pct'] ?? 0}%)')),
                        DataCell(Text('${best['label_fr'] ?? '—'}')),
                        DataCell(Text(best['ca_per_ha_xaf'] != null
                            ? '${best['ca_per_ha_xaf']} F'
                            : '—')),
                        DataCell(Text(risk,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: risk == tr('Élevé')
                                  ? AppColors.danger
                                  : (risk == tr('Modéré')
                                      ? AppColors.warning
                                      : AppColors.greenDark),
                            ))),
                        DataCell(dbl
                            ? FDBadge(
                                label: tr('DOUBLE VULNÉRABILITÉ'),
                                color: AppColors.danger,
                                backgroundColor: AppColors.dangerTint,
                              )
                            : const Text('Normal',
                                style: TextStyle(color: AppColors.muted))),
                      ]);
                    }).toList(),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCampaignRadarHubCard(Map<String, dynamic> hub) {
    final best = hub['best_crop'] is Map
        ? Map<String, dynamic>.from(hub['best_crop'] as Map)
        : const <String, dynamic>{};
    final anomaly = hub['root_anomaly_pct'];
    final dryYears = hub['critical_july_aug_years'] ?? 0;
    final dryFrequency = hub['dry_year_freq_pct'] ?? 0;
    final revenue = best['ca_per_ha_xaf'];
    final risk = hub['credit_risk_level']?.toString() ?? '—';
    final doubleVulnerability = hub['double_vulnerability'] == true;
    final riskColor = risk == tr('Élevé')
        ? AppColors.danger
        : (risk == tr('Modéré') ? AppColors.warning : AppColors.greenDark);

    Widget metric(String label, String value) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: const TextStyle(
                    fontSize: AppText.caption,
                    color: AppColors.muted,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 2),
            Text(value,
                style: const TextStyle(
                    fontSize: AppText.body,
                    color: AppColors.ink,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      );
    }

    return FDCard(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${hub['region'] ?? tr('Pôle non renseigné')}',
            style: const TextStyle(
                fontSize: AppText.bodyLarge,
                fontWeight: FontWeight.w700,
                color: AppColors.ink),
          ),
          Text(
            tr('Province : {v1}', {'v1': hub['province'] ?? '—'}),
            style: const TextStyle(
                fontSize: AppText.caption, color: AppColors.muted),
          ),
          const Divider(height: 18),
          Wrap(
            spacing: 18,
            runSpacing: 4,
            children: [
              SizedBox(
                width: 125,
                child: metric(
                    tr('Anomalie Eau'), anomaly != null ? '$anomaly %' : '—'),
              ),
              SizedBox(
                width: 125,
                child:
                    metric(tr('Années sèches'), '$dryYears ($dryFrequency %)'),
              ),
              SizedBox(
                width: 125,
                child: metric(
                    tr('Meilleure Culture'), '${best['label_fr'] ?? '—'}'),
              ),
              SizedBox(
                width: 125,
                child: metric(tr('CA / ha (mois suivant)'),
                    revenue != null ? '$revenue F' : '—'),
              ),
            ],
          ),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(tr('Risque Crédit : {v1}', {'v1': risk}),
                  style: TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w700,
                      color: riskColor)),
              if (doubleVulnerability)
                FDBadge(
                  label: tr('DOUBLE VULNÉRABILITÉ'),
                  color: AppColors.danger,
                  backgroundColor: AppColors.dangerTint,
                )
              else
                Text(tr('Alerte : Normal'),
                    style: TextStyle(
                        fontSize: AppText.caption, color: AppColors.muted)),
            ],
          ),
        ],
      ),
    );
  }
}
