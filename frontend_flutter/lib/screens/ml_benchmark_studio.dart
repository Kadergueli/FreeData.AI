import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/file_picker.dart';
import '../services/api_service.dart';
import '../core/utils/error_text.dart';

/// Phase 13 — Professional ML Benchmark Studio & AI Control Center workspace.
///
/// Organised into 6 distinct operational views:
/// 0. Vue d'ensemble (Studio Overview)
/// 1. Expériences (5-step guided CSV Benchmark workflow)
/// 2. Comparaison (Side-by-side Model Comparison DataTable)
/// 3. Registre ML (Model Lifecycle Management + Human Approval Deployment)
/// 4. Historique (Searchable/Filterable Experiment History)
/// 5. Monitoring IA (AI Domains & Infrastructure Telemetry)
class MLBenchmarkStudio extends StatefulWidget {
  final ApiService apiService;
  final String adminToken;
  final Map<String, dynamic> overview;
  final bool canManageModels;
  final Future<void> Function() onRefreshOverview;
  final Future<void> Function(String modelId) onCompareModel;
  final Color Function(String status) statusColor;
  final Future<PickedDocumentFile?> Function()? onPickCsv;
  final Duration pollInterval;

  const MLBenchmarkStudio({
    super.key,
    required this.apiService,
    required this.adminToken,
    required this.overview,
    required this.canManageModels,
    required this.onRefreshOverview,
    required this.onCompareModel,
    required this.statusColor,
    this.onPickCsv,
    this.pollInterval = const Duration(milliseconds: 1200),
  });

  @override
  State<MLBenchmarkStudio> createState() => _MLBenchmarkStudioState();
}

class _MLBenchmarkStudioState extends State<MLBenchmarkStudio> {
  static const int _maxCsvBytes = 5 * 1024 * 1024;
  static const int _maxPollTicks = 60;

  static const Map<String, List<String>> _compatibleAlgorithmsByTask = {
    'forecasting': [
      'naive_last',
      'moving_average_3',
      'seasonal_naive_12',
      'ridge_causal_lags_a1',
      'ridge_causal_lags_a10',
    ],
    'regression': ['naive_mean', 'linear_ols', 'ridge_l2'],
    'classification': ['majority_class', 'logistic_l2', 'knn_k5'],
    'clustering': ['kmeans_k3', 'kmeans_k4', 'kmeans_k5'],
  };

  int _section = 0;

  // --- Experiment 5-step workflow state ---
  int _expStep =
      0; // 0: Dataset, 1: Config, 2: Review, 3: Execution, 4: Results
  PickedDocumentFile? _pickedCsv;
  List<String> _csvHeaders = const [];
  String? _csvValidationError;
  String _selectedDomain = 'markets_and_prices';
  String _selectedTask = 'forecasting';
  String? _targetColumn;
  String? _timeColumn;
  final Set<String> _featureColumns = {};
  final TextEditingController _expNameCtrl = TextEditingController();
  final TextEditingController _expDescCtrl = TextEditingController();
  final TextEditingController _expSourceCtrl = TextEditingController();
  final TextEditingController _expLicenseCtrl = TextEditingController();
  bool _submitting = false;
  Map<String, dynamic>? _activeJob;
  Timer? _pollTimer;
  int _pollTicks = 0;
  bool _pollInFlight = false;
  String? _rollbackInProgressModelId;
  final Set<String> _domainUpdatesInProgress = {};

  // --- History & Registry Filters ---
  List<Map<String, dynamic>> _historyJobs = const [];
  bool _loadingHistory = false;
  String? _historyError;
  final TextEditingController _historySearchCtrl = TextEditingController();
  String _historyDomainFilter = 'all';
  String _historyTaskFilter = 'all';
  String _historyStatusFilter = 'all';
  bool _historySortNewestFirst = true;

  String _registryDomainFilter = 'all';
  String _registryTaskFilter = 'all';
  String _registryStatusFilter = 'all';

