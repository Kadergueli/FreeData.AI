import 'package:flutter/material.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../services/api_service.dart';
import 'analytics_screen.dart';
import 'campaign_plan_screen.dart';
import 'farm_operating_account_screen.dart';
import 'forecast_screen.dart';
import 'market_alerts_center_screen.dart';
import 'market_intel_screen.dart';
import 'passport_screen.dart';

/// Hub unifié Marchés & Crédit :
/// Regroupe Prévisions, Surveillance, Intelligence marché, Plan de campagne,
/// Compte d'exploitation, Credit Passport et Analytics PRO selon les droits d'accès.
class MarketsHubScreen extends StatefulWidget {
  final ApiService apiService;
  final void Function(String prompt)? onSelectPrompt;
  final void Function(String prompt, Map<String, dynamic> studyContext)?
      onSelectPromptWithContext;
  final VoidCallback? onRequestPro;

  const MarketsHubScreen({
    super.key,
    required this.apiService,
    this.onSelectPrompt,
    this.onSelectPromptWithContext,
    this.onRequestPro,
  });

  @override
  State<MarketsHubScreen> createState() => _MarketsHubScreenState();
}

class _MarketsHubScreenState extends State<MarketsHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 8, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasAdvancedAnalytics = widget.apiService.can('advanced_analytics');

    return Container(
      color: AppColors.canvas,
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(
                bottom: BorderSide(color: AppColors.line, width: 1),
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1040),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: AppColors.blueSoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.show_chart_rounded,
                            color: AppColors.blue,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Marchés & Crédit',
                                style: TextStyle(
                                  fontSize: AppText.title,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.ink,
                                ),
                              ),
                              Text(
                                tr('Prévisions de prix, investissement, exploitation et financement agricole'),
                                style: TextStyle(
                                  fontSize: AppText.caption,
                                  color: AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (hasAdvancedAnalytics)
                          const FDBadge(
                            label: 'ANALYTICS PRO',
                            color: AppColors.blue,
                            backgroundColor: AppColors.blueSoft,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      labelColor: AppColors.blue,
                      unselectedLabelColor: AppColors.muted,
                      indicatorColor: AppColors.blue,
                      labelStyle: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: AppText.bodyLarge,
                      ),
                      tabs: [
                        Tab(
                          icon: Icon(Icons.dashboard_outlined, size: 18),
                          text: tr('Vue d’ensemble'),
                        ),
                        Tab(
                          icon: Icon(Icons.show_chart_rounded, size: 18),
                          text: tr('Prévisions'),
                        ),
                        Tab(
                          icon: Icon(Icons.insights_rounded, size: 18),
                          text: tr('Intelligence'),
                        ),
                        Tab(
                          icon: Icon(
                            Icons.notifications_active_outlined,
                            size: 18,
                          ),
                          text: tr('Surveillance'),
                        ),
                        Tab(
                          icon: Icon(Icons.calculate_outlined, size: 18),
                          text: tr('Investissement'),
                        ),
                        Tab(
                          icon: Icon(Icons.assessment_outlined, size: 18),
                          text: tr('Exploitation'),
                        ),
                        Tab(
                          icon: Icon(Icons.shield_outlined, size: 18),
                          text: tr('Crédit'),
                        ),
                        Tab(
                          icon: Icon(
                            hasAdvancedAnalytics
                                ? Icons.analytics_outlined
                                : Icons.lock_outline_rounded,
                            size: 18,
                          ),
                          text: hasAdvancedAnalytics
                              ? 'Analytics PRO'
                              : 'Analytics (PRO)',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _MarketWorkflowOverview(
                  onOpenTab: _tabController.animateTo,
                ),
                ForecastScreen(
                  apiService: widget.apiService,
                  onSelectPrompt: widget.onSelectPrompt,
                ),
                MarketIntelScreen(
                  apiService: widget.apiService,
                  onRequestPro: widget.onRequestPro,
                ),
                MarketAlertsCenterScreen(apiService: widget.apiService),
                CampaignPlanScreen(
                  apiService: widget.apiService,
                  onSelectPrompt: widget.onSelectPrompt,
                  onSelectPromptWithContext: widget.onSelectPromptWithContext,
                ),
                FarmOperatingAccountScreen(
                  apiService: widget.apiService,
                  onSelectPrompt: widget.onSelectPrompt,
                  onSelectPromptWithContext: widget.onSelectPromptWithContext,
                ),
                PassportScreen(
                  apiService: widget.apiService,
                  onSelectPrompt: widget.onSelectPrompt,
                ),
                if (hasAdvancedAnalytics)
                  AnalyticsScreen(apiService: widget.apiService)
                else
                  _ProLockView(
                    title: tr('Analytics PRO — Analytique & Benchmarks ML'),
                    description: tr(
                        'Débloquez les courbes de tendance multi-provinces, l’analyse de volatilité, les benchmarks 70/30 et le profilage de marché complet.'),
                    onUnlock: widget.onRequestPro,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProLockView extends StatelessWidget {
  final String title;
  final String description;
  final VoidCallback? onUnlock;

  const _ProLockView({
    required this.title,
    required this.description,
    this.onUnlock,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: FDCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FDBadge(
                  label: tr('FONCTIONNALITÉ PRO'),
                  color: AppColors.blue,
                  backgroundColor: AppColors.blueSoft,
                ),
                const SizedBox(height: 12),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: AppText.title,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  description,
                  style: const TextStyle(
                    fontSize: AppText.bodyLarge,
                    color: AppColors.muted,
                    height: 1.45,
                  ),
                ),
                if (onUnlock != null) ...[
                  const SizedBox(height: 16),
                  FDPrimaryButton(
                    label: tr('Activer l’accès PRO'),
                    icon: Icons.workspace_premium_outlined,
                    onPressed: onUnlock,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Point d'entrée guidé reliant les outils sans mélanger leurs modèles financiers.
class _MarketWorkflowOverview extends StatelessWidget {
  final ValueChanged<int> onOpenTab;

  const _MarketWorkflowOverview({required this.onOpenTab});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Votre parcours de décision agricole'),
                      style: TextStyle(
                        fontSize: AppText.display,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('Partez des marchés et des prix, simulez votre besoin de financement, puis vérifiez la rentabilité de votre activité. Chaque résultat dépend des données disponibles et des hypothèses que vous renseignez.'),
                      style: TextStyle(
                        fontSize: AppText.body,
                        height: 1.45,
                        color: AppColors.muted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _WorkflowStep(
                      number: '1',
                      title: tr('Observer le marché'),
                      description: tr(
                          'Consultez les prix, les tendances, les prévisions et la couverture géographique avant de choisir une culture ou un marché.'),
                    ),
                    _WorkflowStep(
                      number: '2',
                      title: tr('Simuler un investissement commercial'),
                      description: tr(
                          'Évaluez un cycle d’achat, de stockage et de revente : capital mobilisable, transport, stockage, pertes et prix de sortie.'),
                    ),
                    _WorkflowStep(
                      number: '3',
                      title: tr('Calculer l’exploitation agricole'),
                      description: tr(
                          'Évaluez une parcelle et une campagne de production : superficie, rendement, intrants, main-d’œuvre, récolte et investissement initial.'),
                    ),
                    _WorkflowStep(
                      number: '4',
                      title: tr('Préparer le dossier de financement'),
                      description: tr(
                          'Examinez les besoins et les risques. Un prêt demandé n’est pas un prêt accordé ; les conditions de remboursement doivent être confirmées.'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 620;
                  final cards = <Widget>[
                    _WorkflowActionCard(
                      icon: Icons.query_stats_outlined,
                      title: tr('Marchés & prévisions'),
                      description: tr(
                          'Comparer les prix observés, les tendances et les prévisions disponibles.'),
                      actionLabel: tr('Explorer les marchés'),
                      onPressed: () => onOpenTab(1),
                    ),
                    _WorkflowActionCard(
                      icon: Icons.inventory_2_outlined,
                      title: tr('Investissement commercial'),
                      description: tr(
                          'Calculer la rentabilité d’un cycle d’achat, stockage et revente.'),
                      actionLabel: tr('Ouvrir le simulateur'),
                      onPressed: () => onOpenTab(4),
                    ),
                    _WorkflowActionCard(
                      icon: Icons.agriculture_outlined,
                      title: tr('Compte d’exploitation'),
                      description: tr(
                          'Évaluer les charges et les résultats d’une production agricole.'),
                      actionLabel: tr('Calculer l’exploitation'),
                      onPressed: () => onOpenTab(5),
                    ),
                    _WorkflowActionCard(
                      icon: Icons.account_balance_outlined,
                      title: tr('Crédit agricole'),
                      description: tr(
                          'Examiner les indicateurs de risque et les éléments du dossier.'),
                      actionLabel: tr('Consulter le crédit'),
                      onPressed: () => onOpenTab(6),
                    ),
                  ];
                  if (compact) {
                    return Column(
                      children: [
                        for (final card in cards) ...[
                          SizedBox(height: 154, child: card),
                          const SizedBox(height: 10),
                        ],
                      ],
                    );
                  }
                  return GridView.count(
                    crossAxisCount: 2,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 2.25,
                    children: cards,
                  );
                },
              ),
              const SizedBox(height: 4),
              Text(
                tr('Important : investissement commercial et compte d’exploitation agricole sont complémentaires, mais leurs coûts, revenus et indicateurs ne doivent pas être additionnés sans un plan de trésorerie consolidé.'),
                style: TextStyle(
                  fontSize: AppText.caption,
                  height: 1.4,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkflowStep extends StatelessWidget {
  final String number;
  final String title;
  final String description;

  const _WorkflowStep({
    required this.number,
    required this.title,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.blueSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              number,
              style: const TextStyle(
                fontSize: AppText.caption,
                fontWeight: FontWeight.w800,
                color: AppColors.blue,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: const TextStyle(
                    fontSize: AppText.caption,
                    height: 1.35,
                    color: AppColors.muted,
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

class _WorkflowActionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final String actionLabel;
  final VoidCallback onPressed;

  const _WorkflowActionCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.actionLabel,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: AppColors.blue),
          const SizedBox(height: 6),
          Text(
            title,
            style: const TextStyle(
              fontSize: AppText.body,
              fontWeight: FontWeight.w800,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: Text(
              description,
              style: const TextStyle(
                fontSize: AppText.caption,
                height: 1.35,
                color: AppColors.muted,
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onPressed,
              child: Text(actionLabel),
            ),
          ),
        ],
      ),
    );
  }
}
