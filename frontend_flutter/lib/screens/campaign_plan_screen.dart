import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_locale.dart';
import '../core/utils/pdf_download.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../widgets/decision_summary.dart';
import '../services/api_service.dart';
import '../core/utils/error_text.dart';

class CampaignPlanScreen extends StatefulWidget {
  final ApiService apiService;
  final void Function(String prompt)? onSelectPrompt;
  final void Function(String prompt, Map<String, dynamic> studyContext)?
      onSelectPromptWithContext;

  const CampaignPlanScreen({
    super.key,
    required this.apiService,
    this.onSelectPrompt,
    this.onSelectPromptWithContext,
  });

  @override
  State<CampaignPlanScreen> createState() => _CampaignPlanScreenState();
}

class _CampaignPlanScreenState extends State<CampaignPlanScreen> {
  static List<
      ({
        String id,
        String label,
        int defaultMonths,
        IconData icon,
      })> get _profiles => <({
        String id,
        String label,
        int defaultMonths,
        IconData icon,
      })>[
        (
          id: 'petit_commercant',
          label: tr('Petit commerçant'),
          defaultMonths: 1,
          icon: Icons.storefront_outlined,
        ),
        (
          id: 'stockeur_saisonnier',
          label: tr('Stockeur saisonnier'),
          defaultMonths: 6,
          icon: Icons.warehouse_outlined,
        ),
        (
          id: 'grossiste_arbitragiste',
          label: tr('Grossiste / Coop'),
          defaultMonths: 2,
          icon: Icons.local_shipping_outlined,
        ),
        (
          id: 'investisseur',
          label: tr('Investisseur'),
          defaultMonths: 6,
          icon: Icons.trending_up_rounded,
        ),
      ];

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
        (id: '', label: tr('Choisir une culture ou Auto')),
        (id: 'auto', label: tr('Auto (meilleure opportunité)')),
        (id: 'millet', label: tr('Mil')),
        (id: 'sorghum', label: tr('Sorgho')),
        (id: 'maize', label: tr('Maïs')),
        (id: 'groundnut_raw', label: tr('Arachide')),
        (id: 'cowpeas', label: tr('Niébé')),
        (id: 'sesame', label: tr('Sésame')),
        (id: 'rice_local', label: tr('Riz local')),
      ];

  String _status = '';
  String _province = '';
  String _cropId = '';
  final _capitalCtrl = TextEditingController();
  bool _capitalEdited = false;
  final _monthsCtrl = TextEditingController();
  final _coroCtrl = TextEditingController();
  final _transportCtrl = TextEditingController();
  final _storageCtrl = TextEditingController();
  final _lossCtrl = TextEditingController();

  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _result;

  @override
  void dispose() {
    _capitalCtrl.dispose();
    _monthsCtrl.dispose();
    _coroCtrl.dispose();
    _transportCtrl.dispose();
    _storageCtrl.dispose();
    _lossCtrl.dispose();
    super.dispose();
  }

  double? _parseNumber(TextEditingController controller) =>
      double.tryParse(controller.text.trim().replaceAll(',', '.'));

  bool _dossierBusy = false;

  Future<void> _downloadDossier() async {
    setState(() => _dossierBusy = true);
    try {
      final bytes =
          await widget.apiService.downloadDecisionDossierPdf('campaign');
      triggerPdfDownload(bytes, 'freedata_decision_dossier_campaign.pdf');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errText(e))));
    } finally {
      if (mounted) setState(() => _dossierBusy = false);
    }
  }

  Future<void> _runSimulation() async {
    final cap = _parseNumber(_capitalCtrl);
    final months = int.tryParse(_monthsCtrl.text.trim());
    final coro = _parseNumber(_coroCtrl);
    final transport = _parseNumber(_transportCtrl);
    final storage = _parseNumber(_storageCtrl);
    final losses = _parseNumber(_lossCtrl);

    String? validationError;
    if (_status.isEmpty) {
      validationError = tr('Sélectionnez votre profil d’activité.');
    } else if (_province.isEmpty) {
      validationError = tr('Sélectionnez le marché / la province de départ.');
    } else if (_cropId.isEmpty) {
      validationError = tr('Choisissez une culture ou le mode Auto.');
    } else if (cap == null || !cap.isFinite || cap <= 0) {
      validationError = tr('Saisissez un capital valide supérieur à 0 FCFA.');
    } else if (months == null || months < 1 || months > 12) {
      validationError =
          tr('L’horizon doit être un nombre entier entre 1 et 12 mois.');
    } else if (coro == null || !coro.isFinite || coro < 0.5 || coro > 10) {
      validationError =
          tr('Le poids du coro doit être compris entre 0,5 et 10 kg.');
    } else if (_transportCtrl.text.trim().isEmpty) {
      validationError =
          tr('Renseignez le transport par sac (saisissez 0 si aucun frais).');
    } else if (transport == null || !transport.isFinite || transport < 0) {
      validationError =
          tr('Le transport par sac doit être un montant positif ou nul.');
    } else if (_storageCtrl.text.trim().isEmpty) {
      validationError =
          tr('Renseignez le stockage par sac et par mois (0 si aucun frais).');
    } else if (storage == null || !storage.isFinite || storage < 0) {
      validationError =
          tr('Le stockage par sac et par mois doit être positif ou nul.');
    } else if (_lossCtrl.text.trim().isEmpty) {
      validationError =
          tr('Renseignez les pertes estimées (saisissez 0 si aucune perte).');
    } else if (losses == null ||
        !losses.isFinite ||
        losses < 0 ||
        losses > 40) {
      validationError =
          tr('Les pertes doivent être comprises entre 0 et 40 %.');
    }

    if (validationError != null) {
      setState(() {
        _error = validationError;
        _result = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });
    try {
      final res = await widget.apiService.computeCampaignPlan(
        capitalXaf: cap!,
        originProvince: _province,
        entrepreneurStatus: _status,
        cropId: _cropId == 'auto' ? null : _cropId,
        holdingMonths: months,
        coroWeightKg: coro!,
        transportPerBagXaf: transport!,
        storagePerBagMonthXaf: storage!,
        lossPct: losses!,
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

  void _askAssistantAboutCampaign({required bool createBusinessPlan}) {
    final result = _result;
    final recommendation = result?['recommended_plan'] as Map<String, dynamic>?;
    if (result == null ||
        recommendation == null ||
        (widget.onSelectPrompt == null &&
            widget.onSelectPromptWithContext == null)) {
      return;
    }

    final profile = _profiles
        .firstWhere(
          (item) => item.id == _status,
          orElse: () => _profiles.first,
        )
        .label;
    final crop = _crops
        .firstWhere(
          (item) => item.id == _cropId,
          orElse: () => _crops.first,
        )
        .label;
    final scenarios = ((recommendation['scenarios'] as List?) ?? const [])
        .whereType<Map>()
        .map((scenario) {
      return tr(
          '- {v1} : prix de vente {v2} XAF/kg ; résultat net {v3} XAF ; ROI {v4} %.',
          {
            'v1': scenario['label'] ?? tr('Scénario'),
            'v2': scenario['sell_price_xaf_kg'] ?? 'N/D',
            'v3': scenario['net_profit_xaf'] ?? 'N/D',
            'v4': scenario['roi_pct'] ?? 'N/D'
          });
    }).join('\n');

    final capitalContext = _capitalEdited
        ? tr('Capital saisi par l’utilisateur : {v1} XAF.',
            {'v1': _capitalCtrl.text.trim()})
        : tr(
            'Le capital réel de l’utilisateur n’est pas confirmé. Demande le montant réellement disponible avant tout business plan. Ne traite pas cette valeur par défaut comme un budget validé ; demande le capital réellement disponible avant un business plan.');
    final commonContext = <String>[
      tr('Profil : {v1}.', {'v1': profile}),
      tr('Province de départ : {v1}.',
          {'v1': result['origin_province'] ?? _province}),
      tr('Culture choisie : {v1}.', {'v1': crop}),
      capitalContext,
      tr('Horizon : {v1} mois.', {'v1': _monthsCtrl.text.trim()}),
      tr('Poids du coro : {v1} kg.', {'v1': _coroCtrl.text.trim()}),
      tr('Transport par sac : {v1} XAF.', {'v1': _transportCtrl.text.trim()}),
      tr('Stockage par sac et par mois : {v1} XAF.',
          {'v1': _storageCtrl.text.trim()}),
      tr('Pertes déclarées : {v1} %. ', {'v1': _lossCtrl.text.trim()}),
      tr(
          'Périmètre historique : {v1} ; provinces sources : {v2} ; observations : {v3}.',
          {
            'v1': recommendation['history_data_scope'] ?? tr('non renseigné'),
            'v2': (recommendation['history_source_provinces'] as List? ??
                    const [])
                .join(', '),
            'v3': recommendation['history_observations'] ?? 0
          }),
      tr(
          'Périmètre prévisionnel : {v1} ; provinces sources : {v2} ; lignes de prévision : {v3}.',
          {
            'v1': recommendation['forecast_data_scope'] ?? tr('non renseigné'),
            'v2': (recommendation['forecast_source_provinces'] as List? ??
                    const [])
                .join(', '),
            'v3': recommendation['forecast_observations'] ??
                recommendation['forecast_rows_used'] ??
                0
          }),
      tr(
          'Recommandation : {v1} ; signal : {v2} ; percentile historique : {v3} %.',
          {
            'v1': recommendation['label_fr'] ?? 'N/D',
            'v2': recommendation['timing_label'] ?? 'N/D',
            'v3': recommendation['percentile_rank_pct'] ?? 'N/D'
          }),
      tr('Quantité : {v1} sacs de 100 kg ; équivalent : {v2} coros.', {
        'v1': recommendation['bags_count'] ?? 'N/D',
        'v2': recommendation['coros_equiv'] ?? 'N/D'
      }),
      tr('Prix d’achat : {v1} XAF/kg ; point mort : {v2} XAF/kg.', {
        'v1': recommendation['buy_price_xaf_kg'] ?? 'N/D',
        'v2': recommendation['breakeven_price_xaf_kg'] ?? 'N/D'
      }),
      tr('Réserve de trésorerie : {v1} XAF.',
          {'v1': recommendation['cash_reserve_xaf'] ?? 'N/D'}),
      tr(
          'Calendrier : achat optimal {v1} ; pic historique {v2} ; sortie visée {v3}.',
          {
            'v1': (recommendation['cheapest_months'] as List? ?? const [])
                .join(', '),
            'v2':
                (recommendation['peak_months'] as List? ?? const []).join(', '),
            'v3': recommendation['target_exit_month'] ?? 'N/D'
          }),
      tr('Scénarios calculés :'),
      scenarios.isEmpty ? tr('Aucun scénario détaillé disponible.') : scenarios,
    ].join('\n');

    final prompt = createBusinessPlan
        ? <String>[
            tr('Prépare un business plan commercial agricole structuré à partir de ce plan de campagne FreeData.AI.'),
            commonContext,
            if (!_capitalEdited)
              tr('Avant les projections financières, demande et confirme le capital réellement disponible. Ne réutilise pas la valeur préremplie comme un montant confirmé.'),
            tr('Présente le modèle économique, le besoin en fonds de roulement, les achats, le stockage, le transport, les pertes, les ventes, la trésorerie, les risques et des scénarios prudent, central et favorable.'),
            tr('Recoupe les prix avec les données observées et les prévisions disponibles. Cite les sources, indique leur date et distingue les observations des prévisions et hypothèses.'),
            tr('Ne crée aucun prix, coût, volume, calendrier ou rendement absent des données.'),
          ].join('\n')
        : <String>[
            tr('Explique la recommandation et les résultats de ce plan de campagne agricole.'),
            commonContext,
            if (!_capitalEdited)
              tr('Le capital réel n’a pas été confirmé. Ne présente aucun montant comme un capital réellement disponible.'),
            tr('Explique le prix d’achat, le point mort, la réserve de trésorerie, le calendrier saisonnier, la marge nette et le ROI des scénarios.'),
            tr('Analyse la sensibilité au prix de vente, aux frais de transport, au stockage et aux pertes.'),
            tr('Ne modifie pas les résultats calculés. Distingue les données historiques, les prix observés, les prévisions et les hypothèses.'),
          ].join('\n');

    double? parseInput(String raw) =>
        double.tryParse(raw.trim().replaceAll(',', '.'));
    final coroWeightKg = parseInput(_coroCtrl.text);
    final transportPerBag = parseInput(_transportCtrl.text);
    final context = <String, dynamic>{
      'context_version': 1,
      'project_profile': 'agricultural_trading',
      'product_activity': {
        'commodity': _cropId == 'auto' ? null : _cropId,
        'activity_type': 'buy_store_resell',
        'recommended_quantity_kg': (recommendation['bags_count'] is num)
            ? (recommendation['bags_count'] as num) * 100
            : null,
      },
      'geography': {
        'origin_province': result['origin_province'] ?? _province,
        'provinces_mentioned': [result['origin_province'] ?? _province],
      },
      'budget_and_assumptions': {
        'capital_xaf': _capitalEdited ? parseInput(_capitalCtrl.text) : null,
        'transport_cost_per_kg': (transportPerBag != null &&
                coroWeightKg != null &&
                coroWeightKg > 0)
            ? transportPerBag / coroWeightKg
            : null,
        'transport_per_bag_xaf': transportPerBag,
        'storage_per_bag_month_xaf': parseInput(_storageCtrl.text),
        'coro_weight_kg': coroWeightKg,
        'holding_months': parseInput(_monthsCtrl.text),
        'loss_rate_pct': parseInput(_lossCtrl.text),
        'monthly_fixed_costs_xaf': null,
      },
      'objectives': [
        createBusinessPlan
            ? tr('Préparer un business plan commercial agricole')
            : tr('Expliquer les résultats du plan de campagne'),
      ],
      'user_instructions': [
        tr('Conserver strictement les résultats calculés du simulateur ; ne pas les recalculer ni les modifier.'),
        tr('Distinguer observations historiques, prévisions, hypothèses saisies et recommandations.'),
        tr('Ne jamais présenter le capital prérempli comme confirmé.'),
      ],
      'missing_information': [
        if (!_capitalEdited || parseInput(_capitalCtrl.text) == null)
          'capital_xaf',
      ],
      'sources_and_evidence_preferences': [
        tr('Utiliser les sources et périmètres historiques et prévisionnels affichés dans le simulateur.'),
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

  @override
  Widget build(BuildContext context) {
    final rec = _result?['recommended_plan'] as Map<String, dynamic>?;
    final advice = (_result?['strategic_advice'] as List?) ?? const [];
    final allOpps = (_result?['all_opportunities'] as List?) ?? const [];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Plan de Campagne & Investissement (Cycle Céréalier Tchad)'),
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('Construisez une stratégie d’achat, de stockage et de revente sur un cycle commercial à partir de votre capital réel, des prix observés et des hypothèses de coûts.'),
                      style: TextStyle(
                          fontSize: AppText.body, color: AppColors.muted),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('Ce plan optimise un cycle d’achat-stockage-revente. Les frais de transport, de stockage et les pertes doivent être renseignés explicitement : saisissez 0 uniquement si le coût ou la perte est réellement nul. Pour une route précise entre deux provinces, utilisez Agriculture → Marché & Crédit Agro → Arbitrage spatial.'),
                      style: TextStyle(
                          fontSize: AppText.caption, color: AppColors.muted),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tr('1. Votre profil d’activité'),
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final p in _profiles)
                          ChoiceChip(
                            avatar: Icon(p.icon, size: 16),
                            label: Text(p.label),
                            selected: _status == p.id,
                            onSelected: (_) {
                              setState(() {
                                _status = p.id;
                                _monthsCtrl.text = p.defaultMonths.toString();
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      tr('2. Marché et cycle d’achat'),
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('Choisissez votre marché, votre culture ou le mode Auto, puis renseignez votre capital, votre horizon et le poids réel du coro.'),
                      style: TextStyle(
                          fontSize: AppText.caption, color: AppColors.muted),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('La couverture des prix varie selon la province, la culture et le mois. Le résultat signale les replis géographiques lorsqu’il n’existe pas de données locales.'),
                      style: TextStyle(
                          fontSize: AppText.caption, color: AppColors.muted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: 210,
                          child: TextField(
                            controller: _capitalCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (value) => _capitalEdited =
                                (double.tryParse(value.trim()) ?? 0) > 0,
                            decoration: InputDecoration(
                              labelText:
                                  tr('Capital réellement disponible (FCFA)'),
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 210,
                          child: DropdownButtonFormField<String>(
                            key: const ValueKey('campaign-province-dropdown'),
                            isExpanded: true,
                            initialValue: _province,
                            decoration: InputDecoration(
                              labelText: tr('Marché / Province'),
                              isDense: true,
                            ),
                            items: [
                              DropdownMenuItem(
                                value: '',
                                child: Text(tr('Choisir une province')),
                              ),
                              ..._provinces.map((pr) => DropdownMenuItem(
                                    value: pr,
                                    child: Text(pr,
                                        overflow: TextOverflow.ellipsis),
                                  )),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _province = v);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 220,
                          child: DropdownButtonFormField<String>(
                            key: const ValueKey('campaign-crop-dropdown'),
                            isExpanded: true,
                            initialValue: _cropId,
                            decoration: InputDecoration(
                              labelText: tr('Produit / Céréale'),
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
                        SizedBox(
                          width: 150,
                          child: TextField(
                            controller: _monthsCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: tr('Horizon (1 à 12 mois)'),
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: TextField(
                            controller: _coroCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: InputDecoration(
                              labelText: tr('Poids du coro (kg)'),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      tr('3. Coûts et pertes du cycle'),
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('Renseignez vos coûts réels par sac. Saisissez 0 uniquement si le poste est réellement nul.'),
                      style: TextStyle(
                          fontSize: AppText.caption, color: AppColors.muted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: 170,
                          child: TextField(
                            controller: _transportCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: tr('Transport / sac (XAF)'),
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 185,
                          child: TextField(
                            controller: _storageCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: tr('Stockage / sac / mois (XAF)'),
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: TextField(
                            controller: _lossCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: InputDecoration(
                              labelText: tr('Pertes (%)'),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    FDPrimaryButton(
                      label: _loading
                          ? tr('Calcul du plan en cours…')
                          : tr('Simuler mon Plan de Campagne'),
                      icon: Icons.calculate_outlined,
                      onPressed: _loading ? null : _runSimulation,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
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
              if (_result != null && rec == null) ...[
                const SizedBox(height: 14),
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Aucune opportunité suffisamment viable'),
                        style: TextStyle(
                          fontSize: AppText.heading,
                          fontWeight: FontWeight.w800,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _result?['recommendation_message']?.toString() ??
                            tr('Aucune recommandation ne satisfait les critères de rentabilité et de capital disponible.'),
                        style: const TextStyle(
                          fontSize: AppText.body,
                          color: AppColors.muted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        tr('Vérifiez le capital, les frais de transport et de stockage, les pertes déclarées et la disponibilité des prix locaux avant de relancer la simulation.'),
                        style: TextStyle(
                          fontSize: AppText.body,
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr('Diagnostic des cultures évaluées'),
                        style: TextStyle(
                          fontSize: AppText.bodyLarge,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (allOpps.isEmpty)
                        Text(
                          tr('Aucune culture ne dispose actuellement de données suffisantes pour établir une estimation. Vérifiez la couverture des prix avant de modifier votre capital.'),
                          style: TextStyle(
                            fontSize: AppText.body,
                            color: AppColors.muted,
                            height: 1.4,
                          ),
                        ),
                      for (final o in allOpps.whereType<Map>())
                        Container(
                          width: double.infinity,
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
                                      o['label_fr']?.toString() ??
                                          tr('Culture'),
                                      style: const TextStyle(
                                        fontSize: AppText.body,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.ink,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    o['recommendation_status'] ==
                                            'capital_insufficient'
                                        ? tr('Capital insuffisant')
                                        : (o['recommendation_status'] ==
                                                'negative_central_margin'
                                            ? tr('Marge centrale négative')
                                            : tr('Non évaluable')),
                                    style: const TextStyle(
                                      fontSize: AppText.caption,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.danger,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              Text(
                                tr(
                                    'Prix d’achat estimé : {v1} XAF/kg · sacs finançables : {v2} · point mort : {v3} XAF/kg',
                                    {
                                      'v1': o['buy_price_xaf_kg'] ?? 'N/D',
                                      'v2': o['bags_count'] ?? 'N/D',
                                      'v3': o['breakeven_price_xaf_kg'] ?? 'N/D'
                                    }),
                                style: const TextStyle(
                                  fontSize: AppText.caption,
                                  color: AppColors.inkSoft,
                                ),
                              ),
                              if (o['scenarios'] is List)
                                for (final scenario in (o['scenarios'] as List)
                                    .whereType<Map>())
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      tr(
                                          '{v1} : {v2} XAF/kg · résultat {v3} ({v4} %)',
                                          {
                                            'v1': scenario['label'] ??
                                                tr('Scénario'),
                                            'v2':
                                                scenario['sell_price_xaf_kg'] ??
                                                    'N/D',
                                            'v3': _fmtXaf(
                                                scenario['net_profit_xaf']),
                                            'v4': scenario['roi_pct'] ?? 'N/D'
                                          }),
                                      style: const TextStyle(
                                        fontSize: AppText.caption,
                                        color: AppColors.muted,
                                      ),
                                    ),
                                  ),
                              const SizedBox(height: 4),
                              Text(
                                o['used_nonlocal_fallback'] == true
                                    ? tr(
                                        'Données de repli : les prix utilisés ne sont pas propres à la province sélectionnée.')
                                    : tr('Périmètre : {v1}.', {
                                        'v1': o['data_scope'] == 'province'
                                            ? tr(
                                                'données de la province sélectionnée')
                                            : tr(
                                                'périmètre géographique à confirmer')
                                      }),
                                style: TextStyle(
                                  fontSize: AppText.caption,
                                  color: o['used_nonlocal_fallback'] == true
                                      ? AppColors.danger
                                      : AppColors.muted,
                                ),
                              ),
                              if ((o['forecast_month']?.toString() ?? '')
                                  .isNotEmpty)
                                Text(
                                  tr(
                                      'Période de prévision : {v1} · dernière observation : {v2}',
                                      {
                                        'v1': o['forecast_month'],
                                        'v2': o['last_observed_month'] ?? 'N/D'
                                      }),
                                  style: const TextStyle(
                                    fontSize: AppText.caption,
                                    color: AppColors.muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              if (rec != null) ...[
                if (campaignDecision(rec) case final d?) ...[
                  const SizedBox(height: 14),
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
                const SizedBox(height: 14),
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              tr('Recommandation principale : {v1} ({v2})', {
                                'v1': rec['label_fr'],
                                'v2': _result?['origin_province']
                              }),
                              style: const TextStyle(
                                fontSize: AppText.heading,
                                fontWeight: FontWeight.w800,
                                color: AppColors.ink,
                              ),
                            ),
                          ),
                          FDBadge(
                            label: rec['timing_signal'] == 'fenetre_achat'
                                ? tr('FENÊTRE D’ACHAT (indicatif)')
                                : (rec['timing_signal'] == 'pic_eleve'
                                    ? tr('PRIX ÉLEVÉ')
                                    : tr('ZONE NEUTRE')),
                            color: rec['timing_signal'] == 'fenetre_achat'
                                ? AppColors.blue
                                : (rec['timing_signal'] == 'pic_eleve'
                                    ? AppColors.danger
                                    : AppColors.blue),
                            backgroundColor:
                                rec['timing_signal'] == 'fenetre_achat'
                                    ? AppColors.blueSoft
                                    : (rec['timing_signal'] == 'pic_eleve'
                                        ? AppColors.dangerSoft
                                        : AppColors.blueSoft),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr('{v1} (percentile historique : {v2}%)', {
                          'v1': rec['timing_label'],
                          'v2': rec['percentile_rank_pct']
                        }),
                        style: const TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          _metricChip(tr('Sacs 100 kg'),
                              tr('{v1} sacs', {'v1': rec['bags_count']})),
                          _metricChip(
                              tr('Équivalent Coros'),
                              tr('{v1} coros ({v2} kg)', {
                                'v1': rec['coros_equiv'],
                                'v2': rec['coro_weight_kg']
                              })),
                          _metricChip(
                              tr('Prix achat'),
                              tr('{v1} F/kg ({v2}/sac)', {
                                'v1': rec['buy_price_xaf_kg'],
                                'v2': _fmtXaf(rec['buy_price_bag_100kg_xaf'])
                              })),
                          _metricChip(tr('Point mort'),
                              '${rec['breakeven_price_xaf_kg']} F/kg'),
                          _metricChip(tr('Réserve cash'),
                              _fmtXaf(rec['cash_reserve_xaf'])),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr(
                            'Calendrier saisonnier : achat le plus bas en {v1} · pic historique en {v2} · sortie visée ({v3} mois) : {v4}',
                            {
                              'v1': (rec['cheapest_months'] as List?)
                                      ?.join(', ') ??
                                  '—',
                              'v2': (rec['peak_months'] as List?)?.join(', ') ??
                                  '—',
                              'v3': rec['holding_months'],
                              'v4': rec['target_exit_month'] ?? '—'
                            }),
                        style: const TextStyle(
                          fontSize: AppText.body,
                          color: AppColors.muted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr(
                            'Historique : {v1} · {v2} observations · {v3} années · sources : {v4}.',
                            {
                              'v1': rec['history_data_scope'] == 'province'
                                  ? tr('province sélectionnée')
                                  : tr('repli géographique'),
                              'v2': rec['history_observations'] ?? 0,
                              'v3': rec['history_year_count'] ?? 0,
                              'v4': (rec['history_source_provinces'] as List? ??
                                          const [])
                                      .join(', ')
                                      .isEmpty
                                  ? tr('non précisées')
                                  : (rec['history_source_provinces'] as List)
                                      .join(', ')
                            }),
                        style: const TextStyle(
                          fontSize: AppText.caption,
                          color: AppColors.muted,
                        ),
                      ),
                      Text(
                        tr(
                            'Prévision : {v1} · {v2} ligne(s) · période : {v3} · sources : {v4}.',
                            {
                              'v1': rec['forecast_data_scope'] == 'province'
                                  ? tr('province sélectionnée')
                                  : (rec['forecast_data_scope'] ==
                                          'commodity_fallback'
                                      ? tr('repli géographique')
                                      : tr('indisponible')),
                              'v2': rec['forecast_observations'] ??
                                  rec['forecast_rows_used'] ??
                                  0,
                              'v3':
                                  rec['forecast_month'] ?? tr('non disponible'),
                              'v4': (rec['forecast_source_provinces']
                                              as List? ??
                                          const [])
                                      .join(', ')
                                      .isEmpty
                                  ? tr('non précisées')
                                  : (rec['forecast_source_provinces'] as List)
                                      .join(', ')
                            }),
                        style: const TextStyle(
                          fontSize: AppText.caption,
                          color: AppColors.muted,
                        ),
                      ),
                      if (rec['used_national_fallback'] == true)
                        Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text(
                            tr('Attention : les prix ne proviennent pas de la province sélectionnée. Cette estimation ne doit pas être considérée comme un prix local.'),
                            style: TextStyle(
                              fontSize: AppText.caption,
                              color: AppColors.danger,
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Text(
                        tr('Scénarios de sortie temporelle'),
                        style: TextStyle(
                          fontSize: AppText.bodyLarge,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final sc in ((rec['scenarios'] as List?) ?? const [])
                          .whereType<Map>())
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.canvas,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.line),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  tr('{v1} ({v2} F/kg)', {
                                    'v1': sc['label'],
                                    'v2': sc['sell_price_xaf_kg']
                                  }),
                                  style: const TextStyle(
                                    fontSize: AppText.body,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                tr('Net : {v1} ({v2}%)', {
                                  'v1': _fmtXaf(sc['net_profit_xaf']),
                                  'v2': sc['roi_pct']
                                }),
                                style: TextStyle(
                                  fontSize: AppText.body,
                                  fontWeight: FontWeight.w700,
                                  color:
                                      (sc['net_profit_xaf'] as num? ?? 0) >= 0
                                          ? AppColors.greenDark
                                          : AppColors.danger,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (widget.onSelectPrompt != null)
                            FDSecondaryButton(
                              label: tr('Expliquer avec l’IA'),
                              icon: Icons.auto_awesome_outlined,
                              onPressed: () => _askAssistantAboutCampaign(
                                createBusinessPlan: false,
                              ),
                            ),
                          if (widget.onSelectPrompt != null)
                            FDSecondaryButton(
                              label: tr('Créer un business plan'),
                              icon: Icons.description_outlined,
                              onPressed: () => _askAssistantAboutCampaign(
                                createBusinessPlan: true,
                              ),
                            ),
                          FDSecondaryButton(
                            label: tr('Copier le résumé WhatsApp'),
                            icon: Icons.copy_rounded,
                            onPressed: () async {
                              final txt =
                                  rec['whatsapp_summary']?.toString() ?? '';
                              if (txt.isEmpty) return;
                              await Clipboard.setData(ClipboardData(text: txt));
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(tr(
                                      'Plan de campagne copié pour WhatsApp !')),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (advice.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  FDCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Accompagnement stratégique ({v1})',
                              {'v1': _result?['entrepreneur_label']}),
                          style: const TextStyle(
                            fontSize: AppText.bodyLarge,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final a in advice)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text('• $a',
                                style: const TextStyle(fontSize: AppText.body)),
                          ),
                      ],
                    ),
                  ),
                ],
                if (allOpps.length > 1) ...[
                  const SizedBox(height: 12),
                  FDCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Comparatif des produits disponibles'),
                          style: TextStyle(
                            fontSize: AppText.bodyLarge,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final o in allOpps.whereType<Map>())
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              tr(
                                  '• {v1} : {v2} F/kg ({v3} sacs) · {v4} · Score {v5}/100',
                                  {
                                    'v1': o['label_fr'],
                                    'v2': o['buy_price_xaf_kg'],
                                    'v3': o['bags_count'],
                                    'v4': o['timing_label'],
                                    'v5': o['opportunity_score']
                                  }),
                              style: const TextStyle(fontSize: AppText.body),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _metricChip(String label, String value) => Container(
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
