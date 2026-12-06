import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_locale.dart';
import '../core/utils/pdf_download.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../widgets/decision_summary.dart';
import '../services/api_service.dart';
import '../core/utils/error_text.dart';

class FarmOperatingAccountScreen extends StatefulWidget {
  final ApiService apiService;
  final void Function(String prompt)? onSelectPrompt;
  final void Function(String prompt, Map<String, dynamic> studyContext)?
      onSelectPromptWithContext;
  final String? initialProvince;
  final String? initialCropId;
  final double? initialAreaHectares;
  final double? initialDiscountPct;

  const FarmOperatingAccountScreen({
    super.key,
    required this.apiService,
    this.onSelectPrompt,
    this.onSelectPromptWithContext,
    this.initialProvince,
    this.initialCropId,
    this.initialAreaHectares,
    this.initialDiscountPct,
  });

  @override
  State<FarmOperatingAccountScreen> createState() =>
      _FarmOperatingAccountScreenState();
}

class _FarmOperatingAccountScreenState
    extends State<FarmOperatingAccountScreen> {
  // Provinces réellement présentes dans l'historique des prix du Tchad.
  static const _provinces = <String>[
    'Barh el Gazel',
    'Batha',
    'Borkou',
    'Chari-Baguirmi',
    'Ennedi Est',
    'Ennedi Ouest',
    'Guera',
    'Hadjer-Lamis',
    'Kanem',
    'Lac',
    'Logone Occidental',
    'Logone Oriental',
    'Mandoul',
    'Mayo-Kebbi Est',
    'Mayo-Kebbi Ouest',
    'Moyen-Chari',
    "N'Djamena",
    'Ouaddai',
    'Salamat',
    'Sila',
    'Tandjile',
    'Tibesti',
    'Wadi Fira',
  ];

  static List<({String id, String label})> get _crops =>
      <({String id, String label})>[
        (id: '', label: tr('Choisir une culture')),
        (id: 'millet', label: tr('Mil')),
        (id: 'sorghum', label: tr('Sorgho')),
        (id: 'maize', label: tr('Maïs')),
        (id: 'groundnut_raw', label: tr('Arachide')),
        (id: 'cowpeas', label: tr('Niébé')),
        (id: 'sesame', label: tr('Sésame')),
        (id: 'rice_local', label: tr('Riz local')),
      ];

  late String _province;
  late String _cropId;
  late final TextEditingController _areaCtrl;
  final _yieldCtrl = TextEditingController();
  late final TextEditingController _discCtrl;

  // OPEX / ha (FCFA)
  final _seedCtrl = TextEditingController();
  final _fertCtrl = TextEditingController();
  final _laborCtrl = TextEditingController();
  final _prepCtrl = TextEditingController();
  final _harvestCtrl = TextEditingController();
  final _otherCtrl = TextEditingController();

  // CAPEX & Financement
  final _capexCtrl = TextEditingController();
  final _loanCtrl = TextEditingController();
  final _rateCtrl = TextEditingController();

  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _result;
  @override
  void initState() {
    super.initState();
    _province = _provinces.contains(widget.initialProvince)
        ? widget.initialProvince!
        : '';
    _cropId = _crops.any((c) => c.id == widget.initialCropId && c.id.isNotEmpty)
        ? widget.initialCropId!
        : '';
    _areaCtrl = TextEditingController(
      text: (widget.initialAreaHectares != null &&
              widget.initialAreaHectares! > 0)
          ? widget.initialAreaHectares!.toString()
          : '',
    );
    _discCtrl = TextEditingController(
      text: widget.initialDiscountPct != null
          ? widget.initialDiscountPct!.toStringAsFixed(0)
          : '',
    );
  }

  @override
  void dispose() {
    _areaCtrl.dispose();
    _yieldCtrl.dispose();
    _discCtrl.dispose();
    _seedCtrl.dispose();
    _fertCtrl.dispose();
    _laborCtrl.dispose();
    _prepCtrl.dispose();
    _harvestCtrl.dispose();
    _otherCtrl.dispose();
    _capexCtrl.dispose();
    _loanCtrl.dispose();
    _rateCtrl.dispose();
    super.dispose();
  }

  double _num(TextEditingController c, [double fallback = 0]) =>
      double.tryParse(c.text.trim().replaceAll(',', '.')) ?? fallback;

  String? _validateNumericField(
    TextEditingController controller,
    String label, {
    bool required = true,
    double min = 0,
    double max = 1000000000000,
    bool exclusiveMin = false,
  }) {
    final raw = controller.text.trim();
    if (raw.isEmpty) {
      return required
          ? tr('Renseignez le champ « {v1} ».', {'v1': label})
          : null;
    }
    final value = double.tryParse(raw.replaceAll(',', '.'));
    if (value == null || !value.isFinite) {
      return tr('La valeur du champ « {v1} » doit être un nombre fini.',
          {'v1': label});
    }
    if (exclusiveMin ? value <= min : value < min) {
      return tr('La valeur du champ « {v1} » est trop faible.', {'v1': label});
    }
    if (value > max) {
      return tr('La valeur du champ « {v1} » dépasse la limite autorisée.',
          {'v1': label});
    }
    return null;
  }

  bool _dossierBusy = false;

  Future<void> _downloadDossier() async {
    setState(() => _dossierBusy = true);
    try {
      final bytes = await widget.apiService.downloadDecisionDossierPdf('farm');
      triggerPdfDownload(bytes, 'freedata_decision_dossier_farm.pdf');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errText(e))));
    } finally {
      if (mounted) setState(() => _dossierBusy = false);
    }
  }

  Future<void> _compute() async {
    if (_province.isEmpty) {
      setState(() {
        _error = tr('Sélectionnez la province de votre exploitation.');
        _result = null;
      });
      return;
    }
    if (_cropId.isEmpty) {
      setState(() {
        _error = tr('Sélectionnez la culture de votre exploitation.');
        _result = null;
      });
      return;
    }

    final validationErrors = <String?>[
      _validateNumericField(_areaCtrl, tr('Superficie (ha)'),
          min: 0, max: 100000, exclusiveMin: true),
      _validateNumericField(_yieldCtrl, tr('Rendement cible (kg/ha)'),
          required: false, min: 0, max: 100000, exclusiveMin: true),
      _validateNumericField(_discCtrl, tr('Décote bord-champ (%)'),
          min: 0, max: 100),
      _validateNumericField(_seedCtrl, tr('Semences / ha (FCFA)')),
      _validateNumericField(_fertCtrl, tr('Engrais & phyto / ha (FCFA)')),
      _validateNumericField(_laborCtrl, tr('Main-d’œuvre / ha (FCFA)')),
      _validateNumericField(_prepCtrl, tr('Labour & irrigation / ha (FCFA)')),
      _validateNumericField(_harvestCtrl, tr('Récolte & sacs / ha (FCFA)')),
      _validateNumericField(_otherCtrl, tr('Autres charges / ha (FCFA)')),
      _validateNumericField(_capexCtrl, tr('CAPEX initial total (FCFA)')),
      _validateNumericField(_loanCtrl, tr('Montant prêt demandé (FCFA)')),
      _validateNumericField(
        _rateCtrl,
        tr('Taux intérêt (%)'),
        required: _num(_loanCtrl) > 0,
        max: 100,
      ),
    ];
    String? validationError;
    for (final error in validationErrors) {
      if (error != null) {
        validationError = error;
        break;
      }
    }
    if (validationError != null) {
      setState(() {
        _error = validationError;
        _result = null;
      });
      return;
    }

    final area = _num(_areaCtrl);
    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });
    try {
      final yRaw = _yieldCtrl.text.trim().isEmpty
          ? null
          : double.parse(_yieldCtrl.text.trim().replaceAll(',', '.'));
      final res = await widget.apiService.computeFarmOperatingAccount(
        province: _province,
        cropId: _cropId,
        areaHectares: area,
        targetYieldKgHa: (yRaw != null && yRaw > 0) ? yRaw : null,
        farmgateDiscountPct: _num(_discCtrl),
        seedCostPerHaXaf: _num(_seedCtrl),
        fertilizerCostPerHaXaf: _num(_fertCtrl),
        laborCostPerHaXaf: _num(_laborCtrl),
        landPrepIrrigationPerHaXaf: _num(_prepCtrl),
        harvestPostharvestPerHaXaf: _num(_harvestCtrl),
        otherOpexPerHaXaf: _num(_otherCtrl),
        capexTotalXaf: _num(_capexCtrl),
        loanAmountXaf: _num(_loanCtrl),
        interestRatePct: _num(_rateCtrl),
      );
      if (!mounted) return;
      setState(() {
        _result = res;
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

  void _askAssistantAboutFarmAccount({required bool createBusinessPlan}) {
    final result = _result;
    if (result == null ||
        (widget.onSelectPrompt == null &&
            widget.onSelectPromptWithContext == null)) {
      return;
    }

    final scenarios = (result['scenarios'] as List? ?? const [])
        .whereType<Map>()
        .map((scenario) {
      final label = scenario['label'] ?? tr('Scénario');
      final price = scenario['farmgate_price_xaf_kg'] ?? 'N/D';
      final revenue = scenario['gross_revenue_xaf'] ?? 'N/D';
      final ebitda = scenario['ebitda_margin_xaf'] ?? 'N/D';
      final net = scenario['net_profit_after_capex_xaf'] ?? 'N/D';
      final roi = scenario['roi_on_opex_pct'] ?? 'N/D';
      final dscr = scenario['dscr'] ?? 'N/D';
      final priceScope = scenario['data_scope'] ?? tr('non renseigné');
      final sourceProvinces =
          (scenario['source_provinces'] as List? ?? const []).join(', ');
      return tr(
          '- {v1} : prix bord-champ {v2} XAF/kg ; périmètre prix {v3} ({v4}) ; CA {v5} XAF ; marge EBITDA {v6} XAF ; résultat net {v7} XAF ; ROI OPEX {v8} % ; DSCR {v9}.',
          {
            'v1': label,
            'v2': price,
            'v3': priceScope,
            'v4': sourceProvinces,
            'v5': revenue,
            'v6': ebitda,
            'v7': net,
            'v8': roi,
            'v9': dscr
          });
    }).join('\n');

    final interestRateContext = _rateCtrl.text.trim().isEmpty
        ? tr('non applicable')
        : '${_num(_rateCtrl)} %';

    final commonContext = <String>[
      tr('Province : {v1}.', {'v1': result['province'] ?? _province}),
      tr('Culture : {v1}.', {'v1': result['label_fr'] ?? _cropId}),
      tr('Superficie : {v1} ha.',
          {'v1': result['area_hectares'] ?? _areaCtrl.text.trim()}),
      tr('Rendement : {v1} kg/ha ; source : {v2}.', {
        'v1': result['yield_kg_ha'] ?? 'N/D',
        'v2': result['yield_source'] ?? tr('non précisée')
      }),
      tr('Production estimée : {v1} kg.',
          {'v1': result['production_kg'] ?? 'N/D'}),
      tr('OPEX total : {v1} XAF.', {'v1': result['opex_total_xaf'] ?? 'N/D'}),
      tr('CAPEX initial saisi : {v1} XAF.',
          {'v1': result['capex_total_xaf'] ?? 'N/D'}),
      tr('Investissement total : {v1} XAF.',
          {'v1': result['total_investment_xaf'] ?? 'N/D'}),
      tr('Périmètre historique des prix : {v1} ; provinces sources : {v2}.', {
        'v1': result['history_data_scope'] ?? tr('non renseigné'),
        'v2':
            (result['history_source_provinces'] as List? ?? const []).join(', ')
      }),
      tr('Périmètre de la prévision ML : {v1} ; provinces sources : {v2}.', {
        'v1': result['forecast_data_scope'] ?? tr('non renseigné'),
        'v2': (result['forecast_source_provinces'] as List? ?? const [])
            .join(', ')
      }),
      tr('Prêt demandé (accord non vérifié) : {v1} XAF ; taux saisi : {v2}. ',
          {'v1': _num(_loanCtrl), 'v2': interestRateContext}),
      tr('Seuil de rentabilité OPEX : {v1} XAF/kg.',
          {'v1': result['breakeven_price_opex_xaf_kg'] ?? 'N/D'}),
      tr('Rendement au point mort : {v1} kg/ha.',
          {'v1': result['breakeven_yield_kg_ha'] ?? 'N/D'}),
      tr('Scénarios calculés :'),
      scenarios.isEmpty ? tr('Aucun scénario détaillé disponible.') : scenarios,
      tr('Notes de transparence : {v1}', {
        'v1':
            (result['investor_readiness_notes'] as List? ?? const []).join('; ')
      }),
    ].join('\n');

    final prompt = createBusinessPlan
        ? <String>[
            tr('Prépare un business plan agricole et un dossier de financement pour cette exploitation.'),
            commonContext,
            tr('Le CAPEX saisi et le montant de prêt demandé ne prouvent ni le capital propre réellement disponible ni l’accord du prêteur. Avant toute projection financière ou conclusion de financement, demande de confirmer le capital initial et les fonds propres réellement mobilisables, le statut du prêt (accordé ou simplement demandé), sa durée, sa fréquence et son échéancier de remboursement, ainsi que les devis CAPEX. Ne présente jamais un prêt demandé comme un financement acquis.'),
            tr('Le DSCR ne doit pas être calculé ni présenté comme un ratio bancaire tant que la durée et l’échéancier du prêt ne sont pas confirmés.'),
            if ((result['opex_total_xaf'] as num? ?? 0) <= 0)
              tr('Aucune charge OPEX n’a été renseignée : bloque toute conclusion de rentabilité opérationnelle et demande les coûts réels avant de finaliser le business plan.'),
            tr('Utilise les résultats du compte d’exploitation comme données de départ, pas comme preuves indépendantes. Distingue les coûts déclarés, les données de marché observées, les prévisions et les hypothèses.'),
            tr('Ne fabrique aucun prix, rendement, coût, taux, calendrier ou source. Signale les informations manquantes et les risques agronomiques, commerciaux et financiers.'),
          ].join('\n')
        : <String>[
            tr('Explique le compte d’exploitation agricole et la rentabilité de cette parcelle.'),
            commonContext,
            tr('Explique la différence entre chiffre d’affaires, OPEX, marge EBITDA, résultat net après CAPEX, ROI et seuil de rentabilité. Précise que le DSCR n’est pas calculé faute d’échéancier de remboursement.'),
            tr('Analyse les écarts entre scénarios, les postes de coûts qui pèsent le plus et la sensibilité au prix bord-champ et au rendement.'),
            tr('Ne modifie pas les chiffres du simulateur. Sépare clairement les valeurs saisies, les références de marché, les prévisions et les limites de calcul.'),
          ].join('\n');

    final context = <String, dynamic>{
      'context_version': 1,
      'project_profile': 'agricultural_production',
      'product_activity': {
        'commodity': _cropId,
        'commodity_label_fr': result['label_fr'] ?? _cropId,
        'activity_type': 'farm_production',
        'area_hectares': result['area_hectares'] ?? _num(_areaCtrl),
        'yield_kg_ha': result['yield_kg_ha'],
        'yield_source': result['yield_source'],
        'production_kg': result['production_kg'],
      },
      'geography': {
        'origin_province': result['province'] ?? _province,
        'provinces_mentioned': [result['province'] ?? _province],
      },
      'budget_and_assumptions': {
        // CAPEX et prêt demandé ne sont pas des fonds propres confirmés.
        'capital_xaf': null,
        'own_equity_xaf': null,
        'opex_total_xaf': result['opex_total_xaf'],
        'capex_total_xaf': result['capex_total_xaf'],
        'total_investment_xaf': result['total_investment_xaf'],
        'loan_amount_requested_xaf': _num(_loanCtrl),
        'loan_status': 'requested_unverified',
        'interest_rate_pct': _num(_rateCtrl),
        'loan_term_months': null,
        'repayment_frequency': null,
        'repayment_schedule_confirmed': false,
        'monthly_fixed_costs_xaf': null,
        'breakeven_price_opex_xaf_kg': result['breakeven_price_opex_xaf_kg'],
        'breakeven_yield_kg_ha': result['breakeven_yield_kg_ha'],
        'shortcut_mode': createBusinessPlan ? 'business_plan' : 'explanation',
        'farm_account_scenarios': result['scenarios'] ?? const [],
        'opex_breakdown': result['opex_breakdown'] ?? const [],
        'investor_readiness_notes':
            result['investor_readiness_notes'] ?? const [],
        'history_data_scope': result['history_data_scope'],
        'history_source_provinces':
            result['history_source_provinces'] ?? const [],
        'forecast_data_scope': result['forecast_data_scope'],
        'forecast_source_provinces':
            result['forecast_source_provinces'] ?? const [],
      },
      'objectives': [
        createBusinessPlan
            ? tr(
                'Préparer un business plan de production agricole et un dossier de financement')
            : tr(
                'Expliquer le compte d’exploitation et la rentabilité de la parcelle'),
      ],
      'user_instructions': [
        tr('Ne jamais assimiler le CAPEX saisi ou le prêt demandé aux fonds propres disponibles.'),
        tr('Ne jamais présenter un prêt demandé comme accordé.'),
        tr('Ne pas calculer ni afficher de DSCR sans échéancier de remboursement confirmé.'),
        tr('Ne pas modifier les chiffres du simulateur.'),
        tr('Distinguer les valeurs saisies, les observations de marché, les prévisions ML et les hypothèses.'),
      ],
      'missing_information': [
        'capital_xaf',
        'own_equity_xaf',
        'loan_approval_status',
        'loan_term_months',
        'repayment_frequency',
        'repayment_schedule',
        'capex_quotes',
        if ((result['opex_total_xaf'] as num? ?? 0) <= 0) 'verified_opex_costs',
      ],
      'sources_and_evidence_preferences': [
        tr('Respecter les périmètres historiques et prévisionnels affichés pour la province.'),
        tr('Ne pas substituer une référence régionale à une donnée locale sans le signaler.'),
      ],
      'report_format': 'chat',
      'report_language': 'fr',
    };
    if (widget.onSelectPromptWithContext != null) {
      widget.onSelectPromptWithContext!(prompt, context);
    } else {
      widget.onSelectPrompt!(prompt);
    }
  }

  String _fmtXaf(dynamic val) {
    if (val is num) {
      final s = val.round().toString();
      final buf = StringBuffer();
      for (var i = 0; i < s.length; i++) {
        if (i > 0 && (s.length - i) % 3 == 0 && s[i - 1] != '-') {
          buf.write(' ');
        }
        buf.write(s[i]);
      }
      return tr('{v1} FCFA', {'v1': buf});
    }
    return '—';
  }

  Widget _numField(TextEditingController ctrl, String label, {double w = 175}) {
    return SizedBox(
      width: w,
      child: TextField(
        controller: ctrl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, isDense: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final res = _result;
    final breakdown = (res?['opex_breakdown'] as List?) ?? const [];
    final scenarios = (res?['scenarios'] as List?) ?? const [];
    final notes = (res?['investor_readiness_notes'] as List?) ?? const [];
    final opexTotal = (res?['opex_total_xaf'] as num?)?.toDouble() ?? 0.0;
    final historyScope =
        res?['history_data_scope']?.toString() ?? 'unavailable';
    final forecastScope =
        res?['forecast_data_scope']?.toString() ?? 'unavailable';
    final historySources =
        (res?['history_source_provinces'] as List? ?? const []);
    final forecastSources =
        (res?['forecast_source_provinces'] as List? ?? const []);
    final historyObservations = res?['history_observations'] ?? 0;
    final forecastObservations = res?['forecast_observations'] ?? 0;

    String scopeLabel(String scope, List sources, dynamic observations) {
      final count = tr(' · {v1} observation(s)', {'v1': observations});
      if (scope == 'province')
        return tr('Province sélectionnée{v1}', {'v1': count});
      if (scope == 'commodity_fallback') {
        final names = sources.map((value) => value.toString()).toList();
        final visibleNames = names.take(5).join(', ');
        final remaining = names.length - 5;
        final suffix =
            remaining > 0 ? tr(' et {v1} autre(s)', {'v1': remaining}) : '';
        return names.isEmpty
            ? tr('Repli multi-provinces{v1}', {'v1': count})
            : tr('Repli multi-provinces : {v1}{v2}{v3}',
                {'v1': visibleNames, 'v2': suffix, 'v3': count});
      }
      if (scope == 'unknown_scope') {
        return tr('Périmètre géographique non identifié{v1}', {'v1': count});
      }
      return tr('Données indisponibles');
    }

    final hasUnverifiedPriceScope =
        historyScope != 'province' || forecastScope != 'province';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FDSoftNotice(
                key: ValueKey('indicative-banner'),
                message: tr(
                    'Estimation indicative, pas une promesse de résultat ni un conseil financier. Le rendement réel dépend de votre parcelle et de la saison.'),
              ),
              const SizedBox(height: 12),
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Compte d’Exploitation Agricole (OPEX / CAPEX & Rentabilité Nette)'),
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('Estimez la rentabilité de votre parcelle avant d’engager vos dépenses. Renseignez vos coûts réels ; les références de marché et les rendements indicatifs sont signalés séparément.'),
                      style: TextStyle(
                          fontSize: AppText.body, color: AppColors.muted),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.blueSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        tr('Aucun coût n’est prérempli. Renseignez chaque poste avec vos dépenses réelles par hectare ; saisissez 0 uniquement si la dépense est réellement nulle. Le calcul est bloqué tant que les postes obligatoires sont vides.'),
                        style: TextStyle(
                            fontSize: AppText.body, color: AppColors.body),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      tr('1. Paramètres de la parcelle & rendement'),
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w700,
                        color: AppColors.blue,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: 195,
                          child: DropdownButtonFormField<String>(
                            key: const ValueKey('farm-province-dropdown'),
                            isExpanded: true,
                            initialValue: _province,
                            decoration: InputDecoration(
                              labelText: tr('Province'),
                              isDense: true,
                            ),
                            items: [
                              DropdownMenuItem(
                                value: '',
                                child: Text(tr('Choisir une province')),
                              ),
                              ..._provinces.map((p) => DropdownMenuItem(
                                    value: p,
                                    child: Text(p,
                                        overflow: TextOverflow.ellipsis),
                                  )),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _province = v);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 165,
                          child: DropdownButtonFormField<String>(
                            key: const ValueKey('farm-crop-dropdown'),
                            isExpanded: true,
                            initialValue: _cropId,
                            decoration: InputDecoration(
                              labelText: tr('Culture'),
                              isDense: true,
                            ),
                            items: _crops
                                .map((c) => DropdownMenuItem(
                                      value: c.id,
                                      child: Text(c.label,
                                          overflow: TextOverflow.ellipsis),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setState(() => _cropId = v);
                            },
                          ),
                        ),
                        _numField(_areaCtrl, tr('Superficie (ha)'), w: 135),
                        _numField(
                            _yieldCtrl, tr('Rendement cible (kg/ha, opt.)'),
                            w: 210),
                        _numField(_discCtrl, tr('Décote bord-champ (%)'),
                            w: 165),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      tr('2. Charges d’exploitation (OPEX), FCFA / hectare'),
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w700,
                        color: AppColors.blue,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('Renseignez vos montants réels par hectare. Un champ vide bloque le calcul ; saisissez 0 uniquement si ce poste ne vous coûte réellement rien.'),
                      style: TextStyle(
                          fontSize: AppText.caption, color: AppColors.muted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _numField(_seedCtrl, tr('Semences / ha (FCFA)')),
                        _numField(_fertCtrl, tr('Engrais & phyto / ha (FCFA)')),
                        _numField(_laborCtrl, tr('Main-d’œuvre / ha (FCFA)')),
                        _numField(
                            _prepCtrl, tr('Labour & irrigation / ha (FCFA)')),
                        _numField(
                            _harvestCtrl, tr('Récolte & sacs / ha (FCFA)')),
                        _numField(_otherCtrl, tr('Autres charges / ha (FCFA)')),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      tr('3. Investissement et financement (si applicable)'),
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w700,
                        color: AppColors.blue,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('Indiquez 0 si vous ne prévoyez ni investissement initial ni emprunt. Le taux devient obligatoire uniquement si un prêt est demandé.'),
                      style: TextStyle(
                          fontSize: AppText.caption, color: AppColors.muted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _numField(
                            _capexCtrl, tr('CAPEX initial (FCFA, 0 si aucun)'),
                            w: 210),
                        _numField(
                            _loanCtrl, tr('Prêt demandé (FCFA, 0 si aucun)'),
                            w: 210),
                        _numField(_rateCtrl, tr('Taux du prêt (%)'), w: 140),
                      ],
                    ),
                    const SizedBox(height: 14),
                    FDPrimaryButton(
                      label: _loading
                          ? tr('Calcul en cours…')
                          : tr('Calculer le Compte d’Exploitation'),
                      icon: Icons.assessment_outlined,
                      onPressed: _loading ? null : _compute,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _error!,
                        style: const TextStyle(
                          color: AppColors.danger,
                          fontSize: AppText.body,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (res != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.blueSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    tr('Estimation indicative : ni offre, ni décision de crédit, ni promesse de financement.'),
                    style: const TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w600,
                      color: AppColors.body,
                    ),
                  ),
                ),
                if (hasUnverifiedPriceScope) ...[
                  const SizedBox(height: 10),
                  Container(
                    key: const ValueKey('farm-price-provenance-notice'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.10),
                      border: Border.all(
                        color: AppColors.warning.withValues(alpha: 0.35),
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Attention : les références de prix ne sont pas toutes locales ou disponibles.'),
                          style: TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w700,
                            color: AppColors.warningDark,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          tr('Historique : {v1}.', {
                            'v1': scopeLabel(historyScope, historySources,
                                historyObservations)
                          }),
                          style: const TextStyle(
                            fontSize: AppText.caption,
                            color: AppColors.body,
                          ),
                        ),
                        Text(
                          tr('Prévision ML : {v1}.', {
                            'v1': scopeLabel(forecastScope, forecastSources,
                                forecastObservations)
                          }),
                          style: const TextStyle(
                            fontSize: AppText.caption,
                            color: AppColors.body,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tr('Un repli multi-provinces ne constitue pas un prix local pour la parcelle. Vérifiez les prix auprès du marché avant toute décision.'),
                          style: TextStyle(
                            fontSize: AppText.caption,
                            color: AppColors.body,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (farmDecision(res) case final d?) ...[
                  const SizedBox(height: 10),
                  DecisionSummaryCard(summary: d),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      key: const ValueKey('decision-dossier-pdf'),
                      onPressed: _dossierBusy ? null : _downloadDossier,
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: Text(_dossierBusy
                          ? tr('Génération…')
                          : tr('Télécharger le dossier de décision (PDF)')),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr(
                            'Compte de Résultat Prévisionnel — {v1} · {v2} ({v3} ha)',
                            {
                              'v1': res['label_fr'],
                              'v2': res['province'],
                              'v3': res['area_hectares']
                            }),
                        style: const TextStyle(
                          fontSize: AppText.heading,
                          fontWeight: FontWeight.w800,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tr('Production : {v1} kg ({v2} kg/ha · {v3})', {
                          'v1': res['production_kg'],
                          'v2': res['yield_kg_ha'],
                          'v3': res['yield_source']
                        }),
                        style: const TextStyle(
                            fontSize: AppText.body, color: AppColors.muted),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          _kpiChip(tr('Charges d’exploitation (OPEX)'),
                              _fmtXaf(res['opex_total_xaf'])),
                          _kpiChip(tr('CAPEX Initial'),
                              _fmtXaf(res['capex_total_xaf'])),
                          _kpiChip(tr('Invest. Total'),
                              _fmtXaf(res['total_investment_xaf'])),
                          _kpiChip(tr('Seuil de rentabilité (prix min.)'),
                              '${res['breakeven_price_opex_xaf_kg'] ?? '—'} F/kg'),
                          _kpiChip(tr('Rendement Point Mort'),
                              '${res['breakeven_yield_kg_ha'] ?? '—'} kg/ha'),
                        ],
                      ),
                      if (breakdown.isNotEmpty && opexTotal > 0) ...[
                        const SizedBox(height: 14),
                        Text(
                          tr('Répartition des charges d’exploitation'),
                          style: TextStyle(
                            fontSize: AppText.bodyLarge,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final b in breakdown.whereType<Map>()) ...[
                          Builder(builder: (_) {
                            final tot =
                                (b['total_xaf'] as num?)?.toDouble() ?? 0;
                            final pct = (tot / opexTotal).clamp(0.0, 1.0);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        b['category']?.toString() ?? '',
                                        style: const TextStyle(
                                            fontSize: AppText.caption),
                                      ),
                                      Text(
                                        '${_fmtXaf(tot)} (${(pct * 100).toStringAsFixed(0)}%)',
                                        style: const TextStyle(
                                          fontSize: AppText.caption,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(99),
                                    child: LinearProgressIndicator(
                                      value: pct,
                                      minHeight: 6,
                                      backgroundColor: AppColors.canvasSoft,
                                      color: AppColors.blue,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ],
                      const SizedBox(height: 14),
                      Text(
                        tr('Résultat Net sous 3 Scénarios de Marché'),
                        style: TextStyle(
                          fontSize: AppText.bodyLarge,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final sc in scenarios.whereType<Map>())
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.canvas,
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
                                      tr('{v1} · Bord-champ : {v2} F/kg', {
                                        'v1': sc['label'],
                                        'v2': sc['farmgate_price_xaf_kg'] ?? '—'
                                      }),
                                      style: const TextStyle(
                                        fontSize: AppText.body,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${opexTotal > 0 ? tr('Net') : tr('Net indicatif (charges incomplètes)')} : ${_fmtXaf(sc['net_profit_after_capex_xaf'])}',
                                    style: TextStyle(
                                      fontSize: AppText.body,
                                      fontWeight: FontWeight.w800,
                                      color: opexTotal <= 0
                                          ? AppColors.muted
                                          : ((sc['net_profit_after_capex_xaf']
                                                          as num? ??
                                                      0) >=
                                                  0
                                              ? AppColors.greenDark
                                              : AppColors.danger),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                tr(
                                    'CA Brut : {v1} · Marge OPEX (EBITDA) : {v2} · ROI OPEX : {v3}%{v4}',
                                    {
                                      'v1': _fmtXaf(sc['gross_revenue_xaf']),
                                      'v2': _fmtXaf(sc['ebitda_margin_xaf']),
                                      'v3': sc['roi_on_opex_pct'] ?? '—',
                                      'v4': sc['dscr'] != null
                                          ? tr(' · DSCR : {v1}',
                                              {'v1': sc['dscr']})
                                          : ''
                                    }),
                                style: const TextStyle(
                                  fontSize: AppText.caption,
                                  color: AppColors.muted,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                tr('Périmètre du prix : {v1}', {
                                  'v1': scopeLabel(
                                    sc['data_scope']?.toString() ??
                                        'unavailable',
                                    (sc['source_provinces'] as List? ??
                                        const []),
                                    sc['source_observations'] ??
                                        (sc['id'] == 'central_ml'
                                            ? forecastObservations
                                            : historyObservations),
                                  )
                                }),
                                style: const TextStyle(
                                  fontSize: AppText.caption,
                                  color: AppColors.subtle,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (notes.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          tr('Transparence Comité d’Investissement'),
                          style: TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        for (final n in notes)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: Text('• $n',
                                style: const TextStyle(
                                    fontSize: AppText.caption,
                                    color: AppColors.muted)),
                          ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (widget.onSelectPrompt != null)
                            FDSecondaryButton(
                              label: tr('Expliquer avec l’IA'),
                              icon: Icons.auto_awesome_outlined,
                              onPressed: () => _askAssistantAboutFarmAccount(
                                createBusinessPlan: false,
                              ),
                            ),
                          if (widget.onSelectPrompt != null)
                            FDSecondaryButton(
                              label: tr('Créer un business plan'),
                              icon: Icons.description_outlined,
                              onPressed: () => _askAssistantAboutFarmAccount(
                                createBusinessPlan: true,
                              ),
                            ),
                          FDSecondaryButton(
                            label: tr('Copier la synthèse investisseur'),
                            icon: Icons.copy_rounded,
                            onPressed: () async {
                              final cScen =
                                  scenarios.length > 1 && scenarios[1] is Map
                                      ? scenarios[1] as Map
                                      : const {};
                              final summary = tr(
                                  'ESTIMATION INDICATIVE — pas une promesse de financement. Les coûts OPEX proviennent des montants saisis par l’utilisateur.\nCompte d’Exploitation FreeData.td — {v1} ({v2}, {v3} ha)\n• Production : {v4} kg ({v5} kg/ha)\n• OPEX Total : {v6} | CAPEX : {v7}\n• Point Mort OPEX : {v8} F/kg\n• Scénario Central ML : CA {v9} | {v10} {v11} (ROI {v12}%)',
                                  {
                                    'v1': res['label_fr'],
                                    'v2': res['province'],
                                    'v3': res['area_hectares'],
                                    'v4': res['production_kg'],
                                    'v5': res['yield_kg_ha'],
                                    'v6': _fmtXaf(res['opex_total_xaf']),
                                    'v7': _fmtXaf(res['capex_total_xaf']),
                                    'v8': res['breakeven_price_opex_xaf_kg'] ??
                                        '—',
                                    'v9': _fmtXaf(cScen['gross_revenue_xaf']),
                                    'v10': opexTotal > 0
                                        ? tr('Net')
                                        : tr(
                                            'Net indicatif (charges incomplètes)'),
                                    'v11': _fmtXaf(
                                        cScen['net_profit_after_capex_xaf']),
                                    'v12': cScen['roi_on_opex_pct'] ?? '—'
                                  });
                              await Clipboard.setData(
                                  ClipboardData(text: summary));
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                      tr('Synthèse investisseur copiée !')),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _kpiChip(String label, String value) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.blueSoft,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '$label : $value',
          style: const TextStyle(
            fontSize: AppText.caption,
            fontWeight: FontWeight.w600,
            color: AppColors.blueDark,
          ),
        ),
      );
}
