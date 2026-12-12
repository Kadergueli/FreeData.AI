import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../services/api_service.dart';
import 'ml_benchmark_studio.dart';
import '../core/utils/error_text.dart';

part 'admin_actions.dart';

class AdminScreen extends StatefulWidget {
  final ApiService apiService;

  const AdminScreen({super.key, required this.apiService});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  final _tokenCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  Map<String, dynamic>? _adminMe;
  Map<String, dynamic>? _overview;
  List<Map<String, dynamic>> _users = const [];
  List<Map<String, dynamic>> _tickets = const [];
  List<Map<String, dynamic>> _paymentRequests = const [];
  List<Map<String, dynamic>> _proKeys = const [];
  List<Map<String, dynamic>> _agroProfiles = const [];
  String _agroFilter = 'all';
  int _tab =
      0; // 0: Système, 1: Utilisateurs, 2: Support, 3: Paiements, 4: Centre IA, 5: Agronomes
  bool _loading = false;
  bool _probing = false;
  String? _error;
  String? _paymentRequestsError;
  String? _proKeysError;
  String? _agroProfilesError;

  String get _token => _tokenCtrl.text.trim();

  Set<String> get _permissions {
    final raw = _adminMe?['permissions'];
    if (raw is List) return raw.map((e) => e.toString()).toSet();
    return const {};
  }

  bool _hasPerm(String perm) => _permissions.contains(perm);

