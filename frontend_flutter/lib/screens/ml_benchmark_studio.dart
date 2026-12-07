import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/file_picker.dart';
import '../services/api_service.dart';
import '../core/utils/error_text.dart';

part 'ml_benchmark_sections.dart';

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

  void _update(VoidCallback fn) => setState(fn);
}