  @override
  void initState() {
    super.initState();
    final domains = _availableDomains;
    if (domains.isNotEmpty) {
      _selectedDomain =
          (domains.first['domain_id'] ?? 'agriculture').toString();
    }
    _loadHistory();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _expNameCtrl.dispose();
    _expDescCtrl.dispose();
    _expSourceCtrl.dispose();
    _expLicenseCtrl.dispose();
    _historySearchCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _availableDomains {
    final ds = widget.overview['domains_summary'];
    if (ds is Map && ds['domains'] is List) {
      return (ds['domains'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const [];
  }

  List<Map<String, dynamic>> get _allModels {
    final raw = widget.overview['ml_models'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const [];
  }

  Map<String, dynamic> get _mlSummary {
    final raw = widget.overview['ml_registry_summary'];
    return raw is Map ? Map<String, dynamic>.from(raw) : const {};
  }

  Future<void> _loadHistory() async {
    if (widget.adminToken.isEmpty) return;
    setState(() {
      _loadingHistory = true;
      _historyError = null;
    });
    try {
      final list = await widget.apiService
          .listAdminBenchmarkJobs(widget.adminToken, limit: 30);
      if (!mounted) return;
      setState(() {
        _historyJobs = list;
        _loadingHistory = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _historyError = errText(e);
        _loadingHistory = false;
      });
    }
  }

  List<String> _parseCsvHeader(String row) {
    final fields = <String>[];
    final field = StringBuffer();
    var quoted = false;
    for (var i = 0; i < row.length; i++) {
      final char = row[i];
      if (char == '"') {
        if (quoted && i + 1 < row.length && row[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (char == ',' && !quoted) {
        fields.add(field.toString().trim());
        field.clear();
      } else {
        field.write(char);
      }
    }
    if (quoted)
      throw const FormatException('CSV header has an unclosed quote.');
    fields.add(field.toString().trim());
    return fields;
  }

  Future<void> _pickCsvFile() async {
    final picker = widget.onPickCsv ?? pickUserDocumentFile;
    final picked = await picker();
    if (picked == null || !mounted) return;

    if (!picked.name.toLowerCase().endsWith('.csv')) {
      setState(() {
        _pickedCsv = null;
        _csvHeaders = const [];
        _csvValidationError =
            tr('Format refusé : seul un fichier .csv (UTF-8) est accepté.');
      });
      return;
    }
    if (picked.bytes.isEmpty || picked.bytes.length > _maxCsvBytes) {
      setState(() {
        _pickedCsv = null;
        _csvHeaders = const [];
        _csvValidationError =
            tr('Taille invalide : le CSV doit être non vide et ≤ 5 Mo.');
      });
      return;
    }

    try {
      var text = utf8.decode(picked.bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      final lines = text
          .split(RegExp(r'\r?\n'))
          .where((l) => l.trim().isNotEmpty)
          .toList();
      if (lines.length < 2) {
        setState(() {
          _pickedCsv = null;
          _csvHeaders = const [];
          _csvValidationError = tr(
              'Le CSV doit contenir une ligne d’en-tête et au moins une ligne de données.');
        });
        return;
      }
      final headers = _parseCsvHeader(lines.first);
      if (headers.any((header) => header.isEmpty)) {
        setState(() {
          _pickedCsv = null;
          _csvHeaders = const [];
          _csvValidationError =
              tr('Chaque colonne du CSV doit avoir un nom non vide.');
        });
        return;
      }
      if (headers.toSet().length != headers.length) {
        setState(() {
          _pickedCsv = null;
          _csvHeaders = const [];
          _csvValidationError =
              tr('Colonnes en double détectées dans l’en-tête CSV.');
        });
        return;
      }
      setState(() {
        _pickedCsv = picked;
        _csvHeaders = headers;
        _csvValidationError = null;
        _targetColumn = headers.isNotEmpty ? headers.last : null;
        _timeColumn = headers.isNotEmpty ? headers.first : null;
        _featureColumns
          ..clear()
          ..addAll(headers.where((h) => h != _targetColumn));
        if (_expNameCtrl.text.trim().isEmpty) {
          _expNameCtrl.text = picked.name;
        }
      });
    } catch (_) {
      setState(() {
        _pickedCsv = null;
        _csvHeaders = const [];
        _csvValidationError = tr('Encodage CSV invalide : UTF-8 requis.');
      });
    }
  }

  List<String> _validateExperimentConfig() {
    final warnings = <String>[];
    if (_expSourceCtrl.text.trim().length < 3 ||
        _expLicenseCtrl.text.trim().length < 2) {
      warnings.add(tr('Source et licence du jeu de données obligatoires.'));
    }
    if (_pickedCsv == null) {
      warnings.add(tr('Aucun fichier CSV sélectionné.'));
    }
    if (_selectedTask != 'clustering' &&
        (_targetColumn == null || _targetColumn!.isEmpty)) {
      warnings.add(tr(
          'Colonne cible requise pour la tâche {v1}.', {'v1': _selectedTask}));
    }
    if (_selectedTask == 'forecasting' &&
        (_timeColumn == null || _timeColumn!.isEmpty)) {
      warnings.add(
          tr('Colonne temporelle requise pour la prévision (forecasting).'));
    }
    if (_selectedTask != 'forecasting' && _featureColumns.isEmpty) {
      warnings
          .add(tr('Sélectionnez au moins une colonne explicative (feature).'));
    }
    if (_selectedTask != 'clustering' &&
        _targetColumn != null &&
        _featureColumns.contains(_targetColumn)) {
      warnings.add(tr(
          'Fuite de cible : la colonne cible ne doit pas figurer dans les features.'));
    }
    return warnings;
  }

  Future<void> _launchBenchmark() async {
    if (!widget.canManageModels || _submitting || _pickedCsv == null) return;
    final issues = _validateExperimentConfig();
    if (issues.isNotEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(issues.first)));
      return;
    }

    setState(() {
      _submitting = true;
      _expStep = 3;
    });
    try {
      final b64 = base64Encode(_pickedCsv!.bytes);
      final job = await widget.apiService.launchAdminBenchmark(
        widget.adminToken,
        domain: _selectedDomain,
        taskType: _selectedTask,
        featureColumns: _featureColumns
            .where((c) => _selectedTask == 'clustering' || c != _targetColumn)
            .toList(),
        targetColumn: _selectedTask == 'clustering' ? null : _targetColumn,
        timeColumn: _selectedTask == 'forecasting' ? _timeColumn : null,
        datasetName: _expNameCtrl.text.trim().isEmpty
            ? _pickedCsv!.name
            : _expNameCtrl.text.trim(),
        datasetScope: 'platform_public',
        datasetProvenance: {
          if (_expDescCtrl.text.trim().isNotEmpty)
            'description': _expDescCtrl.text.trim(),
          'source_filename': _pickedCsv!.name,
          'source': _expSourceCtrl.text.trim(),
          'license': _expLicenseCtrl.text.trim(),
        },
        csvBase64: b64,
      );
      if (!mounted) return;
      setState(() {
        _activeJob = job;
        _submitting = false;
      });
      _startBoundedPolling(job['job_id'].toString());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _activeJob = {
          'status': 'failed',
          'error': errText(e),
        };
      });
    }
  }

  void _startBoundedPolling(String jobId) {
    _pollTimer?.cancel();
    _pollTicks = 0;
    _pollInFlight = false;
    _pollTimer = Timer.periodic(widget.pollInterval, (timer) async {
      if (!mounted) {
        timer.cancel();
        return;
      }
      // Avoid overlapping requests when the API is slower than the interval.
      if (_pollInFlight) return;
      if (_pollTicks >= _maxPollTicks) {
        timer.cancel();
        setState(() {
          _activeJob = {
            ...?_activeJob,
            'status': 'tracking_timeout',
            'tracking_message': tr(
                'Le suivi automatique a atteint sa limite. Le traitement serveur peut continuer ; vous pouvez relancer le suivi pour actualiser son état.'),
          };
        });
        return;
      }
      _pollTicks += 1;
      _pollInFlight = true;
      try {
        final st = await widget.apiService
            .getAdminBenchmarkJob(widget.adminToken, jobId);
        if (!mounted) {
          timer.cancel();
          return;
        }
        final status = (st['status'] ?? '').toString();
        setState(() {
          _activeJob = st;
          if (status == 'completed') {
            _expStep = 4;
          }
        });
        if (status == 'completed' ||
            status == 'failed' ||
            status == 'timed_out') {
          timer.cancel();
          await _loadHistory();
          await widget.onRefreshOverview();
        }
      } catch (_) {
        // Keep polling up to the bounded limit on transient errors.
      } finally {
        _pollInFlight = false;
      }
    });
  }

  Future<void> _confirmAndDeployModel(Map<String, dynamic> model) async {
    if (!widget.canManageModels) return;
    final modelId = (model['model_id'] ?? model['name'] ?? '').toString();
    final version = (model['version'] is int)
        ? model['version'] as int
        : int.tryParse('${model['version']}') ?? 1;
    final domain = (model['domain'] ?? '—').toString();
    final task = (model['task_type'] ?? '—').toString();
    final metrics = model['evaluation_metrics'] is Map
        ? (model['evaluation_metrics'] as Map)
        : const {};

    final currentProd = _allModels.cast<Map<String, dynamic>?>().firstWhere(
          (m) =>
              m != null &&
              m['model_id'] == modelId &&
              m['is_active_production'] == true,
          orElse: () => null,
        );

    // Éligibilité calculée par le serveur (garde-fou de mise en production).
    List<String> blockers = const [];
    var checkUnavailable = false;
    try {
      final check = await widget.apiService
          .getAdminMlPromotionCheck(widget.adminToken, modelId, version);
      blockers = (check['blockers'] as List? ?? const [])
          .map((e) => e.toString())
          .toList();
    } catch (_) {
      checkUnavailable = true;
    }
    if (!mounted) return;
    final justificationCtrl = TextEditingController();

    // Retourne null (annulé), '' (déploiement normal) ou la justification (contournement).
    final decision = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(tr('Approbation de déploiement en production')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    tr('Modèle : {v1} (v{v2})', {'v1': modelId, 'v2': version}),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(tr('Domaine : {v1} · Tâche : {v2}',
                    {'v1': domain, 'v2': task})),
                const SizedBox(height: 8),
                Text(
                  tr('Métriques réelles : {v1}', {
                    'v1': metrics.isEmpty
                        ? tr('Aucune')
                        : metrics.entries
                            .map((e) => '${e.key}=${e.value}')
                            .join(' · ')
                  }),
                  style: const TextStyle(fontSize: AppText.body),
                ),
                const SizedBox(height: 8),
                Text(
                  currentProd != null
                      ? tr(
                          'Modèle actuellement en production : {v1} v{v2} (sera remplacé).',
                          {
                              'v1': currentProd['model_id'],
                              'v2': currentProd['version']
                            })
                      : tr(
                          'Aucun modèle actif actuellement pour cet identifiant.'),
                  style: TextStyle(
                      fontSize: AppText.body,
                      color: currentProd != null
                          ? Colors.orange.shade800
                          : AppColors.muted),
                ),
                const SizedBox(height: 8),
                const SizedBox(height: 8),
                if (checkUnavailable)
                  Text(
                    tr('Éligibilité non vérifiable (serveur injoignable) : le serveur refusera le déploiement si les conditions ne sont pas remplies.'),
                    style: TextStyle(
                        fontSize: AppText.body, color: Colors.orange.shade800),
                  )
                else if (blockers.isEmpty)
                  Text(tr('✓ Éligible : toutes les conditions de mise en production sont remplies.'),
                      style: TextStyle(
                          fontSize: AppText.body, color: Colors.green))
                else ...[
                  Text(tr('Non éligible à la production :'),
                      style: TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w700,
                          color: Colors.red)),
                  ...blockers.map((b) => Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(tr('• {v1}', {'v1': b}),
                            style: const TextStyle(fontSize: AppText.body)),
                      )),
                  const SizedBox(height: 8),
                  TextField(
                    controller: justificationCtrl,
                    maxLength: 300,
                    maxLines: 2,
                    onChanged: (_) => setDlg(() {}),
                    decoration: InputDecoration(
                      labelText: tr(
                          'Justification du contournement (20 caractères min.)'),
                      helperText: tr('Enregistrée dans le journal d’audit.'),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  tr('Conséquence : cette version deviendra la version active sélectionnée par le registre ML. L’action est enregistrée dans le journal d’audit.'),
                  style: TextStyle(
                      fontSize: AppText.caption, color: AppColors.muted),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Annuler')),
            ),
            if (blockers.isEmpty)
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, ''),
                child: Text(tr('Confirmer le déploiement')),
              )
            else
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade700),
                onPressed: justificationCtrl.text.trim().length >= 20
                    ? () => Navigator.pop(ctx, justificationCtrl.text.trim())
                    : null,
                child: Text(tr('Contourner le garde-fou')),
              ),
          ],
        ),
      ),
    );
    justificationCtrl.dispose();

    if (decision == null || !mounted) return;
    final forced = decision.isNotEmpty;
    try {
      await widget.apiService.transitionAdminMlModelStatus(
        widget.adminToken,
        modelId,
        version: version,
        lifecycleStatus: 'DEPLOYED',
        setActive: true,
        enabled: true,
        reason: forced ? decision : 'Manual approval via ML Benchmark Studio',
        force: forced,
      );
      await widget.onRefreshOverview();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr(
                'Modèle {v1} v{v2} déployé.', {'v1': modelId, 'v2': version}))),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errText(e))));
    }
  }

  Future<void> _confirmAndRollbackModel(
    String modelId, {
    required int targetVersion,
  }) async {
    if (!widget.canManageModels || _rollbackInProgressModelId != null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Confirmer le rollback')),
        content: Text(
          tr('Le modèle {v1} va revenir à la version {v2}. Cette modification affectera la version utilisée par le registre ML.',
              {'v1': modelId, 'v2': targetVersion}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Annuler')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Confirmer le rollback')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _rollbackInProgressModelId = modelId);
    try {
      await widget.apiService.rollbackAdminMlModel(
        widget.adminToken,
        modelId,
        targetVersion: targetVersion,
      );
      await widget.onRefreshOverview();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr('Rollback de {v1} vers v{v2} effectué.',
                {'v1': modelId, 'v2': targetVersion}))),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr('Échec du rollback : {v1}', {'v1': errText(e)}))),
      );
    } finally {
      if (mounted) setState(() => _rollbackInProgressModelId = null);
    }
  }

  Widget _kpiTile(String label, String value, {Color color = AppColors.ink}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(10),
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
    final sections = [
      (0, tr('Vue d’ensemble'), Icons.dashboard_outlined),
      (1, tr('Expériences'), Icons.science_outlined),
      (2, tr('Comparaison'), Icons.compare_arrows_rounded),
      (3, tr('Registre ML'), Icons.inventory_2_outlined),
      (4, tr('Historique'), Icons.history_rounded),
      (5, tr('Monitoring IA'), Icons.monitor_heart_outlined),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FDCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('ML Benchmark Studio & Centre de Contrôle IA'),
                      style: TextStyle(
                          fontSize: AppText.title,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink),
                    ),
                  ),
                  if (!widget.canManageModels)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.canvas,
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Text(tr('Lecture seule'),
                          style: TextStyle(
                              fontSize: AppText.caption,
                              color: AppColors.muted)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: sections
                    .map(
                      (s) => ChoiceChip(
                        avatar: Icon(s.$3, size: 16),
                        label: Text(s.$2),
                        selected: _section == s.$1,
                        onSelected: (_) {
                          setState(() => _section = s.$1);
                          if (s.$1 == 4) _loadHistory();
                        },
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_section == 0) _buildOverviewSection(),
        if (_section == 1) _buildExperimentSection(),
        if (_section == 2) _buildComparisonSection(),
        if (_section == 3) _buildRegistrySection(),
        if (_section == 4) _buildHistorySection(),
        if (_section == 5) _buildMonitoringSection(),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // 0. Studio Overview
  // -------------------------------------------------------------------------
  Widget _buildOverviewSection() {
    final models = _allModels;
    final evalCount =
        models.where((m) => m['lifecycle_status'] == 'EVALUATION').length;
    final deployedCount =
        models.where((m) => m['lifecycle_status'] == 'DEPLOYED').length;
    final failedJobs = _historyJobs
        .where((j) => j['status'] == 'failed' || j['status'] == 'timed_out')
        .length;
    final activeDomains =
        _availableDomains.where((d) => d['active'] != false).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FDCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Indicateurs Opérationnels du Studio'),
                  style: TextStyle(
                      fontSize: AppText.heading,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _kpiTile(tr('Expériences'), '${_historyJobs.length}',
                      color: AppColors.blue),
                  _kpiTile(tr('En évaluation'), '$evalCount',
                      color: Colors.orange.shade800),
                  _kpiTile(tr('Déployés'), '$deployedCount',
                      color: AppColors.green),
                  _kpiTile(tr('Échecs'), '$failedJobs',
                      color:
                          failedJobs == 0 ? AppColors.green : AppColors.danger),
                  _kpiTile(tr('Domaines actifs'),
                      '$activeDomains / ${_availableDomains.length}'),
                  _kpiTile(
                      tr('Persistance ML'),
                      (_mlSummary['persistence_backend'] ?? 'local_sqlite')
                          .toString()),
                  _kpiTile(
                    tr('Cache LRU RAM'),
                    '${_mlSummary['loaded_count'] ?? 0} / ${_mlSummary['max_loaded_models'] ?? 4}',
                  ),
                ],
              ),
              if (widget.canManageModels) ...[
                const SizedBox(height: 12),
                FDPrimaryButton(
                  label: tr('Nouvelle expérience CSV'),
                  icon: Icons.play_arrow_rounded,
                  onPressed: () => setState(() => _section = 1),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        FDCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Activité récente des benchmarks'),
                  style: TextStyle(
                      fontSize: AppText.heading,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              const SizedBox(height: 8),
              if (_historyJobs.isEmpty)
                Text(tr('Aucune expérience exécutée dans cette session.'),
                    style: TextStyle(color: AppColors.muted))
              else
                ..._historyJobs.take(5).map((j) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                          '${j['dataset_name']} · ${j['domain']} (${j['task_type']})',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(tr('Job {v1} · {v2}',
                          {'v1': j['job_id'], 'v2': j['created_at'] ?? ''})),
                      trailing: Text(
                        (j['status'] ?? '').toString().toUpperCase(),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: AppText.caption,
                          color: widget.statusColor(j['status'] == 'completed'
                              ? 'CONNECTED'
                              : (j['status'] ?? '').toString()),
                        ),
                      ),
                      onTap: () {
                        setState(() {
                          _activeJob = j;
                          _section = 2;
                        });
                      },
                    )),
            ],
          ),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // 1. Guided 5-Step Experiment Workspace
  // -------------------------------------------------------------------------
  Widget _buildExperimentSection() {
    if (!widget.canManageModels) {
      return FDCard(
        child: Text(
          tr('Permission manage_models requise pour lancer un benchmark CSV.'),
          style: TextStyle(color: AppColors.muted),
        ),
      );
    }

    final algos = _compatibleAlgorithmsByTask[_selectedTask] ?? const [];
    final warnings = _validateExperimentConfig();
    final domains = _availableDomains;

    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final step in [
                (0, tr('1. Dataset')),
                (1, tr('2. Config')),
                (2, tr('3. Revue')),
                (3, tr('4. Exécution')),
                (4, tr('5. Résultats')),
              ])
                ChoiceChip(
                  label: Text(step.$2),
                  selected: _expStep == step.$1,
                  onSelected: (_) => setState(() => _expStep = step.$1),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (_expStep == 0) ...[
            Text(tr('Étape 1 — Jeu de données CSV (platform_public, ≤ 5 Mo)'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 6),
            Text(
              tr('Seuls les datasets autorisés (platform_public) sont acceptés. Aucun fichier privé utilisateur ne peut entraîner un modèle global.'),
              style:
                  TextStyle(fontSize: AppText.caption, color: AppColors.muted),
            ),
            const SizedBox(height: 10),
            FDSecondaryButton(
              label: tr('Sélectionner un fichier CSV'),
              icon: Icons.upload_file_rounded,
              onPressed: _pickCsvFile,
            ),
            if (_csvValidationError != null) ...[
              const SizedBox(height: 8),
              Text(_csvValidationError!,
                  style: const TextStyle(color: AppColors.danger)),
            ],
            if (_pickedCsv != null) ...[
              const SizedBox(height: 10),
              Text(
                tr('Fichier : {v1} ({v2} Ko) · {v3} colonnes détectées', {
                  'v1': _pickedCsv!.name,
                  'v2': (_pickedCsv!.bytes.length / 1024).toStringAsFixed(1),
                  'v3': _csvHeaders.length
                }),
                style: const TextStyle(
                    fontWeight: FontWeight.w600, color: AppColors.green),
              ),
              const SizedBox(height: 10),
              FDPrimaryButton(
                label: tr('Continuer vers la configuration'),
                icon: Icons.arrow_forward_rounded,
                onPressed: () => setState(() => _expStep = 1),
              ),
            ],
          ],
          if (_expStep == 1) ...[
            Text(tr('Étape 2 — Configuration de l’expérience'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 10),
            TextField(
              controller: _expNameCtrl,
              decoration:
                  InputDecoration(labelText: tr('Nom de l’expérience / CSV')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _expDescCtrl,
              decoration:
                  InputDecoration(labelText: tr('Description (optionnel)')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _expSourceCtrl,
              decoration: InputDecoration(
                labelText: tr('Source du jeu de données (obligatoire)'),
                helperText:
                    tr('Ex. : WFP / FreeData.td, collecte terrain 2026'),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _expLicenseCtrl,
              decoration: InputDecoration(
                labelText: tr('Licence (obligatoire)'),
                helperText: tr('Ex. : CC-BY 4.0, domaine public, accord écrit'),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue:
                  domains.any((d) => d['domain_id'] == _selectedDomain)
                      ? _selectedDomain
                      : (domains.isNotEmpty
                          ? domains.first['domain_id'].toString()
                          : null),
              decoration: InputDecoration(labelText: tr('Domaine IA')),
              items: domains
                  .map((d) => DropdownMenuItem<String>(
                        value: d['domain_id'].toString(),
                        child: Text('${d['label_fr']} (${d['domain_id']})'),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedDomain = v);
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _selectedTask,
              decoration: InputDecoration(labelText: tr('Type de tâche ML')),
              items: [
                DropdownMenuItem(
                    value: 'forecasting',
                    child: Text(tr('Prévision (forecasting)'))),
                DropdownMenuItem(
                    value: 'regression',
                    child: Text(tr('Régression (regression)'))),
                DropdownMenuItem(
                    value: 'classification',
                    child: Text(tr('Classification binaire (classification)'))),
                DropdownMenuItem(
                    value: 'clustering',
                    child: Text(tr('Clustering (clustering)'))),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _selectedTask = v);
              },
            ),
            if (_csvHeaders.isNotEmpty) ...[
              if (_selectedTask != 'clustering') ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _csvHeaders.contains(_targetColumn)
                      ? _targetColumn
                      : _csvHeaders.last,
                  decoration:
                      InputDecoration(labelText: tr('Colonne cible (y)')),
                  items: _csvHeaders
                      .map((h) =>
                          DropdownMenuItem<String>(value: h, child: Text(h)))
                      .toList(),
                  onChanged: (v) {
                    setState(() {
                      _targetColumn = v;
                      if (v != null) _featureColumns.remove(v);
                    });
                  },
                ),
              ],
              if (_selectedTask == 'forecasting') ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _csvHeaders.contains(_timeColumn)
                      ? _timeColumn
                      : _csvHeaders.first,
                  decoration: InputDecoration(
                      labelText: tr('Colonne temporelle (tri chronologique)')),
                  items: _csvHeaders
                      .map((h) =>
                          DropdownMenuItem<String>(value: h, child: Text(h)))
                      .toList(),
                  onChanged: (v) => setState(() => _timeColumn = v),
                ),
              ],
              const SizedBox(height: 10),
              Text(tr('Colonnes explicatives (features) :'),
                  style: TextStyle(
                      fontSize: AppText.body, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _csvHeaders
                    .where((h) =>
                        _selectedTask == 'clustering' || h != _targetColumn)
                    .map((h) => FilterChip(
                          label: Text(h),
                          selected: _featureColumns.contains(h),
                          onSelected: (sel) {
                            setState(() {
                              if (sel) {
                                _featureColumns.add(h);
                              } else {
                                _featureColumns.remove(h);
                              }
                            });
                          },
                        ))
                    .toList(),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              tr('Algorithmes compatibles évalués : {v1}',
                  {'v1': algos.join(', ')}),
              style: const TextStyle(
                  fontSize: AppText.caption, color: AppColors.blue),
            ),
            const SizedBox(height: 12),
            FDPrimaryButton(
              label: tr('Passer à la revue'),
              icon: Icons.fact_check_outlined,
              onPressed: () => setState(() => _expStep = 2),
            ),
          ],
          if (_expStep == 2) ...[
            Text(tr('Étape 3 — Revue avant exécution'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 8),
            Text(tr('Dataset : {v1} (portée : platform_public)',
                {'v1': _pickedCsv?.name ?? 'Aucun'})),
            Text(tr('Domaine : {v1} · Tâche : {v2}',
                {'v1': _selectedDomain, 'v2': _selectedTask})),
            if (_selectedTask != 'clustering')
              Text(tr('Colonne cible : {v1}', {'v1': _targetColumn ?? '—'})),
            if (_selectedTask == 'forecasting')
              Text(tr('Colonne temporelle : {v1}', {'v1': _timeColumn ?? '—'})),
            Text(tr('Features : {v1}', {'v1': _featureColumns.join(', ')})),
            Text(tr('Algorithmes : {v1}', {'v1': algos.join(', ')})),
            if (warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...warnings.map((w) => Text(tr('• {v1}', {'v1': w}),
                  style: const TextStyle(color: AppColors.danger))),
            ],
            const SizedBox(height: 12),
            FDPrimaryButton(
              label: _submitting ? tr('Envoi...') : tr('Lancer le benchmark'),
              icon: Icons.rocket_launch_outlined,
              onPressed: (_submitting || warnings.isNotEmpty)
                  ? null
                  : _launchBenchmark,
            ),
          ],
          if (_expStep == 3) ...[
            Text(tr('Étape 4 — Exécution en arrière-plan'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 10),
            if (_activeJob == null)
              const LinearProgressIndicator()
            else ...[
              Text(tr('Job : {v1}', {'v1': _activeJob!['job_id'] ?? '—'})),
              Text(
                tr('Statut : {v1} ({v2}%)', {
                  'v1': (_activeJob!['status'] ?? 'queued')
                      .toString()
                      .toUpperCase(),
                  'v2': _activeJob!['progress_pct'] ?? 0
                }),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (_activeJob!['tracking_message'] != null) ...[
                const SizedBox(height: 6),
                Text(
                  _activeJob!['tracking_message'].toString(),
                  style: const TextStyle(color: AppColors.muted),
                ),
                const SizedBox(height: 8),
                FDSecondaryButton(
                  label: tr('Relancer le suivi'),
                  icon: Icons.refresh_rounded,
                  onPressed: () => _startBoundedPolling(
                    (_activeJob!['job_id'] ?? '').toString(),
                  ),
                ),
              ],
              if (_activeJob!['status'] == 'queued' ||
                  _activeJob!['status'] == 'running') ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              if (_activeJob!['error'] != null) ...[
                const SizedBox(height: 8),
                Text(_activeJob!['error'].toString(),
                    style: const TextStyle(color: AppColors.danger)),
              ],
            ],
          ],
          if (_expStep == 4) ...[
            Text(tr('Étape 5 — Résultats du benchmark'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 8),
            Text(
              tr('Tous les candidats ont été enregistrés dans le Registre ML au statut EVALUATION (aucun déploiement automatique).'),
              style: TextStyle(
                  fontSize: AppText.caption, color: AppColors.greenDark),
            ),
            const SizedBox(height: 10),
            _buildCandidatesTable(_activeJob),
            const SizedBox(height: 10),
            FDPrimaryButton(
              label: tr('Ouvrir dans le Registre ML pour approuver'),
              icon: Icons.inventory_2_outlined,
              onPressed: () => setState(() => _section = 3),
            ),
          ],
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 2. Model Comparison
  // -------------------------------------------------------------------------
  Widget _buildComparisonSection() {
    final job =
        _activeJob ?? (_historyJobs.isNotEmpty ? _historyJobs.first : null);
    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Comparaison des Modèles Candidats'),
              style: TextStyle(
                  fontSize: AppText.heading,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
          const SizedBox(height: 8),
          if (job == null)
            Text(
              tr('Sélectionnez une expérience dans l’Historique ou lancez un benchmark pour comparer les algorithmes.'),
              style: TextStyle(color: AppColors.muted),
            )
          else ...[
            Text(
              tr(
                  'Expérience : {v1} · Domaine : {v2} · Tâche : {v3} · Hash : {v4}',
                  {
                    'v1': job['dataset_name'],
                    'v2': job['domain'],
                    'v3': job['task_type'],
                    'v4': (job['dataset_hash'] ?? '').toString().substring(
                        0,
                        ((job['dataset_hash'] ?? '').toString().length)
                            .clamp(0, 12))
                  }),
              style: const TextStyle(
                  fontSize: AppText.caption, color: AppColors.muted),
            ),
            const SizedBox(height: 10),
            _buildCandidatesTable(job),
          ],
        ],
      ),
    );
  }

  Widget _buildCandidatesTable(Map<String, dynamic>? job) {
    final res = job?['result'];
    final candidates = (res is Map && res['candidates'] is List)
        ? (res['candidates'] as List).cast<Map>()
        : const <Map>[];
    if (candidates.isEmpty) {
      return Text(tr('Aucun candidat évalué pour cette expérience.'),
          style: TextStyle(color: AppColors.muted));
    }
    final task = (job?['task_type'] ?? '').toString();
    final metricCols = switch (task) {
      'classification' => const ['accuracy', 'precision', 'recall', 'f1_score'],
      'clustering' => const ['inertia', 'silhouette_score'],
      _ => const ['mae', 'rmse', 'mape_pct', 'r2'],
    };

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columns: [
          DataColumn(label: Text(tr('Algorithme'))),
          DataColumn(label: Text(tr('Statut'))),
          ...metricCols.map((c) => DataColumn(label: Text(c.toUpperCase()))),
          DataColumn(label: Text(tr('Durée (ms)'))),
        ],
        rows: candidates.map((c) {
          final m = c['metrics'] is Map ? (c['metrics'] as Map) : const {};
          return DataRow(cells: [
            DataCell(Text('${c['algorithm']} (v${c['version']})')),
            DataCell(Text((c['lifecycle_status'] ?? 'EVALUATION').toString())),
            ...metricCols.map((k) => DataCell(Text(m[k]?.toString() ?? '—'))),
            DataCell(Text('${c['duration_ms'] ?? '—'}')),
          ]);
        }).toList(),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 3. Model Management Workspace (Human Approval)
  // -------------------------------------------------------------------------
  Widget _buildRegistrySection() {
    final models = _allModels.where((m) {
      if (_registryDomainFilter != 'all' &&
          m['domain'] != _registryDomainFilter) {
        return false;
      }
      if (_registryTaskFilter != 'all' &&
          m['task_type'] != _registryTaskFilter) {
        return false;
      }
      if (_registryStatusFilter != 'all' &&
          m['lifecycle_status'] != _registryStatusFilter) {
        return false;
      }
      return true;
    }).toList();

    final domains = _allModels
        .map((m) => (m['domain'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Registre ML & Approbation Humaine'),
              style: TextStyle(
                  fontSize: AppText.heading,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              DropdownButton<String>(
                value: _registryDomainFilter,
                items: [
                  DropdownMenuItem(
                      value: 'all', child: Text(tr('Tous domaines'))),
                  ...domains
                      .map((d) => DropdownMenuItem(value: d, child: Text(d))),
                ],
                onChanged: (v) =>
                    setState(() => _registryDomainFilter = v ?? 'all'),
              ),
              DropdownButton<String>(
                value: _registryTaskFilter,
                items: [
                  DropdownMenuItem(
                      value: 'all', child: Text(tr('Toutes tâches'))),
                  DropdownMenuItem(
                      value: 'forecasting', child: Text('forecasting')),
                  DropdownMenuItem(
                      value: 'regression', child: Text('regression')),
                  DropdownMenuItem(
                      value: 'classification', child: Text('classification')),
                  DropdownMenuItem(
                      value: 'clustering', child: Text('clustering')),
                ],
                onChanged: (v) =>
                    setState(() => _registryTaskFilter = v ?? 'all'),
              ),
              DropdownButton<String>(
                value: _registryStatusFilter,
                items: [
                  DropdownMenuItem(
                      value: 'all', child: Text(tr('Tous statuts'))),
                  DropdownMenuItem(
                      value: 'REGISTERED', child: Text('REGISTERED')),
                  DropdownMenuItem(
                      value: 'EVALUATION', child: Text('EVALUATION')),
                  DropdownMenuItem(value: 'APPROVED', child: Text('APPROVED')),
                  DropdownMenuItem(value: 'DEPLOYED', child: Text('DEPLOYED')),
                  DropdownMenuItem(
                      value: 'DEPRECATED', child: Text('DEPRECATED')),
                  DropdownMenuItem(value: 'FAILED', child: Text('FAILED')),
                ],
                onChanged: (v) =>
                    setState(() => _registryStatusFilter = v ?? 'all'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (models.isEmpty)
            Text(tr('Aucun modèle correspondant aux filtres.'),
                style: TextStyle(color: AppColors.muted))
          else
            ...models.map((m) {
              final modelId = (m['model_id'] ?? m['name'] ?? '').toString();
              final ver = (m['version'] is int)
                  ? m['version'] as int
                  : int.tryParse('${m['version']}') ?? 1;
              final status = (m['lifecycle_status'] ?? 'REGISTERED').toString();
              final isActiveProd = m['is_active_production'] == true;
              final metrics = m['evaluation_metrics'] is Map
                  ? (m['evaluation_metrics'] as Map)
                  : const {};
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Container(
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
                              '$modelId v$ver · ${m['algorithm'] ?? '—'}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          Text(
                            isActiveProd
                                ? tr('{v1} · ACTIF PROD', {'v1': status})
                                : status,
                            style: TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w700,
                              color: widget.statusColor(
                                  status == 'DEPLOYED' ? 'CONNECTED' : status),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tr('Domaine: {v1} · Tâche: {v2} · Dataset: {v3}', {
                          'v1': m['domain'] ?? '—',
                          'v2': m['task_type'] ?? '—',
                          'v3': m['training_dataset_ref'] ?? '—'
                        }),
                        style: const TextStyle(
                            fontSize: AppText.caption, color: AppColors.muted),
                      ),
                      if (metrics.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          metrics.entries
                              .take(6)
                              .map((e) => '${e.key}: ${e.value}')
                              .join(' · '),
                          style: const TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w600,
                              color: AppColors.blue),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton(
                            onPressed: () => widget.onCompareModel(modelId),
                            child: Text(tr('Comparer')),
                          ),
                          if (widget.canManageModels && !isActiveProd)
                            ElevatedButton(
                              onPressed: () => _confirmAndDeployModel(m),
                              child: Text(tr('Approuver & Déployer')),
                            ),
                          if (widget.canManageModels && ver > 1)
                            OutlinedButton(
                              onPressed: _rollbackInProgressModelId == null
                                  ? () => _confirmAndRollbackModel(
                                        modelId,
                                        targetVersion: ver - 1,
                                      )
                                  : null,
                              child: Text(
                                _rollbackInProgressModelId == modelId
                                    ? tr('Rollback…')
                                    : tr('Rollback → v{v1}', {'v1': ver - 1}),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 4. Experiment History
  // -------------------------------------------------------------------------
  Widget _buildHistorySection() {
    final q = _historySearchCtrl.text.trim().toLowerCase();
    final filtered = _historyJobs.where((j) {
      if (_historyDomainFilter != 'all' &&
          j['domain'] != _historyDomainFilter) {
        return false;
      }
      if (_historyTaskFilter != 'all' && j['task_type'] != _historyTaskFilter) {
        return false;
      }
      if (_historyStatusFilter != 'all' &&
          j['status'] != _historyStatusFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay =
            '${j['job_id']} ${j['dataset_name']} ${j['domain']} ${j['task_type']}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      final ca = (a['created_at'] ?? '').toString();
      final cb = (b['created_at'] ?? '').toString();
      return _historySortNewestFirst ? cb.compareTo(ca) : ca.compareTo(cb);
    });

    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(tr('Historique des Expériences'),
                    style: TextStyle(
                        fontSize: AppText.heading,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink)),
              ),
              IconButton(
                tooltip: tr('Rafraîchir'),
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _loadHistory,
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _historySearchCtrl,
            decoration: InputDecoration(
              labelText: tr('Rechercher par dataset, job ID ou domaine'),
              prefixIcon: Icon(Icons.search_rounded),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              DropdownButton<String>(
                value: _historyStatusFilter,
                items: [
                  DropdownMenuItem(
                      value: 'all', child: Text(tr('Tous statuts'))),
                  DropdownMenuItem(
                      value: 'completed', child: Text('completed')),
                  DropdownMenuItem(value: 'running', child: Text('running')),
                  DropdownMenuItem(value: 'failed', child: Text('failed')),
                  DropdownMenuItem(
                      value: 'timed_out', child: Text('timed_out')),
                ],
                onChanged: (v) =>
                    setState(() => _historyStatusFilter = v ?? 'all'),
              ),
              TextButton.icon(
                icon: Icon(_historySortNewestFirst
                    ? Icons.arrow_downward_rounded
                    : Icons.arrow_upward_rounded),
                label: Text(_historySortNewestFirst
                    ? tr('Plus récents')
                    : tr('Plus anciens')),
                onPressed: () => setState(
                    () => _historySortNewestFirst = !_historySortNewestFirst),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_loadingHistory)
            const Center(child: CircularProgressIndicator())
          else if (_historyError != null)
            Text(_historyError!,
                style: const TextStyle(color: AppColors.danger))
          else if (filtered.isEmpty)
            Text(tr('Aucune expérience trouvée.'),
                style: TextStyle(color: AppColors.muted))
          else
            ...filtered.map((j) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                      '${j['dataset_name']} · ${j['domain']} (${j['task_type']})',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                      '${j['job_id']} · ${j['created_at'] ?? ''} · hash ${(j['dataset_hash'] ?? '').toString().substring(0, ((j['dataset_hash'] ?? '').toString().length).clamp(0, 10))}'),
                  trailing: Text(
                    (j['status'] ?? '').toString().toUpperCase(),
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: AppText.caption),
                  ),
                  onTap: () => setState(() {
                    _activeJob = j;
                    _section = 2;
                  }),
                )),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 5. AI Monitoring (Domains & Infrastructure)
  // -------------------------------------------------------------------------
  Widget _buildMonitoringSection() {
    final infra = widget.overview['ai_infrastructure'] is Map
        ? (widget.overview['ai_infrastructure'] as Map)
        : const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FDCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Infrastructure IA'),
                  style: TextStyle(
                      fontSize: AppText.heading,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: infra.entries
                    .map((e) => _kpiTile(
                          e.key.toString(),
                          e.value.toString(),
                          color: widget.statusColor(e.value.toString()),
                        ))
                    .toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FDCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Gestion des Domaines IA ({v1})',
                    {'v1': _availableDomains.length}),
                style: const TextStyle(
                    fontSize: AppText.heading,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink),
              ),
              const SizedBox(height: 8),
              ..._availableDomains.map((d) {
                final domId = (d['domain_id'] ?? '').toString();
                final active = d['active'] != false;
                return SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${d['label_fr'] ?? domId} ($domId)',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle:
                      Text(tr('Données: {v1} · Tier: {v2} · Usages: {v3}', {
                    'v1': d['data_status'] ?? 'in_preparation',
                    'v2': d['required_tier'] ?? 'free',
                    'v3': d['usage_count'] ?? 0
                  })),
                  value: active,
                  onChanged: widget.canManageModels &&
                          !_domainUpdatesInProgress.contains(domId)
                      ? (val) async {
                          setState(() => _domainUpdatesInProgress.add(domId));
                          try {
                            await widget.apiService.setAdminDomainStatus(
                                widget.adminToken, domId, val);
                            await widget.onRefreshOverview();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    tr('Domaine {v1} mis à jour.',
                                        {'v1': d['label_fr'] ?? domId}),
                                  ),
                                ),
                              );
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    tr('Échec de la mise à jour du domaine : {v1}',
                                        {'v1': errText(e)}),
                                  ),
                                ),
                              );
                            }
                          } finally {
                            if (mounted) {
                              setState(
                                  () => _domainUpdatesInProgress.remove(domId));
                            }
                          }
                        }
                      : null,
                );
              }),
            ],
          ),
        ),
      ],
    );
  }
}