  Future<void> _loadAll() async {
    if (_token.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final me = await widget.apiService.getAdminMe(_token);
      final perms = me['permissions'] is List
          ? (me['permissions'] as List).map((e) => e.toString()).toSet()
          : const <String>{};
      final results = await Future.wait([
        widget.apiService.getAdminOverview(_token),
        widget.apiService.getAdminUsers(_token, search: _searchCtrl.text),
        widget.apiService.getAdminSupportTickets(_token),
      ]);
      List<Map<String, dynamic>> payReqs = const [];
      List<Map<String, dynamic>> proKeys = const [];
      List<Map<String, dynamic>> agroProfiles = const [];
      String? paymentRequestsError;
      String? proKeysError;
      String? agroProfilesError;
      if (perms.contains('manage_subscriptions')) {
        final billingRes = await Future.wait<List<Map<String, dynamic>>>([
          widget.apiService
              .getAdminPaymentRequests(_token)
              .catchError((Object error) {
            paymentRequestsError = errText(error);
            return const <Map<String, dynamic>>[];
          }),
          widget.apiService.listAdminProKeys(_token).catchError((Object error) {
            proKeysError = errText(error);
            return const <Map<String, dynamic>>[];
          }),
          widget.apiService
              .getAdminAgroProfiles(_token)
              .catchError((Object error) {
            agroProfilesError = errText(error);
            return _agroProfiles;
          }),
        ]);
        payReqs = billingRes[0];
        proKeys = billingRes[1];
        agroProfiles = billingRes[2];
      }
      if (!mounted) return;
      setState(() {
        _adminMe = me;
        _overview = results[0] as Map<String, dynamic>;
        _users = results[1] as List<Map<String, dynamic>>;
        _tickets = results[2] as List<Map<String, dynamic>>;
        _paymentRequests = payReqs;
        _proKeys = proKeys;
        _agroProfiles = agroProfiles;
        _paymentRequestsError = paymentRequestsError;
        _proKeysError = proKeysError;
        _agroProfilesError = agroProfilesError;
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

  Future<void> _loadUsersOnly() async {
    if (_token.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final users = await widget.apiService
          .getAdminUsers(_token, search: _searchCtrl.text);
      if (!mounted) return;
      setState(() {
        _users = users;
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

  Widget _sectionLoadWarning(String message) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: AppColors.orangeSoft,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.orangeBorder),
        ),
        child: Row(
          children: [
            const Icon(Icons.warning_amber_rounded,
                size: 18, color: AppColors.warning),
            const SizedBox(width: 8),
            Expanded(
              child: Text(message,
                  style: const TextStyle(
                      fontSize: AppText.body, color: AppColors.ink)),
            ),
            IconButton(
              tooltip: tr('Réessayer'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              onPressed: _loadAll,
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Widget _kpiPill(String label, String value, {Color color = AppColors.ink}) {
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
    final health = _overview?['api_health'] as Map? ?? {};
    final metrics = _overview?['api_metrics'] as Map? ?? {};
    final usersSum = _overview?['users_summary'] as Map? ?? {};
    final datasets = (_overview?['datasets'] as List? ?? []).cast<Map>();
    final audits = (_overview?['recent_audit_logs'] as List? ?? []).cast<Map>();
    final modelFlags = (_overview?['model_flags'] as Map? ?? {});

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
          title: Text(tr('Console Administration FreeData.AI'),
              style: TextStyle(fontWeight: FontWeight.w700))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FDCard(
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _tokenCtrl,
                    obscureText: true,
                    onSubmitted: (_) => _loadAll(),
                    decoration: InputDecoration(
                      labelText: tr('Jeton Administrateur (X-Admin-Token)'),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FDPrimaryButton(
                  label: tr('Charger'),
                  icon: Icons.lock_open_rounded,
                  onPressed: _loading ? null : _loadAll,
                ),
              ],
            ),
          ),
          if (_loading) ...[
            const SizedBox(height: 16),
            const Center(child: CircularProgressIndicator())
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            FDCard(
                child: Text(_error!,
                    style: const TextStyle(color: AppColors.danger))),
          ],
          if (_overview != null) ...[
            if (_adminMe != null) ...[
              const SizedBox(height: 12),
              FDCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    const Icon(Icons.verified_user_outlined,
                        size: 18, color: AppColors.blue),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr('Connecté : {v1} · Rôle : {v2}', {
                          'v1': _adminMe!['actor'],
                          'v2': _adminMe!['role']
                        }),
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, color: AppColors.ink),
                      ),
                    ),
                    if (!_hasPerm('manage_users') && !_hasPerm('manage_system'))
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.canvasSoft,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(tr('Lecture seule'),
                            style: TextStyle(
                                fontSize: AppText.caption,
                                color: AppColors.muted,
                                fontWeight: FontWeight.w600)),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: Text(tr('Système & IA')),
                  selected: _tab == 0,
                  onSelected: (_) => setState(() => _tab = 0),
                ),
                ChoiceChip(
                  label: Text(tr('Centre IA')),
                  selected: _tab == 4,
                  onSelected: (_) => setState(() => _tab = 4),
                ),
                ChoiceChip(
                  label: Text(tr('Utilisateurs ({v1})', {'v1': _users.length})),
                  selected: _tab == 1,
                  onSelected: (_) => setState(() => _tab = 1),
                ),
                ChoiceChip(
                  label: Text(
                      tr('Tickets Support ({v1})', {'v1': _tickets.length})),
                  selected: _tab == 2,
                  onSelected: (_) => setState(() => _tab = 2),
                ),
                if (_hasPerm('manage_subscriptions')) ...[
                  ChoiceChip(
                    label: Text(
                      tr('Paiements ({v1})', {
                        'v1': _paymentRequests
                            .where((r) => r['status'] == 'pending')
                            .length
                      }),
                    ),
                    selected: _tab == 3,
                    onSelected: (_) => setState(() => _tab = 3),
                  ),
                  ChoiceChip(
                    label: Text(
                      tr('Agronomes ({v1})', {
                        'v1': _agroProfiles
                            .where((p) => p['status'] == 'pending')
                            .length
                      }),
                    ),
                    selected: _tab == 5,
                    onSelected: (_) => setState(() => _tab = 5),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            if (_tab == 0) ...[
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Santé & Opérations'),
                        style: TextStyle(
                            fontSize: AppText.heading,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _kpiPill(tr('Statut API'),
                            '${health['status']} (v${health['version']})',
                            color: AppColors.green),
                        _kpiPill(
                            tr('Requêtes'), '${metrics['total_requests'] ?? 0}',
                            color: AppColors.blue),
                        _kpiPill(
                            tr('Erreurs 5xx'), '${metrics['error_5xx'] ?? 0}',
                            color: (metrics['error_5xx'] ?? 0) == 0
                                ? AppColors.green
                                : AppColors.danger),
                        _kpiPill(tr('Latence moy.'),
                            '${metrics['avg_latency_ms'] ?? 0} ms'),
                        _kpiPill(tr('Utilisateurs'),
                            '${usersSum['total_known_users'] ?? 0}'),
                        if ((metrics['document_indexing_requests'] ?? 0) > 0)
                          _kpiPill(tr('Indexations docs'),
                              '${metrics['document_indexing_requests']}'),
                        if (_overview!['deployment_info'] is Map)
                          _kpiPill(
                            tr('Environnement'),
                            '${(_overview!['deployment_info'] as Map)['environment'] ?? '—'}'
                            '${(_overview!['deployment_info'] as Map)['git_commit'] != null ? ' (${(_overview!['deployment_info'] as Map)['git_commit']})' : ''}',
                            color: AppColors.blue,
                          ),
                        if (_overview!['storage_summary'] is Map)
                          _kpiPill(
                            tr('Persistance DB'),
                            '${(_overview!['storage_summary'] as Map)['persistence_backend'] ?? '—'}',
                          ),
                        if (_overview!['background_jobs_summary'] is Map)
                          _kpiPill(
                            tr('Jobs PDF'),
                            tr('{v1} suivis', {
                              'v1': (_overview!['background_jobs_summary']
                                      as Map)['total_tracked_jobs'] ??
                                  0
                            }),
                          ),
                      ],
                    ),
                    if (metrics['error_categories'] is Map) ...[
                      const SizedBox(height: 10),
                      Builder(builder: (_) {
                        final cats = metrics['error_categories'] as Map;
                        final nonZero = cats.entries
                            .where(
                                (e) => (e.value is num) && (e.value as num) > 0)
                            .toList();
                        if (nonZero.isEmpty) return const SizedBox.shrink();
                        return Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: nonZero
                              .map((e) => _kpiPill(
                                    tr('Err: {v1}', {'v1': e.key}),
                                    '${e.value}',
                                    color: AppColors.danger,
                                  ))
                              .toList(),
                        );
                      }),
                    ],
                    if (metrics['recent_errors'] is List &&
                        (metrics['recent_errors'] as List).isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(tr('Erreurs récentes (IDs de corrélation)'),
                          style: TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w600,
                              color: AppColors.muted)),
                      const SizedBox(height: 4),
                      ...(metrics['recent_errors'] as List)
                          .reversed
                          .take(5)
                          .map((raw) {
                        final err = raw is Map ? raw : const {};
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(
                            '${err['status_code'] ?? ''} [${err['category'] ?? 'error'}] '
                            '${err['path'] ?? ''} · req=${err['request_id'] ?? '—'}',
                            style: const TextStyle(
                                fontSize: AppText.caption,
                                color: AppColors.danger),
                          ),
                        );
                      }),
                    ],
                    if (_hasPerm('manage_system')) ...[
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FDSecondaryButton(
                            label: tr('Rafraîchir données Gold'),
                            icon: Icons.refresh_rounded,
                            onPressed: () => _runAction(
                                () =>
                                    widget.apiService.refreshAdminData(_token),
                                tr('Données Gold rechargées.')),
                          ),
                          FDSecondaryButton(
                            label: tr('Sauvegarde SQLite'),
                            icon: Icons.backup_outlined,
                            onPressed: () => _runAction(
                                () => widget.apiService
                                    .triggerAdminBackup(_token),
                                tr('Sauvegarde exécutée.')),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (_overview!['operational_warnings'] is List &&
                  (_overview!['operational_warnings'] as List).isNotEmpty) ...[
                const SizedBox(height: 12),
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Alertes opérationnelles'),
                          style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.danger)),
                      const SizedBox(height: 8),
                      ...(_overview!['operational_warnings'] as List).map((w) {
                        final item = w is Map ? w : const {};
                        final sev = (item['severity'] ?? 'warning')
                            .toString()
                            .toUpperCase();
                        final isError = sev == 'HIGH' ||
                            sev == 'ERROR' ||
                            sev == 'CRITICAL';
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                isError
                                    ? Icons.error_outline_rounded
                                    : Icons.warning_amber_rounded,
                                size: 18,
                                color: isError
                                    ? AppColors.danger
                                    : Colors.orange.shade800,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '[${item['code'] ?? 'ALERT'}] ${item['message'] ?? ''}',
                                  style: TextStyle(
                                    fontSize: AppText.body,
                                    color: isError
                                        ? AppColors.danger
                                        : AppColors.ink,
                                  ),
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
              if (_overview!['providers_health'] is Map ||
                  _overview!['data_freshness'] is Map) ...[
                const SizedBox(height: 12),
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(tr('Santé IA (Groq / Jina) & Services'),
                              style: TextStyle(
                                  fontSize: AppText.heading,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink)),
                          FDSecondaryButton(
                            label: _probing
                                ? tr('Test en cours...')
                                : tr('Tester connectivité'),
                            icon: Icons.network_check_rounded,
                            onPressed: _probing ? null : _runLiveProbe,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Builder(builder: (_) {
                        final ph = _overview!['providers_health'] is Map
                            ? _overview!['providers_health'] as Map
                            : const {};
                        final services = ph['services'] is Map
                            ? ph['services'] as Map
                            : const {};
                        final df = _overview!['data_freshness'] is Map
                            ? _overview!['data_freshness'] as Map
                            : const {};
                        String svcStatus(
                            String key, String legacyKey, String fallback) {
                          return (services[key] ?? ph[legacyKey] ?? fallback)
                              .toString()
                              .toUpperCase();
                        }

                        final supa = svcStatus(
                            'supabase',
                            'supabase_status',
                            ph['supabase_pg_active'] == true
                                ? 'CONFIGURED'
                                : 'NOT_CONFIGURED');
                        final groq = svcStatus(
                            'groq',
                            'groq_status',
                            ph['groq_llm_configured'] == true
                                ? 'CONFIGURED'
                                : 'NOT_CONFIGURED');
                        final jina = svcStatus(
                            'jina',
                            'jina_status',
                            ph['jina_embed_configured'] == true
                                ? 'CONFIGURED'
                                : 'NOT_CONFIGURED');
                        final ml = svcStatus(
                            'ml_engine', 'ml_engine_status', 'CONNECTED');
                        final rag = svcStatus(
                            'rag_engine', 'rag_engine_status', 'CONNECTED');
                        final idx = svcStatus('document_indexing',
                            'document_indexing_status', 'DEGRADED');
                        final bg = svcStatus('background_jobs',
                            'background_jobs_status', 'CONNECTED');
                        final checkedAt = ph['checked_at_utc']?.toString();
                        final isLive = ph['live_probe_executed'] == true;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (checkedAt != null && checkedAt.isNotEmpty) ...[
                              Text(
                                tr('Dernier contrôle : {v1} ({v2})', {
                                  'v1': checkedAt,
                                  'v2': isLive
                                      ? tr('Sonde active')
                                      : tr('État passif')
                                }),
                                style: const TextStyle(
                                    fontSize: AppText.caption,
                                    color: AppColors.muted),
                              ),
                              const SizedBox(height: 8),
                            ],
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _kpiPill('Supabase PG', supa,
                                    color: _statusColor(supa)),
                                _kpiPill('Groq LLM', groq,
                                    color: _statusColor(groq)),
                                _kpiPill('Jina Embed', jina,
                                    color: _statusColor(jina)),
                                _kpiPill(tr('Moteur ML'), ml,
                                    color: _statusColor(ml)),
                                _kpiPill(tr('Moteur RAG'), rag,
                                    color: _statusColor(rag)),
                                _kpiPill(tr('Indexation Docs'), idx,
                                    color: _statusColor(idx)),
                                _kpiPill(tr('Tâches arrière-plan'), bg,
                                    color: _statusColor(bg)),
                                _kpiPill(
                                  tr('Dernier mois'),
                                  '${df['latest_observation_month'] ?? '—'} (${df['freshness_status'] ?? '—'})',
                                  color: _statusColor(
                                      (df['freshness_status'] ?? '')
                                          .toString()),
                                ),
                              ],
                            ),
                          ],
                        );
                      }),
                    ],
                  ),
                ),
              ],
              if (_overview!['domains_summary'] is Map ||
                  _overview!['ml_registry_summary'] is Map) ...[
                const SizedBox(height: 12),
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Centre de contrôle IA (Domaines & Registre ML)'),
                          style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 8),
                      Builder(builder: (_) {
                        final ds = _overview!['domains_summary'] is Map
                            ? _overview!['domains_summary'] as Map
                            : const {};
                        final ms = _overview!['ml_registry_summary'] is Map
                            ? _overview!['ml_registry_summary'] as Map
                            : const {};
                        final byDep = ms['by_deployment_status'] is Map
                            ? ms['by_deployment_status'] as Map
                            : const {};
                        final mlModels =
                            (_overview!['ml_models'] as List? ?? [])
                                .cast<Map>();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _kpiPill(
                                  tr('Domaines actifs'),
                                  '${ds['active_domains'] ?? 0} / ${ds['total_domains'] ?? 0}',
                                  color: AppColors.blue,
                                ),
                                _kpiPill(
                                  tr('Modèles ML enregistrés'),
                                  '${ms['total_registered_models'] ?? mlModels.length}',
                                ),
                                _kpiPill(
                                  tr('Déployés'),
                                  '${byDep['DEPLOYED'] ?? 0}',
                                  color: AppColors.green,
                                ),
                                _kpiPill(
                                  tr('Exécutions ML'),
                                  '${ms['total_executions'] ?? 0}',
                                ),
                                _kpiPill(
                                  tr('Échecs ML'),
                                  '${ms['total_failures'] ?? 0}',
                                  color: (ms['total_failures'] ?? 0) == 0
                                      ? AppColors.green
                                      : AppColors.danger,
                                ),
                              ],
                            ),
                            if (mlModels.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              ...mlModels.take(8).map((m) {
                                final st =
                                    (m['lifecycle_status'] ?? 'REGISTERED')
                                        .toString();
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    '${m['model_id'] ?? m['name']} v${m['version'] ?? 1} (${m['algorithm'] ?? '—'})',
                                    style: const TextStyle(
                                        fontSize: AppText.body,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  subtitle: Text(
                                    tr(
                                        'Domaine : {v1} · Tâche : {v2} · Dataset : {v3}',
                                        {
                                          'v1': m['domain'] ?? '—',
                                          'v2': m['task_type'] ?? '—',
                                          'v3': m['training_dataset_ref'] ?? '—'
                                        }),
                                    style: const TextStyle(
                                        fontSize: AppText.caption),
                                  ),
                                  trailing: Text(
                                    st,
                                    style: TextStyle(
                                      fontSize: AppText.caption,
                                      fontWeight: FontWeight.w700,
                                      color: _statusColor(
                                          st == 'DEPLOYED' ? 'CONNECTED' : st),
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ],
                        );
                      }),
                    ],
                  ),
                ),
              ],
              if (modelFlags.isNotEmpty) ...[
                const SizedBox(height: 12),
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Profils Modèles IA'),
                          style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 6),
                      ...modelFlags.entries.map((e) {
                        final enabled = e.value == true;
                        return SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(e.key,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          value: enabled,
                          onChanged: _hasPerm('manage_models')
                              ? (v) => _runAction(
                                    () => widget.apiService
                                        .toggleAdminModel(_token, e.key, v),
                                    tr('Profil {v1} {v2}.', {
                                      'v1': e.key,
                                      'v2': v ? tr('activé') : tr('désactivé')
                                    }),
                                    confirmTitle: v
                                        ? tr('Activer le profil {v1} ?',
                                            {'v1': e.key})
                                        : tr('Désactiver le profil {v1} ?',
                                            {'v1': e.key}),
                                    confirmMessage: v
                                        ? tr(
                                            'Ce profil sera utilisé pour les prochaines prévisions.')
                                        : tr(
                                            'Ce profil ne sera plus utilisé pour les prévisions. Les utilisateurs verront d\'autres modèles ou une prévision indisponible.'),
                                    confirmLabel:
                                        v ? tr('Activer') : tr('Désactiver'),
                                    confirmDanger: !v,
                                  )
                              : null,
                        );
                      }),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Jeux de données & Licences'),
                        style: TextStyle(
                            fontSize: AppText.heading,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 6),
                    ...datasets.map((d) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(d['dataset_id'].toString(),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(tr('{v1} · Statut : {v2}', {
                            'v1': d['license_category'],
                            'v2': d['publication_status']
                          })),
                        )),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Journal d’audit récent'),
                        style: TextStyle(
                            fontSize: AppText.heading,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 6),
                    if (audits.isEmpty)
                      Text(tr('Aucune action enregistrée.'),
                          style: TextStyle(color: AppColors.muted))
                    else
                      ...audits.take(10).map((a) => ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('${a['action']} (${a['resource_id']})'),
                            subtitle: Text(
                                '${a['actor']} [${a['actor_role']}] · ${a['created_at']}'),
                          )),
                  ],
                ),
              ),
            ],
            if (_tab == 4) ...[
              MLBenchmarkStudio(
                apiService: widget.apiService,
                adminToken: _token,
                overview: _overview!,
                canManageModels: _hasPerm('manage_models'),
                onRefreshOverview: _loadAll,
                onCompareModel: _showModelCompareDialog,
                statusColor: _statusColor,
              ),
            ],
            if (_tab == 1) ...[
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchCtrl,
                            onSubmitted: (_) => _loadUsersOnly(),
                            decoration: InputDecoration(
                                labelText: tr('Rechercher un utilisateur')),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FDSecondaryButton(
                            label: tr('Filtrer'),
                            icon: Icons.search_rounded,
                            onPressed: _loadUsersOnly),
                        if (_hasPerm('manage_subscriptions')) ...[
                          const SizedBox(width: 8),
                          FDPrimaryButton(
                            label: tr('Activer plan'),
                            icon: Icons.workspace_premium_outlined,
                            onPressed: () => _showActivatePlanDialog(),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_users.isEmpty)
                      Text(tr('Aucun utilisateur enregistré pour le moment.'),
                          style: TextStyle(color: AppColors.muted))
                    else
                      ..._users.map((u) {
                        final uid = u['user_id'].toString();
                        final email = u['email']?.toString().trim() ?? '';
                        final displayName =
                            u['display_name']?.toString().trim() ?? '';
                        final status =
                            (u['account_status'] ?? u['status'])?.toString() ??
                                'active';
                        final suspended = status == 'suspended';
                        final titleText = email.isNotEmpty
                            ? (displayName.isNotEmpty
                                ? '$displayName · $email ($uid)'
                                : '$email ($uid)')
                            : uid;
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(titleText,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(tr(
                              'Plan : {v1} · Statut : {v2} · Rôle : {v3}', {
                            'v1': u['plan_id'],
                            'v2': status,
                            'v3': u['role']
                          })),
                          trailing: (_hasPerm('manage_subscriptions') ||
                                  _hasPerm('manage_users'))
                              ? Wrap(
                                  spacing: 6,
                                  children: [
                                    if (_hasPerm('manage_subscriptions'))
                                      TextButton(
                                        onPressed: () =>
                                            _showActivatePlanDialog(
                                                prefillUserId: uid),
                                        child: Text(tr('Plan')),
                                      ),
                                    if (_hasPerm('manage_users'))
                                      TextButton(
                                        onPressed: () => _runAction(
                                          () => widget.apiService
                                              .setAdminUserStatus(
                                                  _token,
                                                  uid,
                                                  suspended
                                                      ? 'active'
                                                      : 'suspended'),
                                          suspended
                                              ? tr('Utilisateur réactivé.')
                                              : tr('Utilisateur suspendu.'),
                                          confirmTitle: suspended
                                              ? tr(
                                                  'Réactiver cet utilisateur ?')
                                              : tr(
                                                  'Suspendre cet utilisateur ?'),
                                          confirmMessage: suspended
                                              ? tr(
                                                  '{v1} retrouvera l\'accès à son compte.',
                                                  {
                                                      'v1': titleText
                                                    })
                                              : tr(
                                                  '{v1} ne pourra plus se connecter ni utiliser la plateforme tant qu\'il n\'est pas réactivé.',
                                                  {'v1': titleText}),
                                          confirmLabel: suspended
                                              ? tr('Réactiver')
                                              : tr('Suspendre'),
                                          confirmDanger: !suspended,
                                        ),
                                        child: Text(
                                            suspended
                                                ? tr('Réactiver')
                                                : tr('Suspendre'),
                                            style: TextStyle(
                                                color: suspended
                                                    ? AppColors.green
                                                    : AppColors.danger)),
                                      ),
                                  ],
                                )
                              : null,
                        );
                      }),
                  ],
                ),
              ),
            ],
            if (_tab == 2) ...[
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Tickets Support Utilisateurs'),
                        style: TextStyle(
                            fontSize: AppText.heading,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 8),
                    if (_tickets.isEmpty)
                      Text(tr('Aucun ticket support.'),
                          style: TextStyle(color: AppColors.muted))
                    else
                      ..._tickets.map((t) {
                        final tid = t['ticket_id'].toString();
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${t['subject']} (${t['category']})',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                              'De : ${t['owner_id']} · Statut : ${t['status']} · Priorité : ${t['priority']}\n${t['description']}'),
                          trailing: _hasPerm('manage_users')
                              ? PopupMenuButton<String>(
                                  onSelected: (s) => _runAction(
                                    () => widget.apiService
                                        .updateAdminTicketStatus(
                                            _token, tid, s),
                                    tr('Ticket passé à {v1}.', {'v1': s}),
                                  ),
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                        value: 'in_progress',
                                        child: Text(tr('En cours'))),
                                    PopupMenuItem(
                                        value: 'resolved',
                                        child: Text(tr('Résolu'))),
                                    PopupMenuItem(
                                        value: 'closed',
                                        child: Text(tr('Fermé'))),
                                  ],
                                )
                              : null,
                        );
                      }),
                  ],
                ),
              ),
            ],
            if (_tab == 3 && _hasPerm('manage_subscriptions')) ...[
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('Clés d’activation PRO uniques (1 clé = 1 compte)'),
                            style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        FDPrimaryButton(
                          label: tr('Générer une clé'),
                          icon: Icons.vpn_key_outlined,
                          onPressed: _generateProKeyDialog,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_proKeysError != null)
                      _sectionLoadWarning(tr(
                          'Impossible de charger les clés PRO : {v1}',
                          {'v1': _proKeysError})),
                    if (_proKeysError == null && _proKeys.isEmpty)
                      Text(
                        tr('Aucune clé d’activation unique générée pour le moment.'),
                        style: TextStyle(color: AppColors.muted),
                      )
                    else if (_proKeysError == null)
                      ..._proKeys.map((k) {
                        final keyId = k['key_id']?.toString() ?? '';
                        final prefix = k['key_prefix']?.toString() ?? keyId;
                        final status = k['status']?.toString() ?? 'unused';
                        final days = k['duration_days'] ?? 30;
                        final isUnused = status == 'unused';
                        final statusLabel = status == 'redeemed'
                            ? tr('Utilisée')
                            : (status == 'revoked'
                                ? tr('Révoquée')
                                : tr('Disponible'));
                        final statusColor = status == 'redeemed'
                            ? AppColors.greenDark
                            : (status == 'revoked'
                                ? AppColors.danger
                                : AppColors.blue);
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '$prefix… · $days j',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            tr('ID : {v1} · Statut : {v2}{v3}{v4}', {
                              'v1': keyId,
                              'v2': statusLabel,
                              'v3': (k['redeemed_by_user_id']
                                          ?.toString()
                                          .isNotEmpty ??
                                      false)
                                  ? tr(' · Compte : {v1}',
                                      {'v1': k['redeemed_by_user_id']})
                                  : '',
                              'v4': (k['note']?.toString().isNotEmpty ?? false)
                                  ? '\nNote : ${k['note']}'
                                  : ''
                            }),
                          ),
                          trailing: isUnused
                              ? TextButton(
                                  onPressed: () => _runAction(
                                    () => widget.apiService
                                        .revokeAdminProKey(_token, keyId),
                                    tr('Clé PRO révoquée.'),
                                    confirmTitle: tr('Révoquer la clé {v1} ?',
                                        {'v1': prefix}),
                                    confirmMessage: tr(
                                        'Cette clé ne pourra plus être activée. Action définitive.'),
                                    confirmLabel: tr('Révoquer'),
                                    confirmDanger: true,
                                  ),
                                  child: Text(
                                    tr('Révoquer'),
                                    style: TextStyle(color: AppColors.danger),
                                  ),
                                )
                              : Text(
                                  statusLabel,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: statusColor,
                                  ),
                                ),
                        );
                      }),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Demandes de paiement PRO (Mobile Money / Virement)'),
                      style: TextStyle(
                          fontSize: AppText.heading,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink),
                    ),
                    const SizedBox(height: 8),
                    if (_paymentRequestsError != null)
                      _sectionLoadWarning(tr(
                          'Impossible de charger les demandes de paiement : {v1}',
                          {'v1': _paymentRequestsError})),
                    if (_paymentRequestsError == null &&
                        _paymentRequests.isEmpty)
                      Text(tr('Aucune demande de paiement enregistrée.'),
                          style: TextStyle(color: AppColors.muted))
                    else if (_paymentRequestsError == null)
                      ..._paymentRequests.map((r) {
                        final reqId = r['request_id'].toString();
                        final status = r['status']?.toString() ?? 'pending';
                        final isPending = status == 'pending';
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            tr('{v1} · {v2} XAF · Réf. {v3}', {
                              'v1': r['provider'],
                              'v2': r['amount_xaf'] ?? 0,
                              'v3': r['transaction_ref']
                            }),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            tr(
                                'Utilisateur : {v1} · Payeur : {v2} · Statut : {v3}{v4}',
                                {
                                  'v1': r['user_id'],
                                  'v2': r['phone_or_ref'],
                                  'v3': status,
                                  'v4': (r['note']?.toString().isNotEmpty ??
                                          false)
                                      ? '\nNote : ${r['note']}'
                                      : ''
                                }),
                          ),
                          trailing: isPending
                              ? Wrap(
                                  spacing: 6,
                                  children: [
                                    TextButton(
                                      onPressed: () => _approvePayment(r),
                                      child: Text(tr('Approuver'),
                                          style: TextStyle(
                                              color: AppColors.green)),
                                    ),
                                    TextButton(
                                      onPressed: () => _runAction(
                                        () => widget.apiService
                                            .reviewAdminPaymentRequest(
                                          _token,
                                          reqId,
                                          decision: 'rejected',
                                        ),
                                        tr('Demande de paiement refusée.'),
                                        confirmTitle:
                                            tr('Refuser ce paiement ?'),
                                        confirmMessage: tr(
                                            'La demande de {v1} ({v2} XAF, réf. {v3}) sera marquée comme refusée.',
                                            {
                                              'v1': r['user_id'],
                                              'v2': r['amount_xaf'] ?? 0,
                                              'v3': r['transaction_ref']
                                            }),
                                        confirmLabel: tr('Refuser'),
                                        confirmDanger: true,
                                      ),
                                      child: Text(tr('Refuser'),
                                          style: TextStyle(
                                              color: AppColors.danger)),
                                    ),
                                  ],
                                )
                              : Text(
                                  status == 'approved'
                                      ? tr('Validé')
                                      : tr('Refusé'),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: status == 'approved'
                                        ? AppColors.green
                                        : AppColors.danger,
                                  ),
                                ),
                        );
                      }),
                  ],
                ),
              ),
            ],
            if (_tab == 5 && _hasPerm('manage_subscriptions')) ...[
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Certifications officielles Agronome PRO'),
                      style: TextStyle(
                        fontSize: AppText.heading,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('Vérifiez l’identité et le numéro d’agrément/RCCM des agronomes avant de débloquer la génération de bulletins PDF co-brandés.'),
                      style: TextStyle(
                          fontSize: AppText.body, color: AppColors.muted),
                    ),
                    const SizedBox(height: 12),
                    if (_agroProfilesError != null)
                      _sectionLoadWarning(tr(
                          'Impossible de charger les profils agronomes : {v1}',
                          {'v1': _agroProfilesError})),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final f in [
                          ('all', tr('Tous')),
                          ('pending', tr('En attente')),
                          ('approved', tr('Validés')),
                          ('rejected', tr('Refusés')),
                        ])
                          ChoiceChip(
                            label: Text(f.$2),
                            selected: _agroFilter == f.$1,
                            onSelected: (_) =>
                                setState(() => _agroFilter = f.$1),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Builder(
                      builder: (_) {
                        final visible = _agroFilter == 'all'
                            ? _agroProfiles
                            : _agroProfiles
                                .where((p) => p['status'] == _agroFilter)
                                .toList();
                        if (visible.isEmpty) {
                          return Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              tr('Aucune demande dans cette catégorie.'),
                              style: TextStyle(color: AppColors.muted),
                            ),
                          );
                        }
                        return Column(
                          children: visible.map((p) {
                            final oid = p['owner_id'].toString();
                            final st = p['status']?.toString() ?? 'pending';
                            final isPending = st == 'pending';
                            final isOk = st == 'approved';
                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.canvas,
                                border:
                                    Border.all(color: AppColors.borderStrong),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        p['firm_name']?.toString() ?? '—',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: AppText.heading,
                                          color: AppColors.ink,
                                        ),
                                      ),
                                      FDBadge(
                                        label: isOk
                                            ? tr('VALIDÉ')
                                            : (isPending
                                                ? tr('EN ATTENTE')
                                                : tr('REFUSÉ')),
                                        color: isOk
                                            ? AppColors.greenDark
                                            : (isPending
                                                ? AppColors.blue
                                                : AppColors.danger),
                                        backgroundColor: isOk
                                            ? AppColors.greenSoft
                                            : (isPending
                                                ? AppColors.blueSoft
                                                : AppColors.dangerTint),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    tr('Agrément / RCCM : {v1}',
                                        {'v1': p['license_number'] ?? '—'}),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: AppText.body,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    tr('Adresse : {v1} · Contact : {v2}', {
                                      'v1': (p['address']
                                                  ?.toString()
                                                  .isNotEmpty ??
                                              false)
                                          ? p['address']
                                          : '—',
                                      'v2': (p['contact']
                                                  ?.toString()
                                                  .isNotEmpty ??
                                              false)
                                          ? p['contact']
                                          : '—'
                                    }),
                                    style: const TextStyle(
                                        fontSize: AppText.body,
                                        color: AppColors.muted),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    tr('Compte : {v1} · Soumis le : {v2}', {
                                      'v1': oid,
                                      'v2': p['submitted_at'] ?? '—'
                                    }),
                                    style: const TextStyle(
                                        fontSize: AppText.caption,
                                        color: AppColors.muted),
                                  ),
                                  if ((p['admin_note']?.toString().isNotEmpty ??
                                      false))
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        tr('Motif : {v1}',
                                            {'v1': p['admin_note']}),
                                        style: const TextStyle(
                                          fontSize: AppText.caption,
                                          color: AppColors.danger,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      if (!isOk)
                                        FDPrimaryButton(
                                          label:
                                              tr('Approuver & Débloquer PDF'),
                                          icon: Icons.verified_rounded,
                                          onPressed: () => _runAction(
                                            () => widget.apiService
                                                .reviewAdminAgroProfile(
                                              _token,
                                              oid,
                                              status: 'approved',
                                            ),
                                            tr('Profil agronome approuvé : génération PDF débloquée.'),
                                            confirmTitle: tr(
                                                'Approuver ce profil agronome ?'),
                                            confirmMessage: tr(
                                                'Le cabinet pourra générer des PDF co-brandés. Vérifiez l\'identité et les justificatifs avant de confirmer.'),
                                            confirmLabel: tr('Approuver'),
                                          ),
                                        ),
                                      if (isPending || isOk)
                                        FDSecondaryButton(
                                          label: tr('Refuser'),
                                          icon: Icons.block_rounded,
                                          onPressed: () =>
                                              _rejectAgroProfileDialog(
                                            oid,
                                            p['firm_name']?.toString() ?? '',
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  void _update(VoidCallback fn) => setState(fn);
}
