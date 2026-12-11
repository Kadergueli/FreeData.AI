import 'package:flutter/material.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/error_text.dart';
import '../core/utils/formatters.dart';
import '../services/api_service.dart';

/// Vue transversale des trois mécanismes de surveillance existants.
/// Les règles et leurs sources restent indépendantes : cet écran ne fait que
/// les présenter ensemble et déléguer les actions aux API déjà en place.
class MarketAlertsCenterScreen extends StatefulWidget {
  final ApiService apiService;
  final VoidCallback? onRequestPro;

  const MarketAlertsCenterScreen({
    super.key,
    required this.apiService,
    this.onRequestPro,
  });

  @override
  State<MarketAlertsCenterScreen> createState() =>
      _MarketAlertsCenterScreenState();
}

class _MarketAlertsCenterScreenState extends State<MarketAlertsCenterScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  bool _loading = true;
  bool _refreshing = false;
  List<dynamic> _observedAlerts = const [];
  List<dynamic> _customRules = const [];
  List<dynamic> _forecastWatchlists = const [];
  String? _observedError;
  String? _customError;
  String? _watchlistError;
  final Set<String> _pendingActions = {};

  bool get _hasMarketIntel => widget.apiService.can('market_intel');
  bool get _hasWatchlists => widget.apiService.can('watchlists');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<Map<String, dynamic>> _safe(
    Future<dynamic> Function() request,
  ) async {
    try {
      return {'data': await request()};
    } catch (error) {
      return {'error': errText(error)};
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = _observedAlerts.isEmpty &&
          _customRules.isEmpty &&
          _forecastWatchlists.isEmpty;
      _refreshing = true;
    });

    final futures = <Future<Map<String, dynamic>>>[
      _safe(() => widget.apiService.getAlerts()),
      _hasMarketIntel
          ? _safe(() => widget.apiService.getMarketIntelAlerts())
          : Future.value(<String, dynamic>{'locked': true}),
      _hasWatchlists
          ? _safe(() => widget.apiService.getMarketProOverview())
          : Future.value(<String, dynamic>{'locked': true}),
    ];
    final results = await Future.wait(futures);
    if (!mounted) return;

    final observed = results[0];
    final custom = results[1];
    final watchlists = results[2];
    setState(() {
      // En cas d'échec d'une section, on garde les données déjà affichées.
      _observedError = observed['error']?.toString();
      if (_observedError == null) {
        _observedAlerts = (observed['data'] as List?) ?? const [];
      }
      _customError = _hasMarketIntel ? custom['error']?.toString() : null;
      if (_customError == null && _hasMarketIntel) {
        _customRules =
            ((custom['data'] as Map?)?['rules'] as List?) ?? const [];
      }
      _watchlistError = _hasWatchlists ? watchlists['error']?.toString() : null;
      if (_watchlistError == null && _hasWatchlists) {
        _forecastWatchlists =
            (((watchlists['data'] as Map?)?['watchlists']) as List?) ??
                const [];
      }
      _loading = false;
      _refreshing = false;
    });
  }

  Future<bool> _confirm(String title, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Supprimer')),
          ),
        ],
      ),
    );
    return ok == true && mounted;
  }

  Future<void> _runAction(
    String id,
    Future<void> Function() action, {
    String? confirmTitle,
    String? confirmMessage,
  }) async {
    if (_pendingActions.contains(id)) return;
    if (confirmTitle != null &&
        !await _confirm(confirmTitle, confirmMessage ?? '')) {
      return;
    }
    setState(() => _pendingActions.add(id));
    try {
      await action();
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Action impossible pour le moment : {v1}',
                  {'v1': errText(error)}),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _pendingActions.remove(id));
    }
  }

  Widget _section({
    required String title,
    required String description,
    required String summary,
    required List<Widget> children,
    String? error,
    bool locked = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: FDCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: AppText.heading,
                fontWeight: FontWeight.w800,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              description,
              style: const TextStyle(
                fontSize: AppText.caption,
                color: AppColors.muted,
              ),
            ),
            if (locked) ...[
              const SizedBox(height: 10),
              FDSoftNotice(
                icon: Icons.lock_outline_rounded,
                message: tr(
                    'Cette section fait partie de l’offre PRO. Activez PRO depuis Mon compte → Abonnement & Quotas pour surveiller vos prix.'),
              ),
              if (widget.onRequestPro != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FDSecondaryButton(
                    label: tr('Passer à PRO'),
                    icon: Icons.workspace_premium_outlined,
                    onPressed: widget.onRequestPro,
                  ),
                ),
              ],
            ] else if (error != null && children.isEmpty) ...[
              const SizedBox(height: 10),
              FDSoftNotice(
                message: tr(
                    'Cette section est momentanément indisponible. Vos autres informations restent consultables.'),
                onRetry: _load,
              ),
            ] else if (children.isEmpty) ...[
              const SizedBox(height: 10),
              Text(
                tr('Aucun élément pour le moment.'),
                style: TextStyle(
                  fontSize: AppText.body,
                  color: AppColors.muted,
                ),
              ),
            ] else ...[
              const SizedBox(height: 6),
              ExpansionTile(
                key: PageStorageKey<String>('market-alerts-$title'),
                initiallyExpanded: false,
                shape: const Border(),
                collapsedShape: const Border(),
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: Text(
                  summary,
                  style: const TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                children: children,
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                FDSoftNotice(
                  message: tr(
                      'Actualisation impossible pour le moment : les données ci-dessus peuvent ne pas être à jour.'),
                  onRetry: _load,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final observedRows = _observedAlerts.whereType<Map>().toList();
    final customRows = _customRules.whereType<Map>().toList();
    final watchRows = _forecastWatchlists.whereType<Map>().toList();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Surveillance des marchés'),
                  style: TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink),
                ),
              ),
              if (_refreshing)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  tooltip: tr('Actualiser'),
                  onPressed: _load,
                  icon: const Icon(Icons.refresh_rounded),
                ),
            ],
          ),
          Text(
            tr('Centralisez la surveillance des prix et vos alertes personnalisées.'),
            style: TextStyle(fontSize: AppText.body, color: AppColors.muted),
          ),
          const SizedBox(height: 14),
          _section(
            title: tr('Écarts de prix observés'),
            description: tr(
                'Détection automatique des écarts supérieurs au seuil choisi par défaut (15 %) entre le prix observé et le prix attendu.'),
            error: _observedError,
            summary: tr('Alertes de prix : {v1}', {'v1': observedRows.length}),
            children: observedRows
                .map((r) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.trending_up_rounded,
                          color: AppColors.warning),
                      title: Text(
                        '${r['market_name'] ?? tr('Marché')} · ${r['province'] ?? '—'}',
                      ),
                      subtitle: Text(
                        tr('{v1} · observé {v2} XAF/kg · attendu {v3} XAF/kg', {
                          'v1': r['commodity_std'] != null
                              ? commodityLabelFr(r['commodity_std'].toString())
                              : tr('Produit'),
                          'v2': (r['value'] ?? r['last_observed_price']) is num
                              ? formatXaf((r['value'] ??
                                  r['last_observed_price']) as num)
                              : (r['value'] ?? r['last_observed_price'] ?? '—'),
                          'v3': r['predicted_price'] is num
                              ? formatXaf(r['predicted_price'] as num)
                              : (r['predicted_price'] ?? '—')
                        }),
                      ),
                      trailing: Text(
                        '${r['deviation_pct'] ?? '—'}%',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, color: AppColors.ink),
                      ),
                    ))
                .toList(),
          ),
          _section(
            title: tr('Règles personnalisées · prix observés'),
            description: tr(
                'Règles créées dans Intelligence : seuil, variation, écart médian ou nouvelle donnée. Elles sont évaluées sur l’historique observé.'),
            locked: !_hasMarketIntel,
            error: _hasMarketIntel ? _customError : null,
            summary: tr('Règles : {v1} · alertes déclenchées : {v2}', {
              'v1': customRows.length,
              'v2': customRows.where((r) => r['triggered'] == true).length,
            }),
            children: customRows.map((r) {
              final id = r['rule_id']?.toString() ?? '';
              final isNewData = r['kind'] == 'new_data';
              final triggered = r['triggered'] == true;
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  triggered
                      ? Icons.notifications_active_rounded
                      : Icons.notifications_none_rounded,
                  color: triggered ? AppColors.warning : AppColors.muted,
                ),
                title: Text(
                  r['message']?.toString() ?? tr('Règle de surveillance'),
                ),
                subtitle: Text(
                  tr('Prix observé · {v1} · {v2}', {
                    'v1': r['as_of'] ?? tr('date inconnue'),
                    'v2': triggered ? tr('Déclenchée') : tr('En attente')
                  }),
                ),
                trailing: Wrap(
                  spacing: 0,
                  children: [
                    if (triggered && isNewData)
                      IconButton(
                        tooltip: tr('Marquer comme lu'),
                        onPressed: _pendingActions.contains(id)
                            ? null
                            : () => _runAction(
                                  id,
                                  () => widget.apiService.ackMarketIntelAlert(
                                    id,
                                  ),
                                ),
                        icon: const Icon(Icons.done_rounded),
                      ),
                    IconButton(
                      tooltip: tr('Supprimer la règle'),
                      onPressed: id.isEmpty || _pendingActions.contains(id)
                          ? null
                          : () => _runAction(
                                id,
                                () => widget.apiService.deleteMarketIntelAlert(
                                  id,
                                ),
                                confirmTitle: tr('Supprimer cette règle ?'),
                                confirmMessage: tr(
                                    'La règle ne sera plus évaluée. Vous pourrez en créer une nouvelle depuis Intelligence.'),
                              ),
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
          _section(
            title: tr('Alertes sur prix prévu'),
            description: tr(
                'Seuils comparés au prix prévu (ou au dernier prix observé à défaut).'),
            locked: !_hasWatchlists,
            error: _hasWatchlists ? _watchlistError : null,
            summary: tr('Seuils : {v1} · alertes déclenchées : {v2}', {
              'v1': watchRows.length,
              'v2': watchRows.where((r) => r['triggered'] == true).length,
            }),
            children: watchRows.map((r) {
              final id = r['watch_id']?.toString() ?? '';
              final triggered = r['triggered'] == true;
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  triggered
                      ? Icons.notifications_active_rounded
                      : Icons.notifications_none_rounded,
                  color: triggered ? AppColors.warning : AppColors.muted,
                ),
                title: Text(
                  '${r['label_fr'] ?? r['commodity_std'] ?? tr('Culture')} '
                  '${r['direction'] == 'above' ? '≥' : '≤'} '
                  '${r['threshold_xaf_kg'] ?? '—'} XAF/kg',
                ),
                subtitle: Text(
                  tr('Prévision : {v1} XAF/kg · {v2} · {v3}', {
                    'v1': r['predicted_xaf_kg'] ?? '—',
                    'v2': r['province']?.toString().isNotEmpty == true
                        ? r['province']
                        : tr('Toutes provinces'),
                    'v3': triggered
                        ? tr('Seuil atteint')
                        : tr('Sous surveillance')
                  }),
                ),
                trailing: IconButton(
                  tooltip: tr('Supprimer l’alerte'),
                  onPressed: id.isEmpty || _pendingActions.contains(id)
                      ? null
                      : () => _runAction(
                            id,
                            () => widget.apiService.deleteMarketWatchlist(id),
                            confirmTitle: tr('Supprimer cette alerte ?'),
                            confirmMessage: tr(
                                'Le seuil ne sera plus surveillé. Cette action est définitive.'),
                          ),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
