import 'package:flutter/material.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../services/api_service.dart';
import 'agriculture_screen.dart';
import 'agronomist_pro_screen.dart';
import 'market_pro_screen.dart';

/// Hub unifié Agriculture & Agro PRO :
/// 1. Zones & Climat (12 pôles NASA POWER Agro + World Bank) — ouvert à tous
/// 2. Agronome PRO (diagnostic de terrain + PDF co-brandé) — PRO
/// 3. Marché & Crédit Agro (prévisions 4 cultures + arbitrage spatial + Credit Passport Agro + watchlists + CSV) — PRO
class AgroProScreen extends StatefulWidget {
  final ApiService apiService;
  final void Function(String prompt)? onAskAssistant;
  final void Function(String prompt, Map<String, dynamic> studyContext)?
      onAskAssistantWithContext;
  final VoidCallback? onRequestPro;
  final int initialTab;

  const AgroProScreen({
    super.key,
    required this.apiService,
    this.onAskAssistant,
    this.onAskAssistantWithContext,
    this.onRequestPro,
    this.initialTab = 0,
  });

  @override
  State<AgroProScreen> createState() => _AgroProScreenState();
}

class _AgroProScreenState extends State<AgroProScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  String? _activeRegion;

  @override
  void initState() {
    super.initState();
    final idx = widget.initialTab.clamp(0, 2);
    _tabController = TabController(length: 3, vsync: this, initialIndex: idx);
  }

  @override
  void didUpdateWidget(covariant AgroProScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      final idx = widget.initialTab.clamp(0, 2);
      if (_tabController.index != idx) {
        _tabController.animateTo(idx);
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasAgroPro = widget.apiService.can('agro_pro');
    final hasMarketPro = widget.apiService.can('watchlists');
    final displayName =
        widget.apiService.authUser?['display_name']?.toString().trim() ?? '';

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
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final titleBlock = Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: AppColors.greenSoft,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.eco_outlined,
                                color: AppColors.greenDark,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    hasAgroPro
                                        ? tr('Agriculture · Agro PRO')
                                        : tr('Agriculture'),
                                    style: const TextStyle(
                                      fontSize: AppText.title,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                  Text(
                                    hasAgroPro && displayName.isNotEmpty
                                        ? tr(
                                            'Zones, diagnostic terrain, arbitrage & crédit · {v1}',
                                            {
                                                'v1': displayName
                                              })
                                        : tr(
                                            'Climat, diagnostic terrain & crédit agricole'),
                                    style: const TextStyle(
                                      fontSize: AppText.caption,
                                      color: AppColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                        final badge = FDBadge(
                          label: hasAgroPro
                              ? tr('AGRO PRO ACTIF')
                              : tr('DONNÉES OUVERTES + PRO'),
                          color: AppColors.greenDark,
                          backgroundColor: AppColors.greenSoft,
                        );
                        if (constraints.maxWidth < 520) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              titleBlock,
                              const SizedBox(height: 8),
                              badge,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(child: titleBlock),
                            const SizedBox(width: 10),
                            badge,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      labelColor: AppColors.greenDark,
                      unselectedLabelColor: AppColors.muted,
                      indicatorColor: AppColors.greenDark,
                      labelStyle: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: AppText.bodyLarge,
                      ),
                      tabs: [
                        Tab(
                          icon: Icon(Icons.water_drop_outlined, size: 18),
                          text: tr('Zones & climat'),
                        ),
                        Tab(
                          icon: Icon(
                            hasAgroPro
                                ? Icons.science_outlined
                                : Icons.lock_outline_rounded,
                            size: 18,
                          ),
                          text: hasAgroPro
                              ? tr('Diagnostic terrain')
                              : tr('Diagnostic (PRO)'),
                        ),
                        Tab(
                          icon: Icon(
                            hasMarketPro
                                ? Icons.trending_up_rounded
                                : Icons.lock_outline_rounded,
                            size: 18,
                          ),
                          text: hasMarketPro
                              ? tr('Marchés & crédit')
                              : tr('Marchés & crédit (PRO)'),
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
                AgricultureScreen(
                  apiService: widget.apiService,
                  onAskAssistant: widget.onAskAssistant,
                  onOpenFieldDiagnosis: () => _tabController.animateTo(1),
                  onRegionSelected: (region) {
                    if (_activeRegion != region) {
                      setState(() => _activeRegion = region);
                    }
                  },
                  embedded: true,
                ),
                if (hasAgroPro)
                  AgronomistProScreen(
                    apiService: widget.apiService,
                    initialHub: _activeRegion,
                    onAskAssistant: widget.onAskAssistant,
                    embedded: true,
                  )
                else
                  _AgroProLockCard(onUnlock: widget.onRequestPro),
                if (hasMarketPro)
                  MarketProScreen(
                    apiService: widget.apiService,
                    embedded: true,
                    onAskAssistant: widget.onAskAssistant,
                    onAskAssistantWithContext: widget.onAskAssistantWithContext,
                  )
                else
                  _AgroProLockCard(
                    badge: tr('AGRO & MARCHÉ PRO'),
                    title: tr(
                        'Arbitrage spatial, suivi des marchés & dossiers financiers'),
                    description: tr(
                        'Accédez aux prévisions de prix par culture, au comparateur d’arbitrage inter-provinces, au Passeport Crédit Agro, aux alertes sur prix prévu et à l’export CSV.'),
                    ctaLabel: tr('Passer à PRO'),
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

class _AgroProLockCard extends StatelessWidget {
  final VoidCallback? onUnlock;
  final String? badge;
  final String? title;
  final String? description;
  final String? ctaLabel;

  const _AgroProLockCard({
    this.onUnlock,
    this.badge,
    this.title,
    this.description,
    this.ctaLabel,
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
                  label: badge ?? tr('AGRO PRO'),
                  color: AppColors.greenDark,
                  backgroundColor: AppColors.greenSoft,
                ),
                const SizedBox(height: 12),
                Text(
                  title ??
                      tr('Diagnostic terrain, parcelles & crédit agricole'),
                  style: const TextStyle(
                    fontSize: AppText.title,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  description ??
                      tr('Accédez à l’analyse agro-climatique par parcelle, à l’évaluation du risque cultural et au dossier de crédit agricole avec export PDF.'),
                  style: const TextStyle(
                    fontSize: AppText.bodyLarge,
                    color: AppColors.muted,
                    height: 1.45,
                  ),
                ),
                if (onUnlock != null) ...[
                  const SizedBox(height: 16),
                  FDPrimaryButton(
                    label: ctaLabel ?? tr('Passer à PRO'),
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
