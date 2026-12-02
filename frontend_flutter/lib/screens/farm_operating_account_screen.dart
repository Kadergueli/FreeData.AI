import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

  static const _crops = <({String id, String label})>[
    (id: '', label: 'Choisir une culture'),
    (id: 'millet', label: 'Mil'),
    (id: 'sorghum', label: 'Sorgho'),
    (id: 'maize', label: 'Maïs'),
    (id: 'groundnut_raw', label: 'Arachide'),
    (id: 'cowpeas', label: 'Niébé'),
    (id: 'sesame', label: 'Sésame'),
    (id: 'rice_local', label: 'Riz local'),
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
      return required ? 'Renseignez le champ « $label ».' : null;
    }
    final value = double.tryParse(raw.replaceAll(',', '.'));
    if (value == null || !value.isFinite) {
      return 'La valeur du champ « $label » doit être un nombre fini.';
    }
    if (exclusiveMin ? value <= min : value < min) {
      return 'La valeur du champ « $label » est trop faible.';
    }
    if (value > max) {
      return 'La valeur du champ « $label » dépasse la limite autorisée.';
    }
    return null;
  }

  Future<void> _compute() async {
    if (_province.isEmpty) {
      setState(() {
        _error = 'Sélectionnez la province de votre exploitation.';
        _result = null;
      });
      return;
    }
    if (_cropId.isEmpty) {
      setState(() {
        _error = 'Sélectionnez la culture de votre exploitation.';
        _result = null;
      });
      return;
    }

    final validationErrors = <String?>[
      _validateNumericField(_areaCtrl, 'Superficie (ha)',
          min: 0, max: 100000, exclusiveMin: true),
      _validateNumericField(_yieldCtrl, 'Rendement cible (kg/ha)',
          required: false, min: 0, max: 100000, exclusiveMin: true),
      _validateNumericField(_discCtrl, 'Décote bord-champ (%)',
          min: 0, max: 100),
      _validateNumericField(_seedCtrl, 'Semences / ha (FCFA)'),
      _validateNumericField(_fertCtrl, 'Engrais & phyto / ha (FCFA)'),
      _validateNumericField(_laborCtrl, 'Main-d’œuvre / ha (FCFA)'),
      _validateNumericField(_prepCtrl, 'Labour & irrigation / ha (FCFA)'),
      _validateNumericField(_harvestCtrl, 'Récolte & sacs / ha (FCFA)'),
      _validateNumericField(_otherCtrl, 'Autres charges / ha (FCFA)'),
      _validateNumericField(_capexCtrl, 'CAPEX initial total (FCFA)'),
      _validateNumericField(_loanCtrl, 'Montant prêt demandé (FCFA)'),
      _validateNumericField(
        _rateCtrl,
        'Taux intérêt (%)',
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
      final label = scenario['label'] ?? 'Scénario';
      final price = scenario['farmgate_price_xaf_kg'] ?? 'N/D';
      final revenue = scenario['gross_revenue_xaf'] ?? 'N/D';
      final ebitda = scenario['ebitda_margin_xaf'] ?? 'N/D';
      final net = scenario['net_profit_after_capex_xaf'] ?? 'N/D';
      final roi = scenario['roi_on_opex_pct'] ?? 'N/D';
      final dscr = scenario['dscr'] ?? 'N/D';
      final priceScope = scenario['data_scope'] ?? 'non renseigné';
      final sourceProvinces =
          (scenario['source_provinces'] as List? ?? const []).join(', ');
      return '- $label : prix bord-champ $price XAF/kg ; périmètre prix $priceScope '
          '($sourceProvinces) ; CA $revenue XAF ; marge EBITDA $ebitda XAF ; '
          'résultat net $net XAF ; ROI OPEX $roi % ; DSCR $dscr.';
    }).join('\n');

    final interestRateContext = _rateCtrl.text.trim().isEmpty
        ? 'non applicable'
        : '${_num(_rateCtrl)} %';

    final commonContext = <String>[
      'Province : ${result['province'] ?? _province}.',
      'Culture : ${result['label_fr'] ?? _cropId}.',
      'Superficie : ${result['area_hectares'] ?? _areaCtrl.text.trim()} ha.',
      'Rendement : ${result['yield_kg_ha'] ?? 'N/D'} kg/ha ; source : ${result['yield_source'] ?? 'non précisée'}.',
      'Production estimée : ${result['production_kg'] ?? 'N/D'} kg.',
      'OPEX total : ${result['opex_total_xaf'] ?? 'N/D'} XAF.',
      'CAPEX initial saisi : ${result['capex_total_xaf'] ?? 'N/D'} XAF.',
      'Investissement total : ${result['total_investment_xaf'] ?? 'N/D'} XAF.',
      'Périmètre historique des prix : ${result['history_data_scope'] ?? 'non renseigné'} ; provinces sources : ${(result['history_source_provinces'] as List? ?? const []).join(', ')}.',
      'Périmètre de la prévision ML : ${result['forecast_data_scope'] ?? 'non renseigné'} ; provinces sources : ${(result['forecast_source_provinces'] as List? ?? const []).join(', ')}.',
      'Prêt demandé (accord non vérifié) : ${_num(_loanCtrl)} XAF ; taux saisi : $interestRateContext. ',
      'Seuil de rentabilité OPEX : ${result['breakeven_price_opex_xaf_kg'] ?? 'N/D'} XAF/kg.',
      'Rendement au point mort : ${result['breakeven_yield_kg_ha'] ?? 'N/D'} kg/ha.',
      'Scénarios calculés :',
      scenarios.isEmpty ? 'Aucun scénario détaillé disponible.' : scenarios,
      'Notes de transparence : ${(result['investor_readiness_notes'] as List? ?? const []).join('; ')}',
    ].join('\n');

    final prompt = createBusinessPlan
        ? <String>[
            'Prépare un business plan agricole et un dossier de financement pour cette exploitation.',
            commonContext,
            'Le CAPEX saisi et le montant de prêt demandé ne prouvent ni le capital propre réellement disponible ni l’accord du prêteur. Avant toute projection financière ou conclusion de financement, demande de confirmer le capital initial et les fonds propres réellement mobilisables, le statut du prêt (accordé ou simplement demandé), sa durée, sa fréquence et son échéancier de remboursement, ainsi que les devis CAPEX. Ne présente jamais un prêt demandé comme un financement acquis.',
            'Le DSCR ne doit pas être calculé ni présenté comme un ratio bancaire tant que la durée et l’échéancier du prêt ne sont pas confirmés.',
            if ((result['opex_total_xaf'] as num? ?? 0) <= 0)
              'Aucune charge OPEX n’a été renseignée : bloque toute conclusion de rentabilité opérationnelle et demande les coûts réels avant de finaliser le business plan.',
            'Utilise les résultats du compte d’exploitation comme données de départ, pas comme preuves indépendantes. '
                'Distingue les coûts déclarés, les données de marché observées, les prévisions et les hypothèses.',
            'Ne fabrique aucun prix, rendement, coût, taux, calendrier ou source. Signale les informations manquantes et les risques agronomiques, commerciaux et financiers.',
          ].join('\n')
        : <String>[
            'Explique le compte d’exploitation agricole et la rentabilité de cette parcelle.',
            commonContext,
            'Explique la différence entre chiffre d’affaires, OPEX, marge EBITDA, résultat net après CAPEX, ROI et seuil de rentabilité. Précise que le DSCR n’est pas calculé faute d’échéancier de remboursement.',
            'Analyse les écarts entre scénarios, les postes de coûts qui pèsent le plus et la sensibilité au prix bord-champ et au rendement.',
            'Ne modifie pas les chiffres du simulateur. Sépare clairement les valeurs saisies, les références de marché, les prévisions et les limites de calcul.',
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
            ? 'Préparer un business plan de production agricole et un dossier de financement'
            : 'Expliquer le compte d’exploitation et la rentabilité de la parcelle',
      ],
      'user_instructions': [
        'Ne jamais assimiler le CAPEX saisi ou le prêt demandé aux fonds propres disponibles.',
        'Ne jamais présenter un prêt demandé comme accordé.',
        'Ne pas calculer ni afficher de DSCR sans échéancier de remboursement confirmé.',
        'Ne pas modifier les chiffres du simulateur.',
        'Distinguer les valeurs saisies, les observations de marché, les prévisions ML et les hypothèses.',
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
        'Respecter les périmètres historiques et prévisionnels affichés pour la province.',
        'Ne pas substituer une référence régionale à une donnée locale sans le signaler.',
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
      return '$buf FCFA';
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
      final count = ' · $observations observation(s)';
      if (scope == 'province') return 'Province sélectionnée$count';
      if (scope == 'commodity_fallback') {
        final names = sources.map((value) => value.toString()).toList();
        final visibleNames = names.take(5).join(', ');
        final remaining = names.length - 5;
        final suffix = remaining > 0 ? ' et $remaining autre(s)' : '';
        return names.isEmpty
            ? 'Repli multi-provinces$count'
            : 'Repli multi-provinces : $visibleNames$suffix$count';
      }
      if (scope == 'unknown_scope') {
        return 'Périmètre géographique non identifié$count';
      }
      return 'Données indisponibles';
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
              const FDSoftNotice(
                key: ValueKey('indicative-banner'),
                message:
                    'Estimation indicative, pas une promesse de résultat ni un conseil financier. Le rendement réel dépend de votre parcelle et de la saison.',
              ),
              const SizedBox(height: 12),
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Compte d’Exploitation Agricole (OPEX / CAPEX & Rentabilité Nette)',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Estimez la rentabilité de votre parcelle avant d’engager vos dépenses. Renseignez vos coûts réels ; les références de marché et les rendements indicatifs sont signalés séparément.',
                      style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.blueSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'Aucun coût n’est prérempli. Renseignez chaque poste avec vos dépenses réelles par hectare ; saisissez 0 uniquement si la dépense est réellement nulle. Le calcul est bloqué tant que les postes obligatoires sont vides.',
                        style: TextStyle(fontSize: 12.5, color: AppColors.body),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '1. Paramètres de la parcelle & rendement',
                      style: TextStyle(
                        fontSize: 13,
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
                            decoration: const InputDecoration(
                              labelText: 'Province',
                              isDense: true,
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text('Choisir une province'),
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
                            decoration: const InputDecoration(
                              labelText: 'Culture',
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
                        _numField(_areaCtrl, 'Superficie (ha)', w: 135),
                        _numField(_yieldCtrl, 'Rendement cible (kg/ha, opt.)',
                            w: 210),
                        _numField(_discCtrl, 'Décote bord-champ (%)', w: 165),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '2. Charges opérationnelles OPEX (FCFA / hectare)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.blue,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Renseignez vos montants réels par hectare. Un champ vide bloque le calcul ; saisissez 0 uniquement si ce poste ne vous coûte réellement rien.',
                      style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _numField(_seedCtrl, 'Semences / ha (FCFA)'),
                        _numField(_fertCtrl, 'Engrais & phyto / ha (FCFA)'),
                        _numField(_laborCtrl, 'Main-d’œuvre / ha (FCFA)'),
                        _numField(_prepCtrl, 'Labour & irrigation / ha (FCFA)'),
                        _numField(_harvestCtrl, 'Récolte & sacs / ha (FCFA)'),
                        _numField(_otherCtrl, 'Autres charges / ha (FCFA)'),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '3. Investissement et financement (si applicable)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.blue,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Indiquez 0 si vous ne prévoyez ni investissement initial ni emprunt. Le taux devient obligatoire uniquement si un prêt est demandé.',
                      style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _numField(
                            _capexCtrl, 'CAPEX initial (FCFA, 0 si aucun)',
                            w: 210),
                        _numField(_loanCtrl, 'Prêt demandé (FCFA, 0 si aucun)',
                            w: 210),
                        _numField(_rateCtrl, 'Taux du prêt (%)', w: 140),
                      ],
                    ),
                    const SizedBox(height: 14),
                    FDPrimaryButton(
                      label: _loading
                          ? 'Calcul en cours…'
                          : 'Calculer le Compte d’Exploitation',
                      icon: Icons.assessment_outlined,
                      onPressed: _loading ? null : _compute,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _error!,
                        style: const TextStyle(
                          color: AppColors.danger,
                          fontSize: 12.5,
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
                    'Estimation indicative : ni offre, ni décision de crédit, ni promesse de financement.',
                    style: const TextStyle(
                      fontSize: 12.5,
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
                        const Text(
                          'Attention : les références de prix ne sont pas toutes locales ou disponibles.',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.warningDark,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Historique : ${scopeLabel(historyScope, historySources, historyObservations)}.',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.body,
                          ),
                        ),
                        Text(
                          'Prévision ML : ${scopeLabel(forecastScope, forecastSources, forecastObservations)}.',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.body,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Un repli multi-provinces ne constitue pas un prix local pour la parcelle. Vérifiez les prix auprès du marché avant toute décision.',
                          style: TextStyle(
                            fontSize: 11.5,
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
                ],
                const SizedBox(height: 10),
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Compte de Résultat Prévisionnel — ${res['label_fr']} · ${res['province']} (${res['area_hectares']} ha)',
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Production : ${res['production_kg']} kg (${res['yield_kg_ha']} kg/ha · ${res['yield_source']})',
                        style: const TextStyle(
                            fontSize: 12.5, color: AppColors.muted),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          _kpiChip(
                              'OPEX Total', _fmtXaf(res['opex_total_xaf'])),
                          _kpiChip(
                              'CAPEX Initial', _fmtXaf(res['capex_total_xaf'])),
                          _kpiChip('Invest. Total',
                              _fmtXaf(res['total_investment_xaf'])),
                          _kpiChip('Point Mort OPEX',
                              '${res['breakeven_price_opex_xaf_kg'] ?? '—'} F/kg'),
                          _kpiChip('Rendement Point Mort',
                              '${res['breakeven_yield_kg_ha'] ?? '—'} kg/ha'),
                        ],
                      ),
                      if (breakdown.isNotEmpty && opexTotal > 0) ...[
                        const SizedBox(height: 14),
                        const Text(
                          'Structure des coûts OPEX',
                          style: TextStyle(
                            fontSize: 13.5,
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
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      Text(
                                        '${_fmtXaf(tot)} (${(pct * 100).toStringAsFixed(0)}%)',
                                        style: const TextStyle(
                                          fontSize: 12,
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
                      const Text(
                        'Résultat Net sous 3 Scénarios de Marché',
                        style: TextStyle(
                          fontSize: 13.5,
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
                                      '${sc['label']} · Bord-champ : ${sc['farmgate_price_xaf_kg'] ?? '—'} F/kg',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${opexTotal > 0 ? 'Net' : 'Net indicatif (OPEX incomplet)'} : ${_fmtXaf(sc['net_profit_after_capex_xaf'])}',
                                    style: TextStyle(
                                      fontSize: 12.5,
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
                                'CA Brut : ${_fmtXaf(sc['gross_revenue_xaf'])} · Marge OPEX (EBITDA) : ${_fmtXaf(sc['ebitda_margin_xaf'])} · ROI OPEX : ${sc['roi_on_opex_pct'] ?? '—'}%${sc['dscr'] != null ? ' · DSCR : ${sc['dscr']}' : ''}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.muted,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Périmètre du prix : ${scopeLabel(
                                  sc['data_scope']?.toString() ?? 'unavailable',
                                  (sc['source_provinces'] as List? ?? const []),
                                  sc['source_observations'] ??
                                      (sc['id'] == 'central_ml'
                                          ? forecastObservations
                                          : historyObservations),
                                )}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.subtle,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (notes.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Transparence Comité d’Investissement',
                          style: TextStyle(
                            fontSize: 13,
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
                                    fontSize: 12, color: AppColors.muted)),
                          ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (widget.onSelectPrompt != null)
                            FDSecondaryButton(
                              label: 'Expliquer avec l’IA',
                              icon: Icons.auto_awesome_outlined,
                              onPressed: () => _askAssistantAboutFarmAccount(
                                createBusinessPlan: false,
                              ),
                            ),
                          if (widget.onSelectPrompt != null)
                            FDSecondaryButton(
                              label: 'Créer un business plan',
                              icon: Icons.description_outlined,
                              onPressed: () => _askAssistantAboutFarmAccount(
                                createBusinessPlan: true,
                              ),
                            ),
                          FDSecondaryButton(
                            label: 'Copier la synthèse investisseur',
                            icon: Icons.copy_rounded,
                            onPressed: () async {
                              final cScen =
                                  scenarios.length > 1 && scenarios[1] is Map
                                      ? scenarios[1] as Map
                                      : const {};
                              final summary =
                                  'ESTIMATION INDICATIVE — pas une promesse de financement. Les coûts OPEX proviennent des montants saisis par l’utilisateur.\n'
                                  'Compte d’Exploitation FreeData.td — ${res['label_fr']} (${res['province']}, ${res['area_hectares']} ha)\n'
                                  '• Production : ${res['production_kg']} kg (${res['yield_kg_ha']} kg/ha)\n'
                                  '• OPEX Total : ${_fmtXaf(res['opex_total_xaf'])} | CAPEX : ${_fmtXaf(res['capex_total_xaf'])}\n'
                                  '• Point Mort OPEX : ${res['breakeven_price_opex_xaf_kg'] ?? '—'} F/kg\n'
                                  '• Scénario Central ML : CA ${_fmtXaf(cScen['gross_revenue_xaf'])} | ${opexTotal > 0 ? 'Net' : 'Net indicatif (OPEX incomplet)'} ${_fmtXaf(cScen['net_profit_after_capex_xaf'])} (ROI ${cScen['roi_on_opex_pct'] ?? '—'}%)';
                              await Clipboard.setData(
                                  ClipboardData(text: summary));
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content:
                                      Text('Synthèse investisseur copiée !'),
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
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppColors.blueDark,
          ),
        ),
      );
}
